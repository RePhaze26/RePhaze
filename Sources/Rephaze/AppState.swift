import AppKit
import ServiceManagement
import UniformTypeIdentifiers

/// A batch of changes in progress (each one may show a macOS confirmation).
struct BatchProgress {
    var title: String
    var done: Int
    var total: Int
    var current: String
    var cancelRequested = false
}

@MainActor
final class AppState: ObservableObject {
    struct CurrentHandler {
        let app: AppInfo?
        let mixed: Bool
    }

    enum KeepState { case notKept, partial, all }

    private struct Pending {
        let bundleID: String
        let kind: LogEntry.Kind
        let date: Date
    }

    private struct Change {
        let spec: FileTypeSpec
        let old: AppInfo?
        let new: AppInfo?
    }

    private struct ScanCache: Codable {
        let date: Date
        let apps: [AppInfo]
    }

    /// Built-in groups, then the user's own file types.
    @Published private(set) var categories: [FileCategory] = FileTypeCatalog.categories
    private(set) var allSpecs: [FileTypeSpec]
    @Published private(set) var customTypes: [CustomFileType] = []
    let monitor: ChangeMonitor

    /// target key → app that currently opens it
    @Published private(set) var handlers: [String: AppInfo] = [:]
    /// target key → apps that declare they can open it
    @Published private(set) var candidates: [String: [AppInfo]] = [:]
    /// Every copy of each app that macOS offers for a managed type, wherever it lives
    /// (bundle ID → copies). Unlike `candidates`, nothing is filtered out.
    @Published private(set) var registeredCopies: [String: [AppInfo]] = [:]
    @Published private(set) var installedApps: [AppInfo] = []
    @Published private(set) var lastScan: Date?
    @Published private(set) var isScanning = false
    @Published private(set) var log: [LogEntry] = []
    @Published private(set) var unreadCount = 0
    /// target key → bundle ID the user asked Rephaze to keep
    @Published private(set) var kept: [String: String] = [:]
    @Published private(set) var progress: BatchProgress?
    /// Apps the user hid from RePhaze: left out of Supported Apps and every app menu.
    @Published private(set) var hiddenApps: Set<String> = []
    @Published var needsSetup: Bool

    lazy var profiles: ProfileStore = ProfileStore(app: self)
    lazy var fileRules: FileRulesStore = FileRulesStore(app: self)

    /// target key → bundle ID ("" = no app) as of the last check. Persisted, so changes
    /// made while Rephaze wasn't running are still noticed.
    private var snapshot: [String: String] = [:]
    /// target key → path of the copy in use, as of the last check. macOS records defaults by
    /// bundle ID, so a different copy of the same app (a stray one in Downloads, say) can take
    /// over without the bundle ID changing; this is how RePhaze notices.
    private var snapshotPaths: [String: String] = [:]
    /// Changes Rephaze itself is making, so they aren't reported as outside changes.
    private var pending: [String: Pending] = [:]
    private var revertHistory: [String: [Date]] = [:]
    /// Restores waiting to run. They run one batch at a time, after anything else in progress.
    private var restoreQueue: [Change] = []
    private var restoreRunning = false
    /// When each type last produced a "stopped restoring" entry or a notification,
    /// so an app that keeps flipping a default can't flood the log or Notification Center.
    private var lastStoppedNotice: [String: Date] = [:]
    private var lastNotified: [String: Date] = [:]
    /// Log writes are coalesced: at most one every couple of seconds.
    private var logSaveTask: Task<Void, Never>?
    private var lastLogSave = Date.distantPast
    static let maxLogEntries = 5_000
    static let maxSummaryLines = 100
    /// The running app, so the app delegate can save the log when RePhaze quits.
    static weak var shared: AppState?
    private var appCache: [String: AppInfo] = [:]
    private var defaultsObserver: NSObjectProtocol?
    private var servicesStarted = false

    init() {
        Prefs.registerDefaults()
        let savedCustom = (Storage.load([CustomFileType].self, from: "custom-types.json") ?? []).filter(\.isValid)
        allSpecs = (FileTypeCatalog.categories + savedCustom.map(\.category)).flatMap(\.specs)
        monitor = ChangeMonitor()
        needsSetup = !UserDefaults.standard.bool(forKey: Prefs.setupDone)

        log = Storage.load([LogEntry].self, from: "activity.json") ?? []
        kept = Storage.load([String: String].self, from: "kept.json")
            ?? Storage.load([String: String].self, from: "locked.json")
            ?? [:]
        if let cache = Storage.load(ScanCache.self, from: "apps.json") {
            // Re-read every cached app from disk, so names are cleaned and checked like a fresh
            // scan, apps that are gone drop out, and a damaged or edited cache can't add anything.
            installedApps = cache.apps.compactMap { $0.url.isFileURL ? AppInfo(url: $0.url) : nil }
            lastScan = cache.date
        }
        customTypes = savedCustom
        categories = FileTypeCatalog.categories + savedCustom.map(\.category)
        hiddenApps = Storage.load(Set<String>.self, from: "hidden-apps.json") ?? []
        let savedSnapshot = Storage.load([String: String].self, from: "snapshot.json")
        snapshot = savedSnapshot ?? [:]
        snapshotPaths = Storage.load([String: String].self, from: "snapshot-paths.json") ?? [:]

        Notifier.setUp()
        Storage.onProblem = { [weak self] in self?.logStorageProblems() }
        logStorageProblems()   // anything found while loading
        monitor.onCheck = { [weak self] reason in self?.handleCheck(reason) }
        monitor.onDaily = { [weak self] in self?.runDaily() }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.settingsChanged() }
        }

        pruneLog()
        refreshCandidates()
        checkForChanges(reason: .launch)
        if savedSnapshot == nil {
            addLog(LogEntry(kind: .baseline, title: "Started watching \(allSpecs.count) file types and link types"))
        }
        if !needsSetup { startServices() }
        AppState.shared = self
    }

    // MARK: - Setup

    /// Called when the user finishes the setup page.
    func finishSetup(keepCurrent: Bool) {
        UserDefaults.standard.set(true, forKey: Prefs.setupDone)
        needsSetup = false
        if keepCurrent { keepAll() }
        if Prefs.notify != .off { Notifier.requestAuthorization() }
        addLog(LogEntry(kind: .baseline, title: "Setup complete",
                        detail: keepCurrent ? "Keeping the current default apps for every file type." : nil))
        startServices()
        WindowManager.updateDockIcon()
    }

    func showWelcomeAgain() {
        needsSetup = true
        WindowManager.showMainWindow()
    }

    private func startServices() {
        guard !servicesStarted else { return }
        servicesStarted = true
        monitor.start()
        runScheduledScanAtLaunch()
    }

    private func settingsChanged() {
        monitor.applySchedule()
        WindowManager.updateDockIcon()
    }

    // MARK: - Queries used by the views

    func currentApp(for specs: [FileTypeSpec]) -> CurrentHandler {
        let apps = specs.map { handlers[$0.target.key] }
        let ids = Set(apps.map { $0?.bundleID ?? "" })
        if ids.count > 1 { return CurrentHandler(app: nil, mixed: true) }
        return CurrentHandler(app: apps.first ?? nil, mixed: false)
    }

    func candidateApps(for specs: [FileTypeSpec]) -> [AppInfo] {
        var seen = Set<String>()
        var result: [AppInfo] = []
        for spec in specs {
            for app in candidates[spec.target.key] ?? [] where seen.insert(app.bundleID).inserted {
                result.append(app)
            }
        }
        return result
            .filter { !hiddenApps.contains($0.bundleID) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func suggestedApps(_ bundleIDs: [String]) -> [AppInfo] {
        var seen = Set<String>()
        return bundleIDs.compactMap { app(forBundleID: $0) }
            .filter { !hiddenApps.contains($0.bundleID) && seen.insert($0.bundleID).inserted }
    }

    /// Installed apps offered in menus (hidden apps left out).
    var visibleApps: [AppInfo] { installedApps.filter { !hiddenApps.contains($0.bundleID) } }

    func isHidden(_ app: AppInfo) -> Bool { hiddenApps.contains(app.bundleID) }

    /// Apps listed in Applications: everything a scan found, plus apps macOS offers or
    /// uses for a managed type from anywhere else on the Mac. One entry per app.
    var knownApps: [AppInfo] {
        var byID = Dictionary(installedApps.map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, list) in registeredCopies where byID[id] == nil {
            if let first = list.min(by: { $0.location < $1.location }) { byID[id] = first }
        }
        for app in handlers.values where byID[app.bundleID] == nil {
            byID[app.bundleID] = app
        }
        return byID.values
            .filter { !$0.bundleID.isEmpty }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Every known copy of an app (offered by macOS, found by a scan, or in use now),
    /// usual locations first.
    func copies(of app: AppInfo) -> [AppInfo] {
        var byPath: [String: AppInfo] = [app.url.path: app]
        for copy in registeredCopies[app.bundleID] ?? [] { byPath[copy.url.path] = copy }
        for copy in installedApps where copy.bundleID == app.bundleID { byPath[copy.url.path] = copy }
        for copy in handlers.values where copy.bundleID == app.bundleID { byPath[copy.url.path] = copy }
        return byPath.values.sorted { ($0.location, $0.url.path) < ($1.location, $1.url.path) }
    }

    /// Paths of the copies of this app that open at least one type right now.
    func pathsInUse(of app: AppInfo) -> Set<String> {
        Set(handlers.values.filter { $0.bundleID == app.bundleID }.map(\.url.path))
    }

    /// Types that open with a copy outside the Applications folders and macOS (target key → app).
    var unusualDefaults: [String: AppInfo] {
        handlers.filter { !$0.value.location.isUsual }
    }

    func defaultsCount(for app: AppInfo) -> Int {
        handlers.values.filter { $0.bundleID == app.bundleID }.count
    }

    func keepState(for specs: [FileTypeSpec]) -> KeepState {
        let n = specs.filter { kept[$0.target.key] != nil }.count
        return n == 0 ? .notKept : (n == specs.count ? .all : .partial)
    }

    var keptCount: Int { kept.count }

    func spec(forKey key: String) -> FileTypeSpec? {
        allSpecs.first { $0.target.key == key }
    }

    /// Every copy of an app on this Mac, found by bundle ID.
    func installedCopies(ofBundleID bundleID: String) -> [AppInfo] {
        guard !bundleID.isEmpty else { return [] }
        var urls = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
        if urls.isEmpty, let one = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { urls = [one] }
        var seen = Set<String>()
        return urls.compactMap { info(for: $0) }
            .filter { $0.bundleID == bundleID && seen.insert($0.url.path).inserted }
    }

    /// The copy to use: one in the Applications folders or macOS first, preferring the copy
    /// macOS itself would pick, so a stray copy in Downloads or the Trash isn't chosen.
    func preferredCopy(among copies: [AppInfo], bundleID: String) -> AppInfo? {
        let systemChoice = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        func rank(_ app: AppInfo) -> (Int, Int, AppLocation) {
            (app.location.isUsual ? 0 : 1, app.url.path == systemChoice ? 0 : 1, app.location)
        }
        return copies.min { rank($0) < rank($1) }
    }

    func preferredCopy(ofBundleID bundleID: String) -> AppInfo? {
        preferredCopy(among: installedCopies(ofBundleID: bundleID), bundleID: bundleID)
    }

    func app(forBundleID id: String) -> AppInfo? {
        guard !id.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return info(for: url)
    }

    func info(for url: URL) -> AppInfo? {
        if let cached = appCache[url.path] { return cached }
        guard let app = AppInfo(url: url) else { return nil }
        appCache[url.path] = app
        return app
    }

    // MARK: - User actions

    /// - Parameter registerFirst: for an app picked in Finder, which macOS may not know yet.
    ///   It's registered only after the user confirms.
    func setDefault(_ app: AppInfo, for specs: [FileTypeSpec], registerFirst: Bool = false) async {
        var targets = specs.filter { handlers[$0.target.key]?.bundleID != app.bundleID }
        guard !targets.isEmpty else { return }
        guard ensureNotBusy() else { return }

        // macOS accepts any app for any type, even one that can't read it (QuickTime Player
        // for WebM video). Check what the app says it opens before changing anything.
        let unlisted = targets.filter { support(app, for: $0) != .listed }
        if !unlisted.isEmpty {
            switch confirmUnlisted(app, unlisted: unlisted, total: targets.count) {
            case .cancel:
                return
            case .onlyListed:
                let skip = Set(unlisted.map(\.target.key))
                targets.removeAll { skip.contains($0.target.key) }
                addLog(LogEntry(kind: .userChange,
                                title: "Left \(unlisted.map(\.label).joined(separator: ", ")) as \(unlisted.count == 1 ? "it was" : "they were")",
                                detail: "\(app.name) doesn't list \(unlisted.count == 1 ? "this type" : "these types") among the ones it opens."))
            case .all:
                addLog(LogEntry(kind: .userChange,
                                title: "Chose \(app.name) for \(unlisted.map(\.label).joined(separator: ", ")) anyway",
                                detail: "\(app.name) doesn't list \(unlisted.count == 1 ? "this type" : "these types") among the ones it opens, so those files may not open in it."))
            }
            guard !targets.isEmpty else { return }
        }

        let count = targets.count
        let types = count == 1 ? targets[0].label : "\(count) file types"
        guard confirmPrompts(count, title: "Set \(types) to open with \(app.name)?") else { return }
        // A restore may have started while the confirmations were open.
        guard ensureNotBusy() else { return }
        if registerFirst { DefaultApps.register(app.url) }
        await apply(appURL: app.url, bundleID: app.bundleID, name: app.name, to: targets, kind: .userChange)
    }

    /// How clearly `app` says it opens this type: listed, only in a broad category, or not at all.
    func support(_ app: AppInfo, for spec: FileTypeSpec) -> Support {
        let offered = (candidates[spec.target.key] ?? []).contains { $0.bundleID == app.bundleID }
        return DocumentSupport.support(of: app.url, for: spec.target, listedByMacOS: offered)
    }

    /// A short note for app menus: nil when the app lists every type, otherwise how many it lists.
    func supportNote(_ app: AppInfo, for specs: [FileTypeSpec]) -> String? {
        guard !specs.isEmpty else { return nil }
        let listed = specs.filter { support(app, for: $0) == .listed }.count
        if listed == specs.count { return nil }
        if specs.count == 1 { return "may not open this type" }
        return listed == 0 ? "may not open these types" : "opens \(listed) of \(specs.count)"
    }

    enum UnlistedChoice { case onlyListed, all, cancel }

    /// Asks before using an app for types it doesn't list. With some types listed, the safe
    /// choice (only those) is the default; with none listed, Cancel is.
    private func confirmUnlisted(_ app: AppInfo, unlisted: [FileTypeSpec], total: Int) -> UnlistedChoice {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let lines = unlisted.prefix(12).map { spec -> String in
            let reason = support(app, for: spec) == .general
                ? "only covered by a general category, such as \u{201C}any movie\u{201D}"
                : "not listed"
            return "\u{2022} \(spec.description) (\(spec.label)): \(reason)"
        }
        let more = unlisted.count > 12 ? "\n\u{2026}and \(unlisted.count - 12) more" : ""
        let explanation = "macOS lets you choose any app, but an app that doesn't list a type may not be able to open those files, or may show an error."
        let listedCount = total - unlisted.count
        if listedCount > 0 {
            alert.messageText = "\u{201C}\(app.name)\u{201D} lists \(listedCount) of these \(total) file types"
            alert.informativeText = "It doesn't list:\n" + lines.joined(separator: "\n") + more + "\n\n" + explanation
            alert.addButton(withTitle: "Set the \(listedCount) It Lists")
            alert.addButton(withTitle: "Set All \(total) Anyway")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: return .onlyListed
            case .alertSecondButtonReturn: return .all
            default: return .cancel
            }
        } else {
            alert.messageText = unlisted.count == 1
                ? "\u{201C}\(app.name)\u{201D} may not open \(unlisted[0].description)"
                : "\u{201C}\(app.name)\u{201D} may not open these file types"
            alert.informativeText = lines.joined(separator: "\n") + more + "\n\n" + explanation
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Use Anyway")
            return alert.runModal() == .alertSecondButtonReturn ? .all : .cancel
        }
    }

    func toggleKeep(for specs: [FileTypeSpec]) {
        if keepState(for: specs) == .all {
            specs.forEach { kept[$0.target.key] = nil }
        } else {
            for spec in specs {
                if let id = handlers[spec.target.key]?.bundleID { kept[spec.target.key] = id }
            }
        }
        saveKept()
    }

    /// True when every type that has a default app is kept.
    var allKept: Bool {
        let keepable = allSpecs.filter { handlers[$0.target.key] != nil }
        return !keepable.isEmpty && keepable.allSatisfy { kept[$0.target.key] != nil }
    }

    /// Stop keeping every type: other apps' changes are logged but not restored.
    func allowAll() {
        kept.removeAll()
        saveKept()
    }

    func keepAll() {
        for spec in allSpecs {
            if let id = handlers[spec.target.key]?.bundleID { kept[spec.target.key] = id }
        }
        saveKept()
    }

    func setKept(_ key: String, bundleID: String?) {
        kept[key] = bundleID
        saveKept()
    }

    func checkNow() {
        AppLocation.clearCache()
        DocumentSupport.clearCache()
        refreshCandidates()
        checkForChanges(reason: .manual)
    }

    func markLogRead() { unreadCount = 0 }

    func clearLog() {
        log = []
        unreadCount = 0
        Storage.save(log, to: "activity.json")
    }

    /// Accept the current settings as the new normal without logging differences.
    func resetBaseline() {
        snapshot = [:]
        pending = [:]
        checkForChanges(reason: .manual)
        addLog(LogEntry(kind: .baseline, title: "Reset baseline to the current settings"))
    }

    /// Ask before a batch that will show several macOS confirmations.
    func confirmPrompts(_ count: Int, title: String) -> Bool {
        guard count > 1, !UserDefaults.standard.bool(forKey: Prefs.suppressPromptWarning) else { return true }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "macOS asks you to confirm each change, so you'll see \(count) confirmations. Choose \u{201C}Use\u{201D} to apply a change or \u{201C}Keep\u{201D} to leave that type as it is."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't show this again"
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return false }
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: Prefs.suppressPromptWarning)
        }
        return true
    }

    /// Ask before changing many files at once. Single-file changes show no macOS
    /// confirmation, so this is the only check before a large batch.
    func confirmFileBatch(_ count: Int, title: String) -> Bool {
        guard count >= 20 else { return true }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "This changes \(count) files. Each file keeps its new app until you reset it on the Files screen."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Batch progress

    var isBatchRunning: Bool { progress != nil }

    /// Returns true when nothing else is changing defaults. Otherwise says so and returns
    /// false, so two sets of changes never run at once.
    func ensureNotBusy() -> Bool {
        guard let progress else { return true }
        let alert = NSAlert()
        alert.messageText = "RePhaze is busy"
        alert.informativeText = "\u{201C}\(progress.title)\u{201D} is still running. Try again when it finishes."
        alert.addButton(withTitle: "OK")
        alert.runModal()
        return false
    }

    func beginProgress(_ title: String, total: Int) {
        progress = BatchProgress(title: title, done: 0, total: total, current: "")
    }

    func updateProgress(current: String) { progress?.current = current }
    func stepProgress() { progress?.done += 1 }
    func endProgress() { progress = nil }
    var cancelRequested: Bool { progress?.cancelRequested ?? false }
    func cancelBatch() { progress?.cancelRequested = true }

    // MARK: - Applying changes

    /// Sets `specs` to open with the given app, one confirmation per type.
    /// Returns the number of types actually changed.
    @discardableResult
    func apply(appURL: URL, bundleID: String, name: String, to specs: [FileTypeSpec],
               kind: LogEntry.Kind, progressTitle: String? = nil) async -> Int {
        let todo = specs.filter { handlers[$0.target.key]?.bundleID != bundleID }
        guard !todo.isEmpty else { return 0 }

        // Problems macOS would report before asking the user: check them here, so a
        // declined confirmation is never mistaken for one of these.
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            addLog(LogEntry(kind: .error,
                            title: "Couldn't set \(todo.map(\.label).joined(separator: ", ")) to \(name)",
                            detail: "\(name) is no longer at \(AppInfo.displayPath(appURL))."))
            return 0
        }

        let ownsProgress = progress == nil
        if ownsProgress { beginProgress(progressTitle ?? "Setting \(name)", total: todo.count) }

        var failures: [(FileTypeSpec, String)] = []
        var declined: [FileTypeSpec] = []
        var changed = 0

        for spec in todo {
            if cancelRequested { break }
            updateProgress(current: spec.label)
            let key = spec.target.key
            // A restore checks again just before asking: the user may have turned automatic
            // restore off, or stopped keeping this type, while earlier prompts were open.
            if kind == .reverted, !(Prefs.autoRestoreOn && kept[key] == bundleID) {
                stepProgress()
                continue
            }
            pending[key] = Pending(bundleID: bundleID, kind: kind, date: Date())

            var thrown: Error?
            do {
                try await DefaultApps.setHandler(appURL, for: spec.target)
            } catch {
                thrown = error
            }

            let now = DefaultApps.currentHandler(for: spec.target).flatMap { AppInfo(url: $0) }
            if now?.bundleID == bundleID {
                changed += 1
                if kind == .userChange || kind == .profile, kept[key] != nil { kept[key] = bundleID }
            } else {
                pending[key] = nil
                if let thrown, DefaultApps.isPrePromptFailure(thrown) {
                    failures.append((spec, thrown.localizedDescription))
                } else {
                    declined.append(spec)
                }
            }
            stepProgress()
        }

        if ownsProgress { endProgress() }
        saveKept()

        if let first = failures.first {
            addLog(LogEntry(
                kind: .error,
                title: "Couldn't set \(failures.map { $0.0.label }.joined(separator: ", ")) to \(name)",
                detail: first.1
            ))
        }
        if !declined.isEmpty {
            let types = ListFormatter.localizedString(byJoining: declined.map(\.label))
            let current = Set(declined.map { handlers[$0.target.key]?.name ?? "no app" })
            let keptName = current.count == 1 ? (current.first ?? "the current app") : "the current apps"
            addLog(LogEntry(
                kind: .declined,
                title: "You kept \(keptName) for \(types)",
                detail: "You chose \u{201C}Keep\u{201D} in the macOS confirmation instead of switching to \(name).",
                types: declined.map(\.label)
            ))
        }
        checkForChanges(reason: .userAction)
        return changed
    }

    // MARK: - Change detection

    private func handleCheck(_ reason: ChangeMonitor.Reason) {
        checkForChanges(reason: reason)
    }

    private func runDaily() {
        if Prefs.check == .daily {
            refreshCandidates()
            checkForChanges(reason: .daily)
        }
        if Prefs.notify == .dailySummary { postDailySummary() }
        if Prefs.scan == .daily { Task { await scanApplications() } }
        pruneLog()
    }

    func checkForChanges(reason: ChangeMonitor.Reason) {
        pending = pending.filter { Date().timeIntervalSince($0.value.date) < 600 }

        var ours: [LogEntry.Kind: [Change]] = [:]
        var external: [Change] = []
        var copySwaps: [Change] = []
        var current: [String: AppInfo] = [:]
        var snapshotChanged = false
        var pathsChanged = false

        for spec in allSpecs {
            let key = spec.target.key
            let now = DefaultApps.currentHandler(for: spec.target).flatMap { info(for: $0) }
            if let now { current[key] = now }
            let newID = now?.bundleID ?? ""

            // Same app, different copy?
            let newPath = now.map { AppLocation.canonicalPath($0.url) } ?? ""
            if let oldPath = snapshotPaths[key], let oldID = snapshot[key], oldID == newID,
               !newID.isEmpty, !oldPath.isEmpty, oldPath != newPath {
                let oldCopy = AppInfo(url: URL(fileURLWithPath: oldPath))
                copySwaps.append(Change(spec: spec, old: oldCopy, new: now))
            }
            if snapshotPaths[key] != newPath {
                snapshotPaths[key] = newPath
                pathsChanged = true
            }

            guard let oldID = snapshot[key] else {
                // First time this type has been seen: just record it.
                snapshot[key] = newID
                snapshotChanged = true
                continue
            }
            guard oldID != newID else { continue }

            let change = Change(spec: spec, old: handlers[key] ?? app(forBundleID: oldID), new: now)
            if let p = pending[key], p.bundleID == newID {
                ours[p.kind, default: []].append(change)
                pending[key] = nil
            } else {
                external.append(change)
            }
            snapshot[key] = newID
            snapshotChanged = true
        }

        handlers = current
        if snapshotChanged { Storage.save(snapshot, to: "snapshot.json") }
        if pathsChanged { Storage.save(snapshotPaths, to: "snapshot-paths.json") }
        if !copySwaps.isEmpty { logCopySwaps(copySwaps) }

        for (kind, changes) in ours {
            for group in groupedByNewApp(changes) {
                let s = summarize(group)
                let types = ListFormatter.localizedString(byJoining: s.types)
                let title: String
                switch kind {
                case .reverted: title = "Restored \(types) to \(s.new ?? "no app")"
                case .profile: title = "\(types) now open with \(s.new ?? "no app") (from a profile)"
                default: title = "\(types) now open with \(s.new ?? "no app")"
                }
                addLog(LogEntry(kind: kind, title: title, detail: s.old.map { "Was: \($0)." },
                                types: s.types, oldApp: s.old, newApp: s.new))
            }
        }
        if !external.isEmpty { handleExternal(external, reason: reason) }
    }

    /// A different copy of the same app now opens these types. macOS chooses among copies with
    /// the same bundle ID itself, so RePhaze can't switch back by setting the default: the way
    /// to use the copy in Applications is to remove the other one.
    private func logCopySwaps(_ changes: [Change]) {
        for group in groupedByNewApp(changes) {
            guard let new = group.first?.new else { continue }
            let types = ListFormatter.localizedString(byJoining: group.map(\.spec.label))
            let place = new.location == .insideApp ? (new.containingAppName.map { "inside \($0)" } ?? "inside another app")
                                                   : "in \(new.location.title)"
            var detail = "Now: \(AppInfo.displayPath(new.url))."
            if let old = group.first?.old { detail += " Was: \(AppInfo.displayPath(old.url))." }
            if !new.location.isUsual {
                detail += " This copy is outside your Applications folders. macOS picks which copy of an app to use, so to go back to the one in Applications, move this copy to the Trash (Applications page \u{2192} select the app \u{2192} Show in Finder)."
            }
            addLog(LogEntry(kind: .externalChange,
                            title: "\(types) now open with the copy of \(new.name) \(place)",
                            detail: detail, types: group.map(\.spec.label), newApp: new.name))
            unreadCount += 1
            if Prefs.notify == .immediate {
                let keys = group.map(\.spec.target.key)
                let now = Date()
                let recentlyNotified = keys.allSatisfy { lastNotified[$0].map { now.timeIntervalSince($0) < 600 } ?? false }
                if !recentlyNotified {
                    keys.forEach { lastNotified[$0] = now }
                    Notifier.post(title: "A default app changed",
                                  body: "Not changed in RePhaze. \(types) now open with the copy of \(new.name) \(place).")
                }
            } else if Prefs.notify == .dailySummary {
                appendToDailySummary("\(types) → \(new.name) (\(place))")
            }
        }
    }

    private func handleExternal(_ changes: [Change], reason: ChangeMonitor.Reason) {
        var allReverting: [Change] = []
        let now = Date()

        for group in groupedByNewApp(changes) {
            let s = summarize(group)
            let types = ListFormatter.localizedString(byJoining: s.types)
            let title = s.new.map { "\(types) now open with \($0)" } ?? "\(types) no longer have a default app"

            var reverting: [Change] = []
            var stopped: [Change] = []
            if Prefs.autoRestoreOn {
                for change in group {
                    let key = change.spec.target.key
                    guard let wanted = kept[key], wanted != (change.new?.bundleID ?? "") else { continue }
                    if allowRevert(key) {
                        // Counted now, not when the restore runs, so the limit can't be outrun.
                        revertHistory[key, default: []].append(now)
                        reverting.append(change)
                    } else {
                        stopped.append(change)
                    }
                }
            }

            var detail: [String] = []
            if let old = s.old { detail.append("Was: \(old).") }
            if reason == .launch { detail.append("Changed while RePhaze wasn't running.") }
            if reason == .daily { detail.append("Found at the daily check.") }
            if !reverting.isEmpty { detail.append("Kept, so RePhaze is asking macOS to switch it back.") }

            addLog(LogEntry(kind: .externalChange, title: title, detail: detail.joined(separator: " "),
                            types: s.types, oldApp: s.old, newApp: s.new))
            unreadCount += 1

            // Say "stopped restoring" once per type every 10 minutes, not on every flip.
            let newlyStopped = stopped.filter { change in
                let key = change.spec.target.key
                guard (lastStoppedNotice[key].map { now.timeIntervalSince($0) >= 600 }) ?? true else { return false }
                lastStoppedNotice[key] = now
                return true
            }
            if !newlyStopped.isEmpty {
                let stoppedTypes = ListFormatter.localizedString(byJoining: newlyStopped.map(\.spec.label))
                addLog(LogEntry(
                    kind: .revertStopped,
                    title: "Stopped restoring \(stoppedTypes)",
                    detail: "It changed again 3 times in 10 minutes. Look in \(s.new ?? "the other app")'s settings for a \u{201C}make default\u{201D} or file-association option and turn it off.",
                    types: newlyStopped.map(\.spec.label)
                ))
            }

            let line = s.new.map { "\(types) → \($0)" } ?? "\(types) → no app"
            switch Prefs.notify {
            case .off:
                break
            case .immediate:
                // At most one notification per type every 10 minutes. Every change is still logged.
                let keys = group.map(\.spec.target.key)
                let recentlyNotified = keys.allSatisfy { key in
                    lastNotified[key].map { now.timeIntervalSince($0) < 600 } ?? false
                }
                if !recentlyNotified {
                    keys.forEach { lastNotified[$0] = now }
                    var body = "Not changed in RePhaze. "
                    body += s.new.map { "\(types) now open with \($0)" } ?? "\(types) have no default app"
                    body += s.old.map { " instead of \($0)." } ?? "."
                    Notifier.post(title: "A default app changed", body: body)
                }
            case .dailySummary:
                appendToDailySummary(line)
            }

            allReverting += reverting
        }

        if !allReverting.isEmpty { enqueueRestores(allReverting) }
    }

    /// Adds restores to the queue and starts it if it isn't running. A newer change to a type
    /// replaces an older one still waiting.
    private func enqueueRestores(_ changes: [Change]) {
        for change in changes {
            restoreQueue.removeAll { $0.spec.target.key == change.spec.target.key }
            restoreQueue.append(change)
        }
        guard !restoreRunning else { return }
        restoreRunning = true
        Task { await runRestoreQueue() }
    }

    /// Runs queued restores one batch at a time, waiting behind any other changes in progress.
    private func runRestoreQueue() async {
        while !restoreQueue.isEmpty {
            while isBatchRunning {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            // Turned off while waiting: drop what's queued.
            guard Prefs.autoRestoreOn else {
                restoreQueue.removeAll()
                break
            }
            let batch = restoreQueue
            restoreQueue.removeAll()
            await revert(batch)
        }
        restoreRunning = false
    }

    private func revert(_ changes: [Change]) async {
        let byWanted = Dictionary(grouping: changes) { kept[$0.spec.target.key] ?? "" }
        for (bundleID, group) in byWanted where !bundleID.isEmpty {
            guard let app = preferredCopy(ofBundleID: bundleID) else {
                addLog(LogEntry(kind: .error, title: "Couldn't restore \(group.map(\.spec.label).joined(separator: ", "))",
                                detail: "The kept app (\(bundleID)) is no longer installed. Choose a new default and keep it again."))
                continue
            }
            await apply(appURL: app.url, bundleID: bundleID, name: app.name, to: group.map(\.spec),
                        kind: .reverted, progressTitle: "Restoring \(app.name)")
        }
    }

    private func allowRevert(_ key: String) -> Bool {
        let recent = (revertHistory[key] ?? []).filter { Date().timeIntervalSince($0) < 600 }
        revertHistory[key] = recent
        return recent.count < 3
    }

    // MARK: - Daily summary

    private func appendToDailySummary(_ line: String) {
        let d = UserDefaults.standard
        var lines = d.stringArray(forKey: Prefs.pendingSummary) ?? []
        if lines.count < Self.maxSummaryLines {
            lines.append(line)
            d.set(lines, forKey: Prefs.pendingSummary)
        } else {
            // Past the cap, only count them.
            d.set(d.integer(forKey: Prefs.pendingSummaryOverflow) + 1, forKey: Prefs.pendingSummaryOverflow)
        }
    }

    private func postDailySummary() {
        let d = UserDefaults.standard
        let lines = d.stringArray(forKey: Prefs.pendingSummary) ?? []
        guard !lines.isEmpty else { return }
        let overflow = d.integer(forKey: Prefs.pendingSummaryOverflow)
        d.set([String](), forKey: Prefs.pendingSummary)
        d.set(0, forKey: Prefs.pendingSummaryOverflow)
        let count = lines.count + overflow
        var body = lines.prefix(4).joined(separator: "; ")
        if count > 4 { body += "; and \(count - 4) more" }
        Notifier.post(title: "\(count) default-app change\(count == 1 ? "" : "s") since the last summary", body: body)
    }

    // MARK: - Scanning

    private func runScheduledScanAtLaunch() {
        switch Prefs.scan {
        case .never:
            break
        case .firstLaunch:
            if installedApps.isEmpty { Task { await scanApplications() } }
        case .everyLaunch:
            Task { await scanApplications() }
        case .daily:
            if (lastScan.map { Date().timeIntervalSince($0) > 86_400 }) ?? true {
                Task { await scanApplications() }
            }
        }
    }

    /// Reads the application folders. Changes nothing on the Mac.
    func scanApplications() async {
        guard !isScanning else { return }
        isScanning = true
        let previous = Dictionary(installedApps.map { ($0.bundleID, $0) }, uniquingKeysWith: { a, _ in a })

        let found = await Task.detached(priority: .userInitiated) { AppScanner.scan() }.value

        let added = found.filter { previous[$0.bundleID] == nil }
        let updated = found.filter { app in
            guard let old = previous[app.bundleID] else { return false }
            return old.version != app.version
        }

        installedApps = found
        let date = Date()
        lastScan = date
        isScanning = false
        appCache.removeAll()
        AppLocation.clearCache()
        DocumentSupport.clearCache()
        Storage.save(ScanCache(date: date, apps: found), to: "apps.json")
        refreshCandidates()

        var details: [String] = []
        if !previous.isEmpty {
            if !added.isEmpty { details.append("New: " + ListFormatter.localizedString(byJoining: added.map(\.name))) }
            if !updated.isEmpty {
                details.append("Updated: " + ListFormatter.localizedString(byJoining: updated.map { "\($0.name) \($0.version ?? "")" }))
            }
        }
        addLog(LogEntry(
            kind: .scan,
            title: "Scanned applications: found \(found.count)",
            detail: details.isEmpty ? nil : details.joined(separator: "\n")
        ))
    }

    // MARK: - Custom file types

    /// Extensions already on the File Types list (built-in or added by the user).
    private var knownExtensions: [String: String] {
        var known: [String: String] = [:]
        for category in categories {
            for spec in category.specs where spec.label.hasPrefix(".") {
                known[String(spec.label.dropFirst()).lowercased()] = category.name
            }
        }
        return known
    }

    /// Reasons these extensions can't be added, one line each (empty = fine).
    func customTypeProblems(_ extensions: [String]) -> [String] {
        if extensions.count > CustomFileType.maxExtensions {
            return ["Add at most \(CustomFileType.maxExtensions) extensions at a time."]
        }
        let known = knownExtensions
        return extensions.compactMap { ext in
            if !CustomFileType.isValidExtension(ext) {
                return "\u{201C}\(ext.prefix(40))\u{201D} isn't a file extension. Use letters, numbers, - + or _, up to 32 characters."
            }
            return known[ext].map { ".\(ext) is already on the File Types list, under \u{201C}\($0)\u{201D}." }
        }
    }

    func addCustomType(name: String, extensions: [String]) {
        guard !extensions.isEmpty, customTypeProblems(extensions).isEmpty else { return }
        let trimmed = String(AppInfo.clean(name, maxLength: CustomFileType.maxNameLength))
        let fallback = extensions.count == 1
            ? CustomFileType.describe(extensions[0])
            : extensions.map { ".\($0)" }.joined(separator: ", ")
        let custom = CustomFileType(name: trimmed.isEmpty ? fallback : trimmed, extensions: extensions)
        customTypes.append(custom)
        saveCustomTypes()
        addLog(LogEntry(kind: .baseline,
                        title: "Added \u{201C}\(custom.name)\u{201D} to File Types",
                        detail: "Now watching \(extensions.map { ".\($0)" }.joined(separator: ", ")).",
                        types: extensions.map { ".\($0)" }))
    }

    /// Stop watching a custom type. Which app opens those files doesn't change.
    func removeCustomType(categoryID: String) {
        guard let custom = customTypes.first(where: { $0.categoryID == categoryID }) else { return }
        for spec in custom.category.specs { kept[spec.target.key] = nil }
        saveKept()
        customTypes.removeAll { $0.id == custom.id }
        saveCustomTypes()
        addLog(LogEntry(kind: .baseline,
                        title: "Removed \u{201C}\(custom.name)\u{201D} from File Types",
                        detail: "RePhaze no longer watches these files. Which app opens them hasn't changed."))
    }

    private func saveCustomTypes() {
        Storage.save(customTypes, to: "custom-types.json")
        categories = FileTypeCatalog.categories + customTypes.map(\.category)
        allSpecs = categories.flatMap(\.specs)
        refreshCandidates()
        // New types are recorded quietly; their current app becomes the starting point.
        checkForChanges(reason: .manual)
    }

    /// Hide an app from RePhaze's lists and menus. macOS isn't affected.
    func hide(_ app: AppInfo) {
        hiddenApps.insert(app.bundleID)
        Storage.save(hiddenApps, to: "hidden-apps.json")
        addLog(LogEntry(kind: .scan, title: "Hid \(app.name) from RePhaze",
                        detail: "It no longer appears in Supported Apps or app menus. Find it under All Apps to show it again."))
    }

    func unhide(_ app: AppInfo) {
        hiddenApps.remove(app.bundleID)
        Storage.save(hiddenApps, to: "hidden-apps.json")
        addLog(LogEntry(kind: .scan, title: "Showing \(app.name) in RePhaze again"))
    }

    // MARK: - Helpers

    func refreshCandidates() {
        var result: [String: [AppInfo]] = [:]
        var copies: [String: [String: AppInfo]] = [:]   // bundle ID → path → app
        for spec in allSpecs {
            let apps = DefaultApps.candidates(for: spec.target).compactMap { info(for: $0) }
            for app in apps { copies[app.bundleID, default: [:]][app.url.path] = app }
            result[spec.target.key] = AppInfo.unique(apps)
        }
        candidates = result
        registeredCopies = copies.mapValues { Array($0.values) }
    }

    private func groupedByNewApp(_ changes: [Change]) -> [[Change]] {
        Dictionary(grouping: changes) { $0.new?.bundleID ?? "" }
            .values
            .sorted { ($0.first?.spec.label ?? "") < ($1.first?.spec.label ?? "") }
    }

    private func summarize(_ group: [Change]) -> (types: [String], old: String?, new: String?) {
        let olds = Set(group.map { $0.old?.name ?? "" })
        let old: String? = olds.count == 1 ? olds.first.flatMap { $0.isEmpty ? nil : $0 } : "several apps"
        return (group.map(\.spec.label), old, group.first?.new?.name)
    }

    /// Logs problems with RePhaze's own data files (a damaged file set aside, a failed save).
    private func logStorageProblems() {
        for problem in Storage.takeProblems() {
            addLog(LogEntry(kind: .error, title: "Problem with RePhaze's data files", detail: problem))
        }
    }

    func addLog(_ entry: LogEntry) {
        guard Prefs.shouldLog(entry.kind) else { return }
        log.insert(entry, at: 0)
        if log.count > Self.maxLogEntries { log.removeLast(log.count - Self.maxLogEntries) }
        scheduleLogSave()
    }

    /// Saves the log now if it hasn't been saved in the last 2 seconds, otherwise once
    /// that window ends, so a burst of entries means one write, not hundreds.
    private func scheduleLogSave() {
        guard logSaveTask == nil else { return }
        let wait = max(0, 2 - Date().timeIntervalSince(lastLogSave))
        if wait == 0 { saveLogNow(); return }
        logSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            self?.saveLogNow()
        }
    }

    /// Writes the log to disk immediately. Also called when RePhaze quits.
    func saveLogNow() {
        logSaveTask?.cancel()
        logSaveTask = nil
        lastLogSave = Date()
        Storage.save(log, to: "activity.json")
    }

    func pruneLog() {
        let days = Prefs.retention
        guard days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let before = log.count
        log.removeAll { $0.date < cutoff }
        if log.count != before { Storage.save(log, to: "activity.json") }
    }

    private func saveKept() {
        Storage.save(kept, to: "kept.json")
    }
}
