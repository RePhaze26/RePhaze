import SwiftUI

@main
struct RephazeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        // A single-window scene: ⌘N can't open duplicate copies of the main window.
        Window("RePhaze", id: "main") {
            ContentView()
                .environmentObject(state)
                .environmentObject(state.profiles)
                .environmentObject(state.fileRules)
                .frame(minWidth: 900, minHeight: 580)
                .tint(Brand.signal)
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About RePhaze") { Brand.showAbout() }
            }
            CommandGroup(after: .help) {
                Button("Show Welcome Again") { state.showWelcomeAgain() }
            }
        }

        MenuBarExtra {
            MenuBarView().environmentObject(state)
        } label: {
            Brand.menuBarImage(alert: state.unreadCount > 0)
        }

        Settings {
            SettingsView().environmentObject(state)
                .tint(Brand.signal)
        }
    }
}

/// Opens the main window from places SwiftUI's environment can't reach (the Dock, the menu bar),
/// and shows or hides the Dock icon for the "Menu bar only" option.
@MainActor
enum WindowManager {
    /// Set by views that can see SwiftUI's `openWindow` action.
    static var openMain: (() -> Void)?

    static func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        openMain?()
        NSApp.activate(ignoringOtherApps: true)
    }

    static var hasVisibleWindow: Bool {
        NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    }

    static func updateDockIcon() {
        if Prefs.dock == .menuBarOnly && !hasVisibleWindow {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var closeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare binary via `swift run`.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // In "Menu bar only" mode, drop the Dock icon once the last window closes.
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                WindowManager.updateDockIcon()
            }
        }
    }

    /// Save any log entries still waiting to be written.
    @MainActor func applicationWillTerminate(_ notification: Notification) {
        AppState.shared?.saveLogNow()
    }

    /// Keep watching from the menu bar after the window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A click on the Dock icon with no window open reopens the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag, WindowManager.openMain != nil {
            WindowManager.showMainWindow()
            return false
        }
        return true
    }
}
