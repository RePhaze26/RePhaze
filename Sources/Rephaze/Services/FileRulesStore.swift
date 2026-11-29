import AppKit
import UniformTypeIdentifiers

/// "pdf, .DOCX; txt" → ["pdf", "docx", "txt"]
enum ExtensionList {
    static func parse(_ text: String) -> [String] {
        let parts = text.lowercased().split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
        var seen = Set<String>()
        return parts.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// What opens a file and why: shown for files dropped onto RePhaze.
struct FileStatus: Identifiable {
    let url: URL
    let fileApp: AppInfo?
    let typeDefault: AppInfo?
    /// True when the file opens differently from its type, or carries its own-app record.
    let hasOwnApp: Bool
    var id: String { url.path }
}

enum FileInspector {
    static func status(of url: URL) -> FileStatus {
        let fileApp = DefaultApps.appForFile(url)
        let typeDefault = DefaultApps.defaultAppForType(of: url)
        let differs = fileApp != nil && !DefaultApps.samePath(fileApp, typeDefault)
        return FileStatus(url: url,
                          fileApp: fileApp.flatMap { AppInfo(url: $0) },
                          typeDefault: typeDefault.flatMap { AppInfo(url: $0) },
                          hasOwnApp: differs || DefaultApps.hasOpenWithAttribute(url))
    }

    /// A folder you can browse into (an .app or .rtfd package counts as a file).
    static func isFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    /// Why an item can't be given its own app, or nil for an ordinary file. Symbolic links and
    /// Finder aliases are refused: changing one would change a different file, the one it points to.
    static func unsupportedReason(_ url: URL) -> String? {
        guard url.isFileURL else { return "it isn't a file" }
        // If the item can't be inspected (gone, or on a drive that's disconnected), refuse it.
        guard let values = try? url.resourceValues(forKeys: [
            .isSymbolicLinkKey, .isAliasFileKey, .isDirectoryKey, .isPackageKey, .isRegularFileKey,
        ]) else { return "it couldn't be checked" }
        if values.isSymbolicLink == true { return "it's a symbolic link" }
        if values.isAliasFile == true { return "it's a Finder alias" }
        if values.isDirectory == true && values.isPackage != true { return "it's a folder" }
        // Named pipes, sockets and devices aren't documents.
        if values.isRegularFile != true && values.isPackage != true { return "it isn't an ordinary file" }
        return nil
    }

    /// A file name made safe to show in the log.
    static func displayName(_ url: URL) -> String {
        AppInfo.clean(url.lastPathComponent, maxLength: 120)
    }
}

/// Per-file app settings: the same as Finder's Get Info → Open with, without Change All.
/// Single-file changes show no macOS confirmation.
@MainActor
final class FileRulesStore: ObservableObject {
    unowned let app: AppState

    init(app: AppState) {
        self.app = app
    }

    /// Gives each file its own app.
    @discardableResult
    func setApp(_ appInfo: AppInfo, forFiles files: [URL]) async -> Int {
        let todo = files.filter { !DefaultApps.samePath(DefaultApps.appForFile($0), appInfo.url) }
        guard !todo.isEmpty, app.ensureNotBusy() else { return 0 }
        guard app.confirmFileBatch(todo.count, title: "Set \(todo.count) files to open with \(appInfo.name)?") else { return 0 }
        // A restore may have started while the confirmation was open.
        guard app.ensureNotBusy() else { return 0 }

        app.beginProgress("Setting files to \(appInfo.name)", total: todo.count)
        var changed = 0
        var failures: [String] = []
        for file in todo {
            if app.cancelRequested { break }
            app.updateProgress(current: FileInspector.displayName(file))
            // Checked again here: the item could have been swapped for a link since it was dropped.
            if let reason = FileInspector.unsupportedReason(file) {
                failures.append("\(FileInspector.displayName(file)): skipped because \(reason)")
                app.stepProgress()
                continue
            }
            var thrown: Error?
            do {
                try await DefaultApps.setHandler(appInfo.url, forFile: file)
            } catch {
                thrown = error
            }
            if DefaultApps.samePath(DefaultApps.appForFile(file), appInfo.url) {
                changed += 1
            } else {
                failures.append("\(FileInspector.displayName(file)): \(thrown?.localizedDescription ?? "macOS didn't apply the change")")
            }
            app.stepProgress()
        }
        app.endProgress()

        if changed > 0 {
            app.addLog(LogEntry(kind: .files,
                                title: "Set \(changed) file\(changed == 1 ? "" : "s") to open with \(appInfo.name)",
                                detail: todo.count <= 3 ? todo.map(FileInspector.displayName).joined(separator: ", ") : nil,
                                newApp: appInfo.name))
        }
        logFailures(failures, action: "set")
        return changed
    }

    /// Sends files back to their type's default app (what File Types shows).
    ///
    /// Removing the file's own-app attribute isn't always enough: testing showed macOS can keep
    /// opening the file in the old app. So each file is first set, through macOS's public per-file
    /// call, to its type's default app, then the attribute is removed, then the result is checked.
    /// A file is only counted as reset when it really opens with the default.
    @discardableResult
    func resetToDefault(_ files: [URL]) async -> Int {
        guard !files.isEmpty, app.ensureNotBusy() else { return 0 }
        guard app.confirmFileBatch(files.count, title: "Reset \(files.count) files to their default app?") else { return 0 }
        guard app.ensureNotBusy() else { return 0 }

        app.beginProgress("Resetting files to their default app", total: files.count)
        var reset = 0
        var failures: [String] = []
        for file in files {
            if app.cancelRequested { break }
            app.updateProgress(current: FileInspector.displayName(file))
            if let reason = FileInspector.unsupportedReason(file) {
                failures.append("\(FileInspector.displayName(file)): skipped because \(reason)")
                app.stepProgress()
                continue
            }
            guard let typeDefault = DefaultApps.defaultAppForType(of: file) else {
                failures.append("\(FileInspector.displayName(file)): its file type has no default app")
                app.stepProgress()
                continue
            }
            try? await DefaultApps.setHandler(typeDefault, forFile: file)
            _ = DefaultApps.removeOpenWithAttribute(file)
            // Reset only counts if the file's own-app record is really gone. Otherwise the file
            // would stay tied to today's default app and not follow later changes.
            let recordGone = !DefaultApps.hasOpenWithAttribute(file)
            if recordGone && DefaultApps.samePath(DefaultApps.appForFile(file), typeDefault) {
                reset += 1
            } else if !recordGone {
                failures.append("\(FileInspector.displayName(file)): its own-app setting couldn't be removed (the drive or folder may not allow it)")
            } else {
                failures.append("\(FileInspector.displayName(file)): it still opens with \(DefaultApps.appForFile(file).flatMap { AppInfo(url: $0)?.name } ?? "another app")")
            }
            app.stepProgress()
        }
        app.endProgress()

        if reset > 0 {
            app.addLog(LogEntry(kind: .files,
                                title: "Reset \(reset) file\(reset == 1 ? "" : "s") to their default app",
                                detail: files.count <= 3 ? files.map(FileInspector.displayName).joined(separator: ", ") : nil))
        }
        logFailures(failures, action: "reset")
        return reset
    }

    private func logFailures(_ failures: [String], action: String) {
        guard !failures.isEmpty else { return }
        app.addLog(LogEntry(kind: .error,
                            title: "Couldn't \(action) \(failures.count) file\(failures.count == 1 ? "" : "s")",
                            detail: failures.prefix(3).joined(separator: "; ") + (failures.count > 3 ? "; and \(failures.count - 3) more" : "")))
    }
}
