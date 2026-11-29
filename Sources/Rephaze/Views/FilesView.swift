import SwiftUI
import UniformTypeIdentifiers

/// Set specific files to open with a specific app, by dropping them here.
/// The same as Finder's Get Info → Open with (without Change All), which most people don't know about.
struct FilesView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var files: FileRulesStore
    @StateObject private var settingFiles = LocalState<FileSelection?>(nil)
    @StateObject private var dropTargeted = LocalState(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Make specific files open with a specific app, without changing the default for every file of that type. Drop files below to see what they open with now, choose an app, or reset them to their default app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            DropZone(targeted: dropTargeted.value) { chooseFiles() }
                .frame(maxHeight: .infinity)

            Text("A file's own app overrides its type's default on File Types. Copying a file usually keeps its own app; some sync services and archives don't.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        // Long text sizes itself to one line by default, which made this page ask for so
        // much width that the split view hid the sidebar. Give the page a sensible ideal width.
        .frame(minWidth: 360, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dropDestination(for: URL.self) { urls, _ in
            handleDrop(urls)
            return !urls.isEmpty
        } isTargeted: { dropTargeted.value = $0 }
        .navigationTitle("Files")
        .sheet(item: $settingFiles.value) { selection in
            SetAppSheet(selection: selection) { action in
                settingFiles.value = nil
                switch action {
                case .cancel:
                    break
                case .set(let appInfo):
                    Task { await files.setApp(appInfo, forFiles: selection.files) }
                case .reset:
                    Task { await files.resetToDefault(selection.files) }
                }
            }
            .environmentObject(state)
        }
    }

    private func handleDrop(_ urls: [URL]) {
        accept(urls.filter(\.isFileURL))
    }

    /// Opens the sheet for ordinary files, and explains anything that was left out.
    private func accept(_ items: [URL]) {
        let usable = items.filter { FileInspector.unsupportedReason($0) == nil }
        let skipped = items.count - usable.count
        if skipped > 0 {
            let folders = items.filter { FileInspector.unsupportedReason($0) == "it's a folder" }.count
            let alert = NSAlert()
            alert.messageText = usable.isEmpty ? "Drop files, not folders or links"
                                               : "\(skipped) item\(skipped == 1 ? " was" : "s were") left out"
            alert.informativeText = folders == skipped
                ? "RePhaze sets apps for individual files. Open the folder in Finder, select the files you want, and drop them here."
                : "RePhaze sets apps for individual files only. Folders, symbolic links and Finder aliases are left out, because changing a link or alias would change the file it points to. Drop the original file instead."
            alert.runModal()
        }
        if !usable.isEmpty {
            settingFiles.value = FileSelection(files: usable)
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false   // an alias stays an alias, so it's refused rather than followed
        panel.prompt = "Choose"
        panel.message = "Choose the files to set to a specific app"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        accept(panel.urls)
    }
}

struct FileSelection: Identifiable {
    let id = UUID()
    let files: [URL]
}

/// Where to drop files. Clicking it opens a file picker instead.
struct DropZone: View {
    let targeted: Bool
    let onChoose: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 34))
                .foregroundStyle(targeted ? Brand.signal : Color.secondary)
            Text("Drop files here")
                .font(.title3.weight(.medium))
            Text("See what each file opens with, then choose an app for them or reset them to their default app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button("Choose Files\u{2026}", action: onChoose)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(targeted ? Brand.signal : Color.secondary.opacity(0.4),
                              style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [6, 4]))
        )
    }
}

/// What the dropped files open with now, and what to do with them.
struct SetAppSheet: View {
    enum Action {
        case cancel
        case set(AppInfo)
        case reset
    }

    @EnvironmentObject var state: AppState
    let selection: FileSelection
    let onDone: (Action) -> Void
    @StateObject var chosen = LocalState<AppInfo?>(nil)
    @StateObject var statuses = LocalState<[FileStatus]>([])

    /// Checking every file is quick, but cap it for very large drops.
    private static let inspectLimit = 500

    private var candidates: [AppInfo] {
        let urls = selection.files.prefix(50).flatMap { NSWorkspace.shared.urlsForApplications(toOpen: $0) }
        return AppInfo.unique(urls.compactMap { state.info(for: $0) })
            .filter { !state.isHidden($0) }
    }

    private var withOwnApp: Int { statuses.value.filter(\.hasOwnApp).count }

    var body: some View {
        let count = selection.files.count
        VStack(alignment: .leading, spacing: 14) {
            Text("\(count) File\(count == 1 ? "" : "s")").font(.headline)
            Text("Changes here apply only to these files, not to their file type.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(statuses.value.prefix(6))) { status in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: status.url.path))
                            .resizable()
                            .frame(width: 18, height: 18)
                        Text(FileInspector.displayName(status.url))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(describe(status))
                            .font(.caption)
                            .foregroundStyle(status.hasOwnApp ? Color.orange : Color.secondary)
                    }
                }
                if count > 6 {
                    Text("and \(count - 6) more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            AppChooser(chosen: $chosen.value, suggested: candidates)

            HStack {
                Button("Reset to Default App") { onDone(.reset) }
                    .help(withOwnApp > 0
                          ? "Make these files open with their file type's default app again"
                          : "These files already follow their type's default; resetting does no harm")
                Spacer()
                Button("Cancel") { onDone(.cancel) }
                Button("Set App") {
                    if let app = chosen.value { onDone(.set(app)) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.value == nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            guard statuses.value.isEmpty else { return }
            statuses.value = selection.files.prefix(Self.inspectLimit).map { FileInspector.status(of: $0) }
        }
    }

    private func describe(_ status: FileStatus) -> String {
        let app = status.fileApp?.name ?? "no app"
        guard status.hasOwnApp else { return "Opens with \(app) (its default)" }
        return "Own app: \(app) · default: \(status.typeDefault?.name ?? "none")"
    }
}

/// A menu of apps with their icons: apps that can open these files first, then every
/// installed app, then "Choose…".
struct AppChooser: View {
    @EnvironmentObject var state: AppState
    /// A plain Binding (not @Binding): property-wrapper macros need the full Xcode app.
    let chosen: Binding<AppInfo?>
    let suggested: [AppInfo]

    var body: some View {
        HStack {
            Text("Open with")
            Menu {
                if !suggested.isEmpty {
                    Section("Apps That Can Open These") {
                        ForEach(suggested) { item($0) }
                    }
                }
                if !state.visibleApps.isEmpty {
                    Menu("All Applications") {
                        ForEach(state.visibleApps) { item($0) }
                    }
                }
                Divider()
                Button("Choose Another Application\u{2026}") { chooseApp() }
            } label: {
                if let app = chosen.wrappedValue {
                    Label {
                        Text(app.name)
                    } icon: {
                        Image(nsImage: IconCache.icon(for: app.url))
                    }
                } else {
                    Text("Choose an app")
                }
            }
            .frame(width: 260)
        }
    }

    @MainActor private func item(_ app: AppInfo) -> some View {
        Button {
            chosen.wrappedValue = app
        } label: {
            Label {
                Text(app.name)
            } icon: {
                Image(nsImage: IconCache.icon(for: app.url))
            }
        }
    }

    @MainActor private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This App"
        if panel.runModal() == .OK, let url = panel.url, let app = AppInfo(url: url), confirmUnusualApp(app) {
            chosen.wrappedValue = app
        }
    }
}
