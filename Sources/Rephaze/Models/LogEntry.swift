import Foundation

struct LogEntry: Identifiable, Codable, Hashable {
    enum Kind: String, Codable {
        case baseline        // started watching / setup
        case userChange      // you changed a file type in Rephaze
        case declined        // you chose "Keep" in the macOS confirmation
        case profile         // a profile was saved, applied, imported or undone
        case files           // per-file and folder-rule changes
        case externalChange  // changed outside Rephaze
        case reverted        // Rephaze restored a kept type
        case revertStopped   // an app kept changing it back, so restoring stopped
        case error
        case scan
    }

    /// Used for log filters and for the "what to log" settings.
    enum Group {
        case others, yours, restores, errors, system
    }

    var id = UUID()
    var date = Date()
    let kind: Kind
    let title: String
    var detail: String? = nil
    var types: [String] = []
    var oldApp: String? = nil
    var newApp: String? = nil
}

extension LogEntry.Kind {
    var group: LogEntry.Group {
        switch self {
        case .externalChange: return .others
        case .userChange, .declined, .profile, .files: return .yours
        case .reverted, .revertStopped: return .restores
        case .error: return .errors
        case .baseline, .scan: return .system
        }
    }

    /// Facts only: whether the change happened in Rephaze. No guessed causes.
    var sourceLabel: String? {
        switch self {
        case .externalChange: return "Not changed in RePhaze"
        case .userChange, .profile, .files: return "Changed by you in RePhaze"
        case .declined: return "Kept in the macOS confirmation"
        case .reverted: return "Restored by RePhaze"
        case .revertStopped, .error, .baseline, .scan: return nil
        }
    }
}

// MARK: - CSV export

enum LogExport {
    static func csv(_ entries: [LogEntry]) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        var lines = ["Date,Kind,Source,Summary,Details,File types,Previous app,New app"]
        for e in entries.sorted(by: { $0.date < $1.date }) {
            let fields = [
                iso.string(from: e.date),
                e.kind.rawValue,
                e.kind.sourceLabel ?? "",
                e.title,
                e.detail ?? "",
                e.types.joined(separator: " "),
                e.oldApp ?? "",
                e.newApp ?? "",
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escape(_ value: String) -> String {
        "\"" + neutralizeFormula(value).replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Spreadsheet apps can treat a cell as a formula when it starts with =, +, -, @ or |,
    /// including after leading spaces or line breaks. App and file names come from outside
    /// RePhaze, so such values get a leading apostrophe, which keeps them as plain text.
    /// Checked one code point at a time: in Swift "\r\n" is a single Character, which a
    /// Character-based check would miss.
    private static let formulaTriggers: Set<Unicode.Scalar> = ["=", "+", "-", "@", "|", "\t", "\r", "\n"]

    private static func neutralizeFormula(_ value: String) -> String {
        guard let first = value.unicodeScalars.first else { return value }
        let firstVisible = value.unicodeScalars.first { !CharacterSet.whitespacesAndNewlines.contains($0) }
        if formulaTriggers.contains(first) || firstVisible.map({ formulaTriggers.contains($0) }) == true {
            return "'" + value
        }
        return value
    }
}

// MARK: - Storage

/// Tiny JSON persistence in ~/Library/Application Support/Rephaze.
///
/// Careful with what's on disk: the folder must be a real, private folder (not a symbolic
/// link somewhere else); only ordinary files under a size limit are read; a damaged file is
/// set aside as a backup instead of being overwritten; and problems are reported once.
@MainActor
enum Storage {
    /// Data files are a few megabytes at most (the activity log is capped at 5,000 entries).
    static let maxFileBytes = 50_000_000

    /// Problems found, waiting to be logged. `onProblem` is called when one is added.
    private(set) static var problems: [String] = storageLocation.problem.map { [$0] } ?? []
    static var onProblem: (@MainActor () -> Void)?
    private static var failedSaves = Set<String>()

    static var directory: URL { storageLocation.url }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        let url = directory.appendingPathComponent(name)
        // A missing file is normal (first launch, or a feature not used yet).
        guard itemExists(url),
              let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]) else {
            return nil
        }
        guard values.isSymbolicLink != true, values.isRegularFile == true else {
            setAside(url, name: name, why: "it wasn't an ordinary file")
            return nil
        }
        guard (values.fileSize ?? 0) <= maxFileBytes else {
            setAside(url, name: name, why: "it was far too large")
            return nil
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            setAside(url, name: name, why: "it was damaged")
            return nil
        }
    }

    @discardableResult
    static func save<T: Encodable>(_ value: T, to name: String) -> Bool {
        do {
            let data = try encoder.encode(value)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
            failedSaves.remove(name)
            return true
        } catch {
            // Report each file once per launch, so a full disk can't fill the log with errors.
            if failedSaves.insert(name).inserted {
                report("Couldn't save \(name): \(error.localizedDescription)")
            }
            return false
        }
    }

    /// Hands problems to whoever logs them, and forgets them.
    static func takeProblems() -> [String] {
        defer { problems.removeAll() }
        return problems
    }

    // MARK: Helpers

    private static func report(_ problem: String) {
        problems.append(problem)
        onProblem?()
    }

    /// Renames a file RePhaze can't use to "<name>.unreadable-<date>", so nothing is lost
    /// and a fresh file can be written in its place.
    private static func setAside(_ url: URL, name: String, why: String) {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = url.deletingLastPathComponent().appendingPathComponent("\(name).unreadable-\(stamp)")
        if (try? FileManager.default.moveItem(at: url, to: backup)) != nil {
            report("Couldn't read \(name) because \(why). It was kept as \(backup.lastPathComponent) and RePhaze started that part fresh.")
        } else {
            report("Couldn't read \(name) because \(why).")
        }
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

// MARK: - Where the data lives

/// Resolved once, on first use: RePhaze's data folder, and a problem to report if one was found.
private let storageLocation: (url: URL, problem: String?) = resolveStorageDirectory()

private func resolveStorageDirectory() -> (url: URL, problem: String?) {
    let fm = FileManager.default
    let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
    var dir = base.appendingPathComponent("Rephaze", isDirectory: true)
    var problem: String?

    if isSymbolicLink(dir) {
        // Never follow a link out of Application Support: use a separate, real folder.
        problem = "RePhaze's data folder was a link to somewhere else, so RePhaze ignored it and is keeping its data in \u{201C}Rephaze Data\u{201D} instead."
        dir = base.appendingPathComponent("Rephaze Data", isDirectory: true)
        if isSymbolicLink(dir) {
            // Both are links: keep data only for this session, somewhere private.
            problem = "RePhaze's data folders were links to somewhere else, so RePhaze ignored them. Nothing will be saved after RePhaze quits until \u{201C}Rephaze\u{201D} in Application Support is an ordinary folder again."
            dir = fm.temporaryDirectory.appendingPathComponent("Rephaze-\(UUID().uuidString)", isDirectory: true)
        }
    } else if !itemExists(dir) {
        migrateFromOldName(base.appendingPathComponent("DefaultKeeper", isDirectory: true), to: dir)
    }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    if !isSymbolicLink(dir) {
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)   // private to this user
    }
    return (dir, problem)
}

private func isSymbolicLink(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
}

/// True if anything is at the path, without following a link.
private func itemExists(_ url: URL) -> Bool {
    (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
}

/// Copies data saved by test builds under the old name: ordinary .json files only.
private func migrateFromOldName(_ old: URL, to dir: URL) {
    let fm = FileManager.default
    let values = try? old.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values?.isDirectory == true, values?.isSymbolicLink != true,
          let files = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    else { return }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    for file in files where file.pathExtension == "json" {
        let v = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard v?.isRegularFile == true, v?.isSymbolicLink != true else { continue }
        try? fm.copyItem(at: file, to: dir.appendingPathComponent(file.lastPathComponent))
    }
}
