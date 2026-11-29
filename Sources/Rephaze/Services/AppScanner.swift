import AppKit

/// Walks the standard application folders. Runs off the main thread. Read-only:
/// it never registers apps with macOS.
enum AppScanner {
    static var searchRoots: [URL] {
        [
            "/Applications",
            "/System/Applications",
            "/System/Library/CoreServices/Applications",
        ].map { URL(fileURLWithPath: $0, isDirectory: true) }
            + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
    }

    static func scan() -> [AppInfo] {
        let fm = FileManager.default
        var found: [AppInfo] = []

        for root in searchRoots where fm.fileExists(atPath: root.path) {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in enumerator {
                // Apps live at most a few folders deep (e.g. /Applications/Utilities, /Applications/Adobe X/).
                if enumerator.level > 3 { enumerator.skipDescendants(); continue }
                guard url.pathExtension == "app" else { continue }
                // A link in an Applications folder can point anywhere: list only real apps.
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
                guard let app = AppInfo(url: url) else { continue }
                found.append(app)
            }
        }
        return AppInfo.unique(found)
    }
}
