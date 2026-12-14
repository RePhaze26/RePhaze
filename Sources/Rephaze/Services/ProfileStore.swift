import AppKit
import UniformTypeIdentifiers

/// A named, saved set of default apps. Stores bundle IDs, not paths, so it works on
/// a Mac where apps live in different places. Profiles hold default apps only:
/// Keep choices and RePhaze's own settings stay on each Mac. Files saved by older
/// versions may still contain "keep" and "settings"; those parts are ignored.
struct Profile: Codable, Identifiable, Hashable {
    struct Entry: Codable, Hashable {
        var type: String?       // UTType identifier, for file types
        var scheme: String?     // for link types
        var label: String       // ".pdf", "https:"
        var app: String         // bundle ID
        var appName: String

        enum CodingKeys: String, CodingKey {
            case type, scheme, label, app, appName
        }

        var targetKey: String? {
            if let type { return HandlerTarget.contentType(type).key }
            if let scheme { return HandlerTarget.urlScheme(scheme).key }
            return nil
        }
    }

    var format = 1
    var id = UUID()
    var name: String
    var created: Date
    var defaults: [Entry]

    enum CodingKeys: String, CodingKey {
        case format, id, name, created, defaults
    }
}

// Lenient reading, so people can write or edit profiles by hand.
// The smallest valid profile is:
//   {"name": "Work", "defaults": [{"label": ".pdf", "app": "com.apple.Preview"}]}
extension Profile.Entry {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        scheme = try c.decodeIfPresent(String.self, forKey: .scheme)
        app = try c.decode(String.self, forKey: .app)
        appName = try c.decodeIfPresent(String.self, forKey: .appName) ?? app

        if let given = try c.decodeIfPresent(String.self, forKey: .label), !given.isEmpty {
            // Accept "pdf" as well as ".pdf".
            label = given.hasPrefix(".") || given.hasSuffix(":") ? given : ".\(given)"
        } else if let scheme {
            label = "\(scheme):"
        } else if let type, let ext = UTType(type)?.preferredFilenameExtension {
            label = ".\(ext)"
        } else {
            label = ""
        }
    }
}

extension Profile {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = (try? c.decodeIfPresent(Int.self, forKey: .format)) ?? 1
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        created = (try? c.decodeIfPresent(Date.self, forKey: .created)) ?? Date()
        defaults = try c.decode([Entry].self, forKey: .defaults)
    }
}

@MainActor
final class ProfileStore: ObservableObject {
    struct PreviewRow: Identifiable {
        let spec: FileTypeSpec
        let current: AppInfo?
        let targetBundleID: String
        /// The installed copy that would be used (nil = not installed). Found on this Mac
        /// by bundle ID: never taken from the file.
        let targetApp: AppInfo?
        /// The app name written in the profile file.
        let listedName: String
        /// How many copies of the app are on this Mac.
        let copies: Int
        /// Whether the app says it opens this type (listed, only broadly, or not at all).
        var support: Support = .listed

        var id: String { spec.id }
        var targetURL: URL? { targetApp?.url }
        var isMissing: Bool { targetApp == nil }
        var changes: Bool { current?.bundleID != targetBundleID }
        /// The installed app's own name, or the file's name for an app that isn't installed.
        var targetName: String { targetApp?.name ?? ProfileStore.cleanName(listedName) }

        /// The file calls the app something other than its real name: usually a Mac set to
        /// another language, a renamed app or a hand-edited file. Shown as a quiet note, not
        /// a warning, so the user can see which app is really meant.
        var nameDiffers: Bool {
            guard let real = targetApp?.name else { return false }
            let listed = ProfileStore.cleanName(listedName)
            guard !listed.isEmpty, listed != targetBundleID else { return false }   // no name in the file
            return listed.compare(real, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame
        }

        /// The copy that would be used lives outside the Applications folders and macOS.
        var unusualLocation: Bool { targetApp.map { !$0.location.isUsual } ?? false }

        /// A downloaded app that hasn't been opened (and checked by macOS) yet.
        var unopened: Bool { targetApp?.isUnopenedDownload ?? false }

        /// The app doesn't list this type, so those files may not open in it.
        var unlisted: Bool { targetApp != nil && support != .listed }

        /// Rows that need a look before applying: the app would come from an unusual place,
        /// hasn't been opened yet, or doesn't list the type. They start unticked.
        var needsReview: Bool { unusualLocation || unopened || unlisted }
    }

    /// Limits for imported files: real profiles are a few kilobytes.
    static let maxFileBytes = 1_048_576
    static let maxEntries = 500

    /// App names from a file, made safe to show on one line.
    nonisolated static func cleanName(_ raw: String) -> String {
        AppInfo.clean(raw, maxLength: 80)
    }

    struct UndoSnapshot: Codable {
        let profileName: String
        let date: Date
        let apps: [String: String]   // target key → bundle ID before the profile was applied
    }

    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var undoSnapshot: UndoSnapshot?

    unowned let app: AppState

    /// Profiles are saved as plain .json, which macOS recognizes and opens in a text editor.
    /// Files exported by earlier versions as .rephaze can still be imported.
    /// Built from the extension alone so it matches how macOS identifies .rephaze files on disk.
    /// (Adding `conformingTo: .json` made a different type, which hid those files from the import window.)
    static var legacyFileType: UTType? { UTType(filenameExtension: "rephaze") }

    init(app: AppState) {
        self.app = app
        profiles = Storage.load([Profile].self, from: "profiles.json") ?? []
        undoSnapshot = Storage.load(UndoSnapshot.self, from: "profile-undo.json")
    }

    // MARK: Saving

    func saveCurrent(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var entries: [Profile.Entry] = []
        for spec in app.allSpecs {
            guard let current = app.handlers[spec.target.key] else { continue }
            var entry = Profile.Entry(type: nil, scheme: nil, label: spec.label, app: current.bundleID,
                                      appName: current.name)
            switch spec.target {
            case .contentType(let id): entry.type = id
            case .urlScheme(let scheme): entry.scheme = scheme
            }
            entries.append(entry)
        }
        profiles.append(Profile(name: uniqueName(trimmed), created: Date(), defaults: entries))
        save()
        app.addLog(LogEntry(kind: .profile, title: "Saved profile \u{201C}\(trimmed)\u{201D}",
                            detail: "\(entries.count) file types and link types."))
    }

    func delete(_ profile: Profile) {
        profiles.removeAll { $0.id == profile.id }
        save()
    }

    // MARK: Applying

    /// One row per file type the profile covers, matched by identifier or by extension.
    func preview(_ profile: Profile) -> [PreviewRow] {
        var byKey: [String: Profile.Entry] = [:]
        var byLabel: [String: Profile.Entry] = [:]
        for entry in profile.defaults {
            if let key = entry.targetKey, byKey[key] == nil { byKey[key] = entry }
            if byLabel[entry.label] == nil { byLabel[entry.label] = entry }
        }
        var copiesByID: [String: [AppInfo]] = [:]
        var rows: [PreviewRow] = []
        for spec in app.allSpecs {
            guard let entry = byKey[spec.target.key] ?? byLabel[spec.label] else { continue }
            let copies = copiesByID[entry.app] ?? app.installedCopies(ofBundleID: entry.app)
            copiesByID[entry.app] = copies
            let target = app.preferredCopy(among: copies, bundleID: entry.app)
            rows.append(PreviewRow(spec: spec, current: app.handlers[spec.target.key],
                                   targetBundleID: entry.app,
                                   targetApp: target,
                                   listedName: entry.appName, copies: copies.count,
                                   support: target.map { app.support($0, for: spec) } ?? .listed))
        }
        return rows
    }

    /// Changes default apps only, so Undo can put back everything an apply did.
    func apply(_ profile: Profile, rows: [PreviewRow]) async {
        let changing = rows.filter { $0.changes && !$0.isMissing }
        guard app.ensureNotBusy() else { return }
        guard app.confirmPrompts(changing.count, title: "Apply \u{201C}\(profile.name)\u{201D}: \(changing.count) changes?") else { return }
        // A restore may have started while the confirmation was open.
        guard app.ensureNotBusy() else { return }

        // What each type opened with before, so one click can undo it. Saved afterwards, and
        // only for types that really changed: an apply that changes nothing keeps the last undo.
        var before: [String: String] = [:]
        for row in changing { before[row.spec.target.key] = row.current?.bundleID ?? "" }

        var changed = 0
        if !changing.isEmpty {
            app.beginProgress("Applying \u{201C}\(profile.name)\u{201D}", total: changing.count)
            let groups = Dictionary(grouping: changing) { $0.targetBundleID }
            for (bundleID, group) in groups {
                if app.cancelRequested { break }
                guard let url = group.first?.targetURL else { continue }
                changed += await app.apply(appURL: url, bundleID: bundleID, name: group.first?.targetName ?? bundleID,
                                           to: group.map(\.spec), kind: .profile)
            }
            app.endProgress()
        }

        let undone = before.filter { key, _ in
            changing.contains { $0.spec.target.key == key && app.handlers[key]?.bundleID == $0.targetBundleID }
        }
        if !undone.isEmpty {
            undoSnapshot = UndoSnapshot(profileName: profile.name, date: Date(), apps: undone)
            Storage.save(undoSnapshot, to: "profile-undo.json")
        }

        let missing = rows.filter(\.isMissing)
        var detail = "\(changed) of \(changing.count) changes made."
        if !missing.isEmpty {
            let names = Set(missing.map(\.targetName)).sorted()
            detail += " Skipped because the app isn't installed: \(ListFormatter.localizedString(byJoining: names)). Install it and apply the profile again."
        }
        app.addLog(LogEntry(kind: .profile, title: "Applied profile \u{201C}\(profile.name)\u{201D}", detail: detail))
    }

    func undoLastApply() async {
        guard let snapshot = undoSnapshot else { return }
        var groups: [String: [FileTypeSpec]] = [:]
        for (key, bundleID) in snapshot.apps where !bundleID.isEmpty {
            guard let spec = app.spec(forKey: key), app.handlers[key]?.bundleID != bundleID else { continue }
            groups[bundleID, default: []].append(spec)
        }
        let total = groups.values.reduce(0) { $0 + $1.count }
        guard app.ensureNotBusy() else { return }
        guard app.confirmPrompts(total, title: "Undo \u{201C}\(snapshot.profileName)\u{201D}: \(total) changes?") else { return }
        guard app.ensureNotBusy() else { return }

        app.beginProgress("Undoing \u{201C}\(snapshot.profileName)\u{201D}", total: total)
        for (bundleID, specs) in groups {
            if app.cancelRequested { break }
            guard let info = app.preferredCopy(ofBundleID: bundleID) else { continue }
            await app.apply(appURL: info.url, bundleID: bundleID, name: info.name, to: specs, kind: .profile)
        }
        app.endProgress()

        // Keep whatever wasn't put back (stopped partway, or declined), so Undo can be tried again.
        // Types whose earlier app has since been removed can't be put back, so they're dropped
        // (and noted once) rather than leaving Undo stuck asking again forever.
        let notPutBack = snapshot.apps.filter { key, bundleID in
            !bundleID.isEmpty && app.handlers[key]?.bundleID != bundleID && app.spec(forKey: key) != nil
        }
        let missingApps = Set(notPutBack.values.filter { app.preferredCopy(ofBundleID: $0) == nil })
        let remaining = notPutBack.filter { !missingApps.contains($0.value) }
        if !missingApps.isEmpty {
            let skipped = notPutBack.count - remaining.count
            app.addLog(LogEntry(kind: .error, title: "Couldn't put back \(skipped) type\(skipped == 1 ? "" : "s")",
                                detail: "The app they used before is no longer installed: \(missingApps.sorted().joined(separator: ", "))."))
        }
        if remaining.isEmpty {
            undoSnapshot = nil
            try? FileManager.default.removeItem(at: Storage.directory.appendingPathComponent("profile-undo.json"))
            app.addLog(LogEntry(kind: .profile, title: "Undid applying \u{201C}\(snapshot.profileName)\u{201D}"))
        } else {
            undoSnapshot = UndoSnapshot(profileName: snapshot.profileName, date: snapshot.date, apps: remaining)
            Storage.save(undoSnapshot, to: "profile-undo.json")
            app.addLog(LogEntry(kind: .profile, title: "Partly undid applying \u{201C}\(snapshot.profileName)\u{201D}",
                                detail: "\(remaining.count) type\(remaining.count == 1 ? "" : "s") still to put back. Choose Undo again to finish."))
        }
    }

    // MARK: Export and import

    func export(_ profile: Profile) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(profile.name) RePhaze Profile.json"
        panel.message = "Export the profile to open on another Mac"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Storage.encoder.encode(profile).write(to: url, options: .atomic)
            app.addLog(LogEntry(kind: .profile, title: "Exported profile \u{201C}\(profile.name)\u{201D}"))
        } catch {
            app.addLog(LogEntry(kind: .error, title: "Couldn't export \u{201C}\(profile.name)\u{201D}",
                                detail: error.localizedDescription))
        }
    }

    /// Adds the profile to the list. Importing never applies it.
    func importProfile() {
        let panel = NSOpenPanel()
        // Any .json (or a .txt saved from a text editor) is accepted; the contents are checked below.
        panel.allowedContentTypes = [UTType.json, UTType.plainText] + [Self.legacyFileType].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.message = "Choose a RePhaze profile (.json)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, (values.fileSize ?? Int.max) <= Self.maxFileBytes else {
                showImportProblem(url, reason: "It's larger than 1 MB. RePhaze profiles are only a few kilobytes, so this isn't one.")
                return
            }
            let data = try Data(contentsOf: url)
            var profile = try Storage.decoder.decode(Profile.self, from: data)
            guard profile.defaults.count <= Self.maxEntries else {
                showImportProblem(url, reason: "It lists more than \(Self.maxEntries) file types, far more than RePhaze manages.")
                return
            }
            let tooLong = profile.name.count > 200 || profile.defaults.contains {
                $0.label.count > 64 || $0.app.count > 255 || $0.appName.count > 255
                    || ($0.type?.count ?? 0) > 255 || ($0.scheme?.count ?? 0) > 64
            }
            guard !tooLong else {
                showImportProblem(url, reason: "Some of its names are far longer than a RePhaze profile would contain.")
                return
            }
            profile.name = AppInfo.clean(profile.name, maxLength: 100)
            if profile.name.isEmpty {
                profile.name = AppInfo.clean(url.deletingPathExtension().lastPathComponent, maxLength: 100)
            }
            profile.defaults.removeAll { $0.label.isEmpty && $0.targetKey == nil }
            guard !profile.defaults.isEmpty else {
                showImportProblem(url, reason: "It doesn't list any file types. Each entry needs a \u{201C}label\u{201D} (for example \u{201C}.pdf\u{201D}) and an \u{201C}app\u{201D} (a bundle ID such as \u{201C}com.apple.Preview\u{201D}).")
                return
            }
            if profile.format > 1 {
                app.addLog(LogEntry(kind: .error, title: "\u{201C}\(profile.name)\u{201D} was made by a newer version of RePhaze",
                                    detail: "Some of its contents may be ignored."))
            }
            profile.id = UUID()
            profile.name = uniqueName(profile.name)
            profiles.append(profile)
            save()
            var detail = "Not applied yet. Open Profiles and choose Apply to review the changes."
            if Self.containsSettingsOrKeep(data) {
                detail += " The file also lists Keep choices or RePhaze settings, which profiles no longer carry, so they were ignored."
            }
            app.addLog(LogEntry(kind: .profile, title: "Imported profile \u{201C}\(profile.name)\u{201D}", detail: detail))
        } catch {
            showImportProblem(url, reason: Self.describe(error))
        }
    }

    private func showImportProblem(_ url: URL, reason: String) {
        let fileName = AppInfo.clean(url.lastPathComponent, maxLength: 120)
        app.addLog(LogEntry(kind: .error, title: "Couldn't import \(fileName)", detail: reason))
        let alert = NSAlert()
        alert.messageText = "Couldn't import \u{201C}\(fileName)\u{201D}"
        alert.informativeText = reason
        alert.runModal()
    }

    /// Plain-language reasons for files edited by hand.
    private static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return error.localizedDescription }
        switch decoding {
        case .keyNotFound(let key, let context):
            let place = context.codingPath.map(\.stringValue).joined(separator: " → ")
            return "It's missing the \u{201C}\(key.stringValue)\u{201D} field\(place.isEmpty ? "" : " in \(place)")."
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            let place = context.codingPath.map(\.stringValue).joined(separator: " → ")
            return "The \u{201C}\(place)\u{201D} field has the wrong kind of value."
        case .dataCorrupted:
            return "It isn't valid JSON. Check for a missing comma, bracket or quote mark."
        @unknown default:
            return "The file isn't a RePhaze profile, or it's damaged."
        }
    }

    // MARK: Helpers

    /// True when a file from an older version includes Keep choices or RePhaze settings.
    private static func containsSettingsOrKeep(_ data: Data) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        if root["settings"] != nil { return true }
        let entries = root["defaults"] as? [[String: Any]] ?? []
        return entries.contains { $0["keep"] != nil }
    }

    private func uniqueName(_ name: String) -> String {
        guard profiles.contains(where: { $0.name == name }) else { return name }
        var n = 2
        while profiles.contains(where: { $0.name == "\(name) \(n)" }) { n += 1 }
        return "\(name) \(n)"
    }

    private func save() {
        Storage.save(profiles, to: "profiles.json")
    }
}
