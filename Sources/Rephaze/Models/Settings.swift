import Foundation

// MARK: - Setting choices

enum DockMode: String, CaseIterable, Identifiable {
    case dockAndMenuBar, menuBarOnly
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dockAndMenuBar: return "Dock and menu bar"
        case .menuBarOnly: return "Menu bar only"
        }
    }

    var explanation: String {
        switch self {
        case .dockAndMenuBar:
            return "Closing the window leaves RePhaze in the Dock. Click the Dock icon or the menu bar icon to reopen it."
        case .menuBarOnly:
            return "Once the window is closed there's no Dock icon and RePhaze isn't in ⌘Tab. Open it from the menu bar icon."
        }
    }
}

enum CheckMode: String, CaseIterable, Identifiable {
    case continuous, daily
    var id: String { rawValue }

    var title: String {
        switch self {
        case .continuous: return "Continuously"
        case .daily: return "Once a day at a set time"
        }
    }
}

enum NotifyMode: String, CaseIterable, Identifiable {
    case off, immediate, dailySummary
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .immediate: return "As changes happen"
        case .dailySummary: return "Daily summary at a set time"
        }
    }
}

enum ScanSchedule: String, CaseIterable, Identifiable {
    case never, firstLaunch, everyLaunch, daily
    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: return "Never"
        case .firstLaunch: return "On first launch"
        case .everyLaunch: return "Every launch"
        case .daily: return "Daily"
        }
    }
}

// MARK: - Keys, defaults and typed access

enum Prefs {
    static let setupDone = "setupDone"
    static let dockMode = "dockMode"
    static let autoRestore = "autoRestoreKept"
    static let notifyMode = "notifyMode"
    static let checkMode = "checkMode"
    static let interval = "checkIntervalSeconds"
    static let dailyMinutes = "dailyMinutes"          // minutes after local midnight
    static let scanSchedule = "scanSchedule"
    static let logOwnChanges = "logOwnChanges"
    static let logRestores = "logRestores"
    static let logErrors = "logErrors"
    static let logScans = "logScans"
    static let retentionDays = "logRetentionDays"     // 0 = keep forever
    static let suppressPromptWarning = "suppressPromptCountWarning"
    static let lastDailyRun = "lastDailyRun"
    static let pendingSummary = "pendingDailySummary"
    static let pendingSummaryOverflow = "pendingDailySummaryOverflow"

    /// The recommended settings. Notifications and automatic restore are off:
    /// Rephaze changes nothing unless the user asks it to.
    static let recommended: [String: Any] = [
        setupDone: false,
        dockMode: DockMode.dockAndMenuBar.rawValue,
        autoRestore: false,
        notifyMode: NotifyMode.off.rawValue,
        checkMode: CheckMode.continuous.rawValue,
        interval: 60.0,
        dailyMinutes: 9 * 60,
        scanSchedule: ScanSchedule.firstLaunch.rawValue,
        logOwnChanges: true,
        logRestores: true,
        logErrors: true,
        logScans: true,
        retentionDays: 90,
    ]

    /// Keys a user chooses (everything above except internal state).
    static let userSettingKeys: [String] = [
        dockMode, autoRestore, notifyMode, checkMode, interval, dailyMinutes,
        scanSchedule, logOwnChanges, logRestores, logErrors, logScans, retentionDays,
    ]

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: recommended)
    }

    static func resetToRecommended() {
        userSettingKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    private static var store: UserDefaults { UserDefaults.standard }

    static var dock: DockMode { DockMode(rawValue: store.string(forKey: dockMode) ?? "") ?? .dockAndMenuBar }
    static var check: CheckMode { CheckMode(rawValue: store.string(forKey: checkMode) ?? "") ?? .continuous }
    static var notify: NotifyMode { NotifyMode(rawValue: store.string(forKey: notifyMode) ?? "") ?? .off }
    static var scan: ScanSchedule { ScanSchedule(rawValue: store.string(forKey: scanSchedule) ?? "") ?? .firstLaunch }
    static var autoRestoreOn: Bool { store.bool(forKey: autoRestore) }
    static var checkInterval: Double { max(store.double(forKey: interval), 15) }
    static var dailyTime: Int { min(max(store.integer(forKey: dailyMinutes), 0), 24 * 60 - 1) }
    static var retention: Int { max(store.integer(forKey: retentionDays), 0) }

    static func shouldLog(_ kind: LogEntry.Kind) -> Bool {
        switch kind.group {
        case .others, .system: return kind == .scan ? store.bool(forKey: logScans) : true
        case .yours: return store.bool(forKey: logOwnChanges)
        case .restores: return store.bool(forKey: logRestores)
        case .errors: return store.bool(forKey: logErrors)
        }
    }

    // MARK: Daily time

    /// The next time the daily check / summary should run.
    static func nextDailyDate(after date: Date = Date()) -> Date {
        let calendar = Calendar.current
        let minutes = dailyTime
        let today = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: date) ?? date
        if today > date { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
    }

    /// The most recent daily time that has already passed.
    static func previousDailyDate(before date: Date = Date()) -> Date {
        let next = nextDailyDate(after: date)
        return Calendar.current.date(byAdding: .day, value: -1, to: next) ?? next.addingTimeInterval(-86_400)
    }

    static var dailyTimeText: String {
        let date = Calendar.current.date(bySettingHour: dailyTime / 60, minute: dailyTime % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
