import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("Watching \(state.allSpecs.count) types · \(state.keptCount) kept")

        if state.unreadCount > 0 {
            Text("\(state.unreadCount) change\(state.unreadCount == 1 ? "" : "s") not made in RePhaze")
        }

        Divider()

        if state.log.isEmpty {
            Text("No activity yet")
        } else {
            ForEach(state.log.prefix(5)) { entry in
                Text(entry.title).lineLimit(1)
            }
        }

        Divider()

        Button("Open RePhaze\u{2026}") {
            WindowManager.openMain = { openWindow(id: "main") }
            WindowManager.showMainWindow()
        }
        Button("Check Now") { state.checkNow() }

        Divider()

        Button("Quit RePhaze") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
