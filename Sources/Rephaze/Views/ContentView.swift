import AppKit
import SwiftUI

enum SidebarItem: Hashable {
    case fileTypes, files, profiles, activity, apps
}

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    @StateObject private var selection = LocalState<SidebarItem?>(.fileTypes)
    /// Keep the sidebar showing; a wide page shouldn't be able to push it away.
    @StateObject private var columns = LocalState(NavigationSplitViewVisibility.all)

    var body: some View {
        Group {
            if state.needsSetup {
                OnboardingView()
            } else {
                NavigationSplitView(columnVisibility: $columns.value) {
                    List(selection: $selection.value) {
                        Label("File Types", systemImage: "doc.on.doc")
                            .tag(SidebarItem.fileTypes)
                        Label("Files", systemImage: "doc")
                            .tag(SidebarItem.files)
                        Label("Profiles", systemImage: "person.crop.rectangle.stack")
                            .tag(SidebarItem.profiles)
                        Label("Activity", systemImage: "clock.arrow.circlepath")
                            .badge(state.unreadCount)
                            .tag(SidebarItem.activity)
                        Label("Applications", systemImage: "square.grid.2x2")
                            .tag(SidebarItem.apps)
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        CheckForUpdatesButton()
                    }
                    .navigationSplitViewColumnWidth(min: 190, ideal: 210)
                } detail: {
                    switch selection.value ?? .fileTypes {
                    case .fileTypes: FileTypesView()
                    case .files: FilesView()
                    case .profiles: ProfilesView()
                    case .activity: ActivityLogView()
                    case .apps: InstalledAppsView()
                    }
                }
                .onChange(of: selection.value) { _ in columns.value = .all }
                .safeAreaInset(edge: .bottom) {
                    if let progress = state.progress {
                        BatchProgressBar(progress: progress)
                    }
                }
            }
        }
        .onAppear {
            WindowManager.openMain = { openWindow(id: "main") }
            WindowManager.updateDockIcon()
        }
    }
}

/// Bottom of the sidebar. Opens the website's Install page in the browser; RePhaze itself
/// still makes no network connections and never checks for anything on its own.
struct CheckForUpdatesButton: View {
    private static let installPage = URL(string: "https://rephaze.app/install.html")!

    private var version: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                NSWorkspace.shared.open(Self.installPage)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(Brand.signal)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Check for Updates")
                        if let version {
                            Text("You have version \(version)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .help("Opens rephaze.app in your browser to see the latest version. RePhaze itself doesn't connect to the internet.")
        }
        .background(.bar)
    }
}

/// Shown while a batch of changes waits on macOS confirmations.
struct BatchProgressBar: View {
    @EnvironmentObject var state: AppState
    let progress: BatchProgress

    var body: some View {
        HStack(spacing: 12) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .frame(width: 140)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(progress.title): \(min(progress.done + 1, progress.total)) of \(progress.total)")
                    .fontWeight(.medium)
                Text(progress.current.isEmpty ? "Waiting for macOS\u{2026}" : "Confirm \(progress.current) in the macOS dialog")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(progress.cancelRequested ? "Stopping\u{2026}" : "Stop") { state.cancelBatch() }
                .disabled(progress.cancelRequested)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
