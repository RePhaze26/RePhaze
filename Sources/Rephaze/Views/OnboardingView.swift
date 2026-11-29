import ServiceManagement
import SwiftUI

/// First launch: a welcome screen, then one setup page, then the File Types screen.
struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var step = LocalState(0)
    @StateObject private var keepCurrent = LocalState(false)

    var body: some View {
        if step.value == 0 {
            welcome
        } else {
            setup
        }
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Welcome to RePhaze")
                .font(.largeTitle.weight(.semibold))
            VStack(spacing: 10) {
                Text("RePhaze shows which app opens each kind of file, lets you change it, and keeps a log whenever anything else changes it.")
                Text("macOS doesn't let any app block those changes. RePhaze watches for them, tells you, and can offer to switch them back.")
                    .foregroundStyle(.secondary)
            }
            .font(.title3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 520)
            Button("Set Up") { step.value = 1 }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .padding(.top, 8)
            Spacer()
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var setup: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Text("Set up RePhaze")
                        .font(.title2.weight(.semibold))
                    CaptionText("The recommended choices are already selected. You can change any of these later in Settings.")
                }
                Section("How RePhaze shows up") {
                    DockModeControl()
                    LoginItemControl()
                }
                Section("File types to keep") {
                    Picker("Which types to keep", selection: $keepCurrent.value) {
                        Text("I'll choose later").tag(false)
                        Text("Keep my current defaults").tag(true)
                    }
                    .pickerStyle(.radioGroup)
                    CaptionText("A kept type is one you want to stay with its app. RePhaze logs every change either way.")
                    RestoreControl()
                }
                Section("Checking") {
                    CheckModeControl(showInterval: false)
                }
                Section("Notifications") {
                    NotifyControl()
                }
                Section("Applications") {
                    ScanControl()
                }
                Section("Activity log") {
                    LogControl()
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Back") { step.value = 0 }
                Spacer()
                Button("Use Recommended") { useRecommended() }
                Button("Continue") { state.finishSetup(keepCurrent: keepCurrent.value) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
    }

    private func useRecommended() {
        Prefs.resetToRecommended()
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        state.finishSetup(keepCurrent: false)
    }
}
