import ServiceManagement
import SwiftUI

// Controls shared by the setup page and the Settings window, so the two can't disagree.
// Each one reads and writes UserDefaults directly; AppState picks up changes on its own.

struct CaptionText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct DockModeControl: View {
    @AppStorage(Prefs.dockMode) var dockMode: DockMode = .dockAndMenuBar

    var body: some View {
        Picker("Show RePhaze in", selection: $dockMode) {
            ForEach(DockMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.radioGroup)
        CaptionText(dockMode.explanation)
    }
}

struct LoginItemControl: View {
    @StateObject var enabled = LocalState(SMAppService.mainApp.status == .enabled)
    @StateObject var error = LocalState<String?>(nil)

    var body: some View {
        Toggle("Open RePhaze at login", isOn: $enabled.value)
            .onChange(of: enabled.value) { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    error.value = nil
                } catch let failure {
                    error.value = failure.localizedDescription
                    enabled.value = SMAppService.mainApp.status == .enabled
                }
            }
        if let message = error.value {
            Text(message).font(.caption).foregroundStyle(.red)
        }
    }
}

struct RestoreControl: View {
    @AppStorage(Prefs.autoRestore) var autoRestore = false

    var body: some View {
        Toggle("Automatically restore kept file types", isOn: $autoRestore)
        CaptionText("When another app changes a type you've kept, RePhaze asks macOS to switch it back. macOS shows a confirmation for each type, and you can decline it.")
    }
}

struct DailyTimePicker: View {
    let label: String
    @AppStorage(Prefs.dailyMinutes) var minutes = 9 * 60

    var body: some View {
        DatePicker(label, selection: Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes = (parts.hour ?? 9) * 60 + (parts.minute ?? 0)
            }
        ), displayedComponents: .hourAndMinute)
    }
}

struct CheckModeControl: View {
    var showInterval = true
    @AppStorage(Prefs.checkMode) var mode: CheckMode = .continuous
    @AppStorage(Prefs.interval) var interval = 60.0

    var body: some View {
        Picker("When to check", selection: $mode) {
            ForEach(CheckMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.radioGroup)
        switch mode {
        case .continuous:
            if showInterval {
                Picker("Also re-check every", selection: $interval) {
                    Text("15 seconds").tag(15.0)
                    Text("30 seconds").tag(30.0)
                    Text("1 minute").tag(60.0)
                    Text("5 minutes").tag(300.0)
                }
            }
            CaptionText("RePhaze notices changes within seconds, and re-checks after apps launch and when your Mac wakes.")
        case .daily:
            DailyTimePicker(label: "Check at")
            CaptionText("One check a day compares your defaults with the day before. A change is logged when it's found, which can be hours after it was made; a change made and undone between checks isn't seen; and kept types are only restored at check time. If your Mac is asleep or off at that time, the check runs when it next wakes.")
        }
    }
}

struct NotifyControl: View {
    @AppStorage(Prefs.notifyMode) var mode: NotifyMode = .off
    @AppStorage(Prefs.checkMode) var checkMode: CheckMode = .continuous

    var body: some View {
        Picker("Notifications", selection: $mode) {
            ForEach(NotifyMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.radioGroup)
        .onChange(of: mode) { newMode in
            if newMode != .off { Notifier.requestAuthorization() }
        }
        switch mode {
        case .off:
            CaptionText("Changes still appear in Activity and as a count on the menu bar icon.")
        case .immediate:
            CaptionText("A notification each time a default app changes outside RePhaze. macOS will ask for permission.")
        case .dailySummary:
            if checkMode == .daily {
                CaptionText("Sent right after the daily check, at the same time. macOS will ask for permission.")
            } else {
                DailyTimePicker(label: "Send summary at")
                CaptionText("One notification a day listing changes since the last summary. macOS will ask for permission.")
            }
        }
    }
}

struct ScanControl: View {
    @AppStorage(Prefs.scanSchedule) var schedule: ScanSchedule = .firstLaunch

    var body: some View {
        Picker("Look for installed apps", selection: $schedule) {
            ForEach(ScanSchedule.allCases) { Text($0.title).tag($0) }
        }
        CaptionText("Reads your Applications folders to list every app, including ones that don't say which files they open. Reading changes nothing.")
    }
}

struct LogControl: View {
    @AppStorage(Prefs.logOwnChanges) var own = true
    @AppStorage(Prefs.logRestores) var restores = true
    @AppStorage(Prefs.logErrors) var errors = true
    @AppStorage(Prefs.logScans) var scans = true
    @AppStorage(Prefs.retentionDays) var days = 90

    var body: some View {
        Toggle("Changes by other apps", isOn: .constant(true))
            .disabled(true)
        CaptionText("Always logged: this is what RePhaze is for.")
        Toggle("Changes you make in RePhaze", isOn: $own)
        Toggle("Restores, and restores stopped after repeated changes", isOn: $restores)
        Toggle("Errors", isOn: $errors)
        Toggle("App scans", isOn: $scans)

        Toggle("Keep log entries forever", isOn: Binding(
            get: { days == 0 },
            set: { days = $0 ? 0 : 90 }
        ))
        if days > 0 {
            HStack {
                Text("Keep log entries for")
                TextField("Days", value: $days, format: .number)
                    .frame(width: 70)
                    .multilineTextAlignment(.trailing)
                Stepper("Days", value: $days, in: 1...36_500)
                    .labelsHidden()
                Text(days == 1 ? "day" : "days")
            }
            CaptionText("Older entries are removed once a day. Export the log from Activity to keep a copy.")
        }
    }
}
