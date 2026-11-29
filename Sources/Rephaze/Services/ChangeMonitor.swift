import AppKit

/// Decides *when* to check the default-app settings. AppState decides what changed.
///
/// Continuous mode reacts when the LaunchServices settings folder changes on disk,
/// when an app launches, when the Mac wakes, and on an interval.
/// Daily mode checks once a day at the user's chosen time (or at the next wake or
/// launch if the Mac was asleep or off then).
/// The daily timer runs in both modes: it also drives the daily summary and log cleanup.
@MainActor
final class ChangeMonitor {
    enum Reason: String {
        case launch, fileSystem, timer, appLaunched, wake, manual, userAction, daily
    }

    var onCheck: (@MainActor (Reason) -> Void)?
    var onDaily: (@MainActor () -> Void)?

    private var source: DispatchSourceFileSystemObject?
    private var intervalTimer: Timer?
    private var dailyTimer: Timer?
    private var debounce: Task<Void, Never>?
    /// The follow-up check 30 seconds after an app launches. One at a time: a new launch
    /// replaces it, so launching many apps doesn't pile up checks.
    private var launchFollowUp: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private var appliedSignature = ""

    static let launchServicesFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences/com.apple.LaunchServices", isDirectory: true)

    private var continuous: Bool { Prefs.check == .continuous }

    func start() {
        guard !started else { return }
        started = true
        if UserDefaults.standard.object(forKey: Prefs.lastDailyRun) == nil {
            UserDefaults.standard.set(Date(), forKey: Prefs.lastDailyRun)
        }
        observeWorkspace()
        applySchedule(force: true)
        runDailyIfMissed()
    }

    /// Re-read the schedule settings. Cheap to call often: does nothing if they haven't changed.
    func applySchedule(force: Bool = false) {
        guard started else { return }
        let signature = "\(Prefs.check.rawValue)|\(Prefs.checkInterval)|\(Prefs.dailyTime)"
        guard force || signature != appliedSignature else { return }
        appliedSignature = signature

        if continuous {
            if source == nil { watchLaunchServicesFolder() }
            restartIntervalTimer()
        } else {
            source?.cancel()
            source = nil
            intervalTimer?.invalidate()
            intervalTimer = nil
        }
        scheduleDaily()
    }

    /// Coalesce bursts of events (one settings write can fire several).
    func schedule(_ reason: Reason, after seconds: Double = 1.5) {
        debounce?.cancel()
        debounce = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.onCheck?(reason)
        }
    }

    private func restartIntervalTimer() {
        intervalTimer?.invalidate()
        intervalTimer = Timer.scheduledTimer(withTimeInterval: Prefs.checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // The folder may not have existed earlier (a brand-new user account): try again.
                if self.continuous, self.source == nil { self.watchLaunchServicesFolder() }
                self.onCheck?(.timer)
            }
        }
    }

    private func scheduleDaily() {
        dailyTimer?.invalidate()
        let timer = Timer(fire: Prefs.nextDailyDate(), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.runDaily() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dailyTimer = timer
    }

    private func runDailyIfMissed() {
        let last = UserDefaults.standard.object(forKey: Prefs.lastDailyRun) as? Date ?? .distantPast
        if last < Prefs.previousDailyDate() { runDaily() }
    }

    private func runDaily() {
        UserDefaults.standard.set(Date(), forKey: Prefs.lastDailyRun)
        onDaily?()
        scheduleDaily()
    }

    private func watchLaunchServicesFolder() {
        // The settings file is replaced atomically, so watch its folder rather than the file.
        let fd = open(Self.launchServicesFolder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend, .attrib, .revoke], queue: .main
        )
        src.setEventHandler { [weak self, weak src] in
            let events = src?.data ?? []
            Task { @MainActor in
                guard let self else { return }
                // If the folder itself was deleted or renamed, this watcher would be stuck on the
                // old one: start over on the folder at the usual path.
                if events.contains(.delete) || events.contains(.rename) || events.contains(.revoke) {
                    self.rearmWatcher()
                }
                self.schedule(.fileSystem)
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    private func rearmWatcher() {
        source?.cancel()
        source = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, self.continuous, self.source == nil else { return }
            self.watchLaunchServicesFolder()
        }
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter

        observers.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.appLaunched() }
        })

        observers.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.woke() }
        })
    }

    private func appLaunched() {
        guard continuous else { return }
        // Apps usually claim file types within a few seconds of launching; check twice.
        schedule(.appLaunched, after: 5)
        launchFollowUp?.cancel()
        launchFollowUp = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let self, self.continuous else { return }
            self.schedule(.appLaunched, after: 0)
        }
    }

    private func woke() {
        if continuous { schedule(.wake, after: 5) }
        // Timers don't fire during sleep: catch up on a missed daily run.
        runDailyIfMissed()
        scheduleDaily()
    }
}
