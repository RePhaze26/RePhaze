import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var confirmReset = LocalState(false)

    var body: some View {
        Form {
            Section("General") {
                DockModeControl()
                LoginItemControl()
            }
            Section("Restoring") {
                RestoreControl()
            }
            Section("Checking") {
                CheckModeControl(showInterval: true)
            }
            Section("Notifications") {
                NotifyControl()
                Button("Send Test Notification") {
                    Notifier.requestAuthorization()
                    Notifier.post(title: "RePhaze", body: "Notifications are working.")
                }
            }
            Section("Applications") {
                ScanControl()
            }
            Section("Activity Log") {
                LogControl()
            }
            Section("Advanced") {
                HStack {
                    Button("Show Welcome Again") { state.showWelcomeAgain() }
                    Button("Show Confirmation Warnings Again") {
                        UserDefaults.standard.set(false, forKey: Prefs.suppressPromptWarning)
                    }
                    Button("Reset Baseline\u{2026}") { confirmReset.value = true }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 640)
        .confirmationDialog("Accept the current default apps as normal?", isPresented: $confirmReset.value) {
            Button("Reset Baseline") { state.resetBaseline() }
        } message: {
            Text("RePhaze will treat today's settings as the starting point. Kept types stay kept.")
        }
    }
}
