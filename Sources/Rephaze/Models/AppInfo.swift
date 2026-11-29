import AppKit

/// A snapshot of an installed application bundle.
struct AppInfo: Identifiable, Hashable, Codable {
    let bundleID: String
    let name: String
    let url: URL
    let version: String?
    /// Most recent of: when the bundle was added to its folder (install) and when its
    /// Info.plist was modified (update). Used to guess which app changed a default.
    let lastChanged: Date?
    /// When the app was added to its folder: its install date (or the date of a
    /// replace-style update). Shown and sorted in Applications.
    let installed: Date?
    /// True when the app declares document types or link types it can open.
    /// Optional so app lists saved by older versions still load (nil = not checked yet).
    let opensFilesOrLinks: Bool?

    var id: String { bundleID }

    init?(url: URL) {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        // Read Info.plist directly: Bundle(url:) caches, which hides updates made while we run.
        let info = (NSDictionary(contentsOf: plistURL) as? [String: Any]) ?? Bundle(url: url)?.infoDictionary
        guard let info, let rawID = info["CFBundleIdentifier"] as? String else { return nil }
        // An empty ID would be mistaken for "no app"; control characters have no place in one.
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.count <= 255,
              !id.unicodeScalars.contains(where: { AppInfo.isUnsafe($0) || CharacterSet.whitespaces.contains($0) })
        else { return nil }

        bundleID = id
        var display = FileManager.default.displayName(atPath: url.path)
        if display.hasSuffix(".app") { display.removeLast(4) }
        // Names come from the app itself, so clean them before showing them anywhere.
        let cleanName = AppInfo.clean(display, maxLength: 120)
        name = cleanName.isEmpty ? id : cleanName
        self.url = url
        version = (info["CFBundleShortVersionString"] as? String).map { AppInfo.clean($0, maxLength: 40) }

        let added = (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
        let modified = (try? plistURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        lastChanged = [added, modified].compactMap { $0 }.max()
        installed = added ?? (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        let documentTypes = (info["CFBundleDocumentTypes"] as? [Any]) ?? []
        let urlTypes = (info["CFBundleURLTypes"] as? [Any]) ?? []
        opensFilesOrLinks = !documentTypes.isEmpty || !urlTypes.isEmpty
    }

    /// Text from another app's bundle, made safe to show: control characters and
    /// text-direction overrides removed, line breaks and runs of spaces collapsed, length capped.
    static func clean(_ raw: String, maxLength: Int) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            scalars.append(isUnsafe(scalar) ? " " : scalar)
        }
        let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.count > maxLength ? String(collapsed.prefix(maxLength)) + "\u{2026}" : collapsed
    }

    /// A path made safe to show: the same clean-up as names, with room for long paths.
    /// The raw URL is still what's used to open or reveal the file.
    static func displayPath(_ url: URL) -> String {
        clean(url.path, maxLength: 240)
    }

    /// Characters that can disguise text: control characters, text-direction overrides,
    /// isolates and marks, and invisible zero-width characters.
    static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return CharacterSet.controlCharacters.contains(scalar)
            || (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v)   // direction overrides, isolates
            || v == 0x200E || v == 0x200F || v == 0x061C                      // direction marks
            || (0x200B...0x200D).contains(v) || v == 0x2060 || v == 0xFEFF     // zero-width characters
            || v == 0x00AD                                                    // soft hyphen
    }

    /// Where this copy of the app lives on the Mac.
    var location: AppLocation { AppLocation(url) }

    /// True for a downloaded app that hasn't been opened and approved yet: macOS's quarantine
    /// record on it lacks the "user approved" flag (0x40).
    var isUnopenedDownload: Bool {
        url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            let name = "com.apple.quarantine"
            let size = getxattr(path, name, nil, 0, 0, 0)
            guard size >= 0 else { return false }               // no quarantine record
            // A record that's there but can't be read is treated as "not opened yet".
            guard size > 0, size < 4096 else { return true }
            var buffer = [UInt8](repeating: 0, count: size)
            let read = getxattr(path, name, &buffer, size, 0, 0)
            guard read > 0, let text = String(bytes: buffer.prefix(read), encoding: .utf8),
                  let field = text.split(separator: ";").first,
                  let flags = UInt32(field, radix: 16) else { return true }
            return flags & 0x40 == 0
        }
    }

    /// For an app inside another app (a helper), the name of the app that contains it.
    var containingAppName: String? {
        let parents = url.pathComponents.dropLast()
        guard let outer = parents.first(where: { $0.hasSuffix(".app") }) else { return nil }
        return AppInfo.clean(String(outer.dropLast(4)), maxLength: 80)
    }

    /// Paths we never want to offer as choices (copies in the Trash, mounted DMGs, build products).
    var isJunkLocation: Bool {
        let p = AppLocation.canonicalPath(url)
        return p.contains("/.Trash/") || p.hasPrefix("/Volumes/") || p.contains("/DerivedData/")
            || p.contains("/Library/Caches/")
    }

    /// De-duplicate by bundle ID, preferring copies in /Applications.
    static func unique(_ apps: [AppInfo]) -> [AppInfo] {
        var byID: [String: AppInfo] = [:]
        for app in apps where !app.isJunkLocation {
            if let existing = byID[app.bundleID], existing.url.path.hasPrefix("/Applications/") { continue }
            byID[app.bundleID] = app
        }
        return byID.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Where an app lives. Apps outside the Applications folders and macOS itself can
/// still be registered with macOS and become defaults, so RePhaze points them out.
enum AppLocation: Int, Comparable {
    case applications, macOS, insideApp, library, downloads, otherDrive, trash, elsewhere

    /// Results by path, since resolving links touches the disk and views ask often.
    private static let cacheLock = NSLock()
    private static var cache: [String: AppLocation] = [:]

    /// Forgets cached results, so links that were re-pointed are looked up again.
    static func clearCache() {
        cacheLock.lock()
        cache.removeAll()
        cacheLock.unlock()
    }

    init(_ url: URL) {
        let key = url.path
        AppLocation.cacheLock.lock()
        let cached = AppLocation.cache[key]
        AppLocation.cacheLock.unlock()
        if let cached { self = cached; return }
        let found = AppLocation.classify(url)
        AppLocation.cacheLock.lock()
        AppLocation.cache[key] = found
        AppLocation.cacheLock.unlock()
        self = found
    }

    /// The path with links and ".." resolved, and the "/System/Volumes/Data" form of user
    /// folders shortened to the usual one, so an app can't look like it's somewhere it isn't.
    static func canonicalPath(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let data = "/System/Volumes/Data"
        return path.hasPrefix(data + "/") ? String(path.dropFirst(data.count)) : path
    }

    private static func classify(_ url: URL) -> AppLocation {
        let path = canonicalPath(url)
        let home = canonicalPath(FileManager.default.homeDirectoryForCurrentUser)
        let insideAnotherApp = URL(fileURLWithPath: path).pathComponents.dropLast().contains { $0.hasSuffix(".app") }
        // macOS's own apps: the read-only system folders, including the "cryptex" area where
        // Safari and some other built-in apps really live on recent versions of macOS.
        let systemFolders = ["/System/Applications/", "/System/Library/", "/System/Cryptexes/",
                             "/System/Volumes/Preboot/Cryptexes/", "/Library/Apple/"]
        if path.contains("/.Trash/") || path.contains("/.Trashes/") {
            return .trash
        } else if path.hasPrefix("/Volumes/") {
            return .otherDrive
        } else if systemFolders.contains(where: { path.hasPrefix($0) }) {
            return .macOS
        } else if insideAnotherApp {
            return .insideApp
        } else if path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") {
            return .applications
        } else if path.hasPrefix(home + "/Downloads/") {
            return .downloads
        } else if path.hasPrefix("/Library/") || path.hasPrefix(home + "/Library/") {
            return .library
        } else {
            return .elsewhere
        }
    }

    /// Applications folders and macOS's own apps are where apps are expected to be.
    var isUsual: Bool { self == .applications || self == .macOS }

    var title: String {
        switch self {
        case .applications: return "Applications"
        case .macOS: return "macOS"
        case .insideApp: return "Inside another app"
        case .library: return "A Library folder"
        case .downloads: return "Downloads"
        case .otherDrive: return "Another drive or disk image"
        case .trash: return "Trash"
        case .elsewhere: return "Elsewhere"
        }
    }

    static func < (a: AppLocation, b: AppLocation) -> Bool { a.rawValue < b.rawValue }
}

@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for url: URL, size: CGFloat = 16) -> NSImage {
        let key = "\(url.path)#\(size)"
        if let cached = cache[key] { return cached }
        let image = (NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage) ?? NSImage()
        image.size = NSSize(width: size, height: size)
        cache[key] = image
        return image
    }
}
