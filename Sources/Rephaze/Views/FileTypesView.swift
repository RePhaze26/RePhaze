import SwiftUI
import UniformTypeIdentifiers

struct FileTypesView: View {
    @EnvironmentObject var state: AppState
    @AppStorage(Prefs.autoRestore) private var autoRestore = false
    @StateObject private var expanded = LocalState<Set<String>>([])
    @StateObject private var addingType = LocalState(false)

    var body: some View {
        VStack(spacing: 0) {
            if state.keptCount > 0 && !autoRestore {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text("Kept types are watched, but automatic restore is off, so RePhaze won't switch them back.")
                        .font(.callout)
                    Spacer()
                    Button("Turn On Automatic Restore") { autoRestore = true }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.quaternary.opacity(0.5))
                Divider()
            }
            List {
                Section {
                    ForEach(state.categories) { category in
                        DisclosureGroup(isExpanded: isExpanded(category.id)) {
                            ForEach(category.specs) { spec in
                                HandlerRow(title: spec.label, subtitle: spec.description, symbol: nil,
                                           specs: [spec], suggestedIDs: category.suggested)
                            }
                        } label: {
                            HandlerRow(title: category.name,
                                       subtitle: category.specs.map(\.label).joined(separator: "  "),
                                       symbol: category.symbol,
                                       specs: category.specs,
                                       suggestedIDs: category.suggested,
                                       isCategory: true,
                                       onRemove: removeAction(for: category))
                        }
                    }
                } header: {
                    Text("Choose the app that opens each kind of file. macOS asks you to confirm each change. Keep a row and RePhaze will offer to switch it back if another app changes it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                        .padding(.bottom, 4)
                } footer: {
                    Text("Missing a file type? Choose Add File Type\u{2026} to watch any extension, for example .log or .ipynb.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("File Types")
        .sheet(isPresented: $addingType.value) {
            AddFileTypeSheet { addingType.value = false }
                .environmentObject(state)
        }
        .toolbar {
            ToolbarItemGroup {
                Button { addingType.value = true } label: {
                    Label("Add File Type\u{2026}", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                }
                .help("Watch and set the default app for an extension that isn't on the list")
                Button { state.checkNow() } label: {
                    Label("Check Now", systemImage: "arrow.clockwise")
                        .labelStyle(.titleAndIcon)
                }
                .help("Re-read the current default apps")
                if state.allKept {
                    Button { state.allowAll() } label: {
                        Label("Allow All Changes", systemImage: "arrow.uturn.backward.circle.fill")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Every type is kept. Click to stop keeping them all, so other apps' changes are logged but not restored.")
                } else {
                    Button { state.keepAll() } label: {
                        Label("Keep All", systemImage: "arrow.uturn.backward.circle")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.bordered)
                    .help("Keep every file type with its current app")
                }
            }
        }
    }

    /// Custom types get a remove button; built-in groups don't.
    private func removeAction(for category: FileCategory) -> (() -> Void)? {
        guard CustomFileType.isCustom(category) else { return nil }
        return { confirmRemove(category) }
    }

    private func confirmRemove(_ category: FileCategory) {
        let alert = NSAlert()
        alert.messageText = "Remove \u{201C}\(category.name)\u{201D} from File Types?"
        alert.informativeText = "RePhaze stops watching \(category.specs.map(\.label).joined(separator: ", ")). Which app opens these files doesn't change."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { state.removeCustomType(categoryID: category.id) }
    }

    private func isExpanded(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expanded.value.contains(id) },
            set: { if $0 { expanded.value.insert(id) } else { expanded.value.remove(id) } }
        )
    }
}

struct HandlerRow: View {
    @EnvironmentObject var state: AppState
    let title: String
    let subtitle: String
    let symbol: String?
    let specs: [FileTypeSpec]
    let suggestedIDs: [String]
    var isCategory = false
    /// Set for custom file types, which can be removed.
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(isCategory ? Font.headline : Font.body.monospaced())
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let warning = mismatchWarning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            AppPickerMenu(specs: specs, suggestedIDs: suggestedIDs)
                .frame(width: 240)
            KeepButton(specs: specs)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "minus.circle")
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                }
                .buttonStyle(.borderless)
                .help("Remove this file type from RePhaze")
            }
        }
        .padding(.vertical, 7)
    }

    /// Types whose current app doesn't list them, e.g. WebM video set to QuickTime Player.
    private var mismatchWarning: String? {
        let mismatched = specs.filter { spec in
            guard let current = state.handlers[spec.target.key] else { return false }
            return state.support(current, for: spec) != .listed
        }
        guard !mismatched.isEmpty else { return nil }
        if specs.count == 1, let current = state.handlers[specs[0].target.key] {
            return "\(current.name) may not open this type"
        }
        return mismatched.count == 1
            ? "\(mismatched[0].label) uses an app that may not open it"
            : "\(mismatched.count) types use an app that may not open them"
    }
}

/// Add an extension (or several) that isn't on the File Types list.
struct AddFileTypeSheet: View {
    @EnvironmentObject var state: AppState
    let onDone: () -> Void
    @StateObject var extensionsText = LocalState("")
    @StateObject var name = LocalState("")

    private var extensions: [String] { ExtensionList.parse(extensionsText.value) }
    private var problems: [String] { state.customTypeProblems(extensions) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add File Type").font(.headline)
            Text("RePhaze will watch these files and let you choose the app that opens them, like any other file type.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Extensions, for example log or ipynb", text: $extensionsText.value)
                .textFieldStyle(.roundedBorder)
            TextField("Name (optional), for example Log files", text: $name.value)
                .textFieldStyle(.roundedBorder)

            if !extensions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(extensions, id: \.self) { ext in
                        ExtensionPreviewRow(ext: ext)
                    }
                }
            }
            ForEach(problems, id: \.self) { problem in
                Text(problem).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel", action: onDone)
                Button("Add") {
                    state.addCustomType(name: name.value, extensions: extensions)
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(extensions.isEmpty || !problems.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

/// What macOS knows about one extension: its description and how many apps can open it.
struct ExtensionPreviewRow: View {
    let ext: String

    var body: some View {
        let type = UTType(filenameExtension: ext)
        let apps = type.map { NSWorkspace.shared.urlsForApplications(toOpen: $0).count } ?? 0
        let unknown = type?.isDynamic ?? true
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(".\(ext)").font(.body.monospaced())
                Text(CustomFileType.describe(ext)).foregroundStyle(.secondary)
                Spacer()
                Text(apps == 0 ? "No apps" : "\(apps) app\(apps == 1 ? "" : "s") can open it")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if unknown || apps == 0 {
                Text("No app on this Mac says it opens .\(ext) files. You can still add it, but macOS may not accept a default until an app that opens it is installed.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct AppPickerMenu: View {
    @EnvironmentObject var state: AppState
    let specs: [FileTypeSpec]
    let suggestedIDs: [String]

    var body: some View {
        let current = state.currentApp(for: specs)
        let suggested = state.suggestedApps(suggestedIDs)
        let suggestedSet = Set(suggested.map(\.bundleID))
        let others = state.candidateApps(for: specs).filter { !suggestedSet.contains($0.bundleID) }

        Menu {
            if !suggested.isEmpty {
                Section("Suggested") {
                    ForEach(suggested) { item($0, current: current.app) }
                }
            }
            if !others.isEmpty {
                Section("Other Apps That Can Open This") {
                    ForEach(others) { item($0, current: current.app) }
                }
            }
            if !state.visibleApps.isEmpty {
                Menu("All Applications") {
                    ForEach(state.visibleApps) { item($0, current: current.app) }
                }
            }
            Divider()
            Button("Choose Another Application\u{2026}") { chooseOther() }
        } label: {
            if current.mixed {
                PickerPill(title: "Mixed", icon: nil)
            } else if let app = current.app {
                PickerPill(title: app.name, icon: IconCache.icon(for: app.url))
            } else {
                PickerPill(title: "No default app", icon: nil, dimmed: true)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(state.isBatchRunning)
        .help(current.mixed ? "These file types open with different apps. Pick one to apply it to all of them." : "Default app")
    }

    @MainActor private func item(_ app: AppInfo, current: AppInfo?) -> some View {
        Toggle(isOn: Binding(get: { current?.bundleID == app.bundleID }, set: { _ in select(app) })) {
            Label {
                Text(menuTitle(app, note: state.supportNote(app, for: specs)))
            } icon: {
                Image(nsImage: IconCache.icon(for: app.url))
            }
        }
    }

    @MainActor private func select(_ app: AppInfo) {
        Task { await state.setDefault(app, for: specs) }
    }

    @MainActor private func chooseOther() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Use This App"
        panel.message = "Choose the app to open \(specs.map(\.label).joined(separator: ", "))"
        // macOS may not know an app picked in Finder: it's registered only once the change
        // is confirmed (inside setDefault), not when it's picked.
        if panel.runModal() == .OK, let url = panel.url, let app = AppInfo(url: url), confirmUnusualApp(app) {
            Task { await state.setDefault(app, for: specs, registerFirst: true) }
        }
    }
}

/// The same picker as `AppPickerMenu`, but it only selects: nothing changes until the caller acts.
struct AppSelectionMenu: View {
    @EnvironmentObject var state: AppState
    let specs: [FileTypeSpec]
    let suggestedIDs: [String]
    /// A plain Binding (not @Binding): property-wrapper macros need the full Xcode app.
    let chosen: Binding<AppInfo?>

    var body: some View {
        let suggested = state.suggestedApps(suggestedIDs)
        let suggestedSet = Set(suggested.map(\.bundleID))
        let others = state.candidateApps(for: specs).filter { !suggestedSet.contains($0.bundleID) }

        Menu {
            if !suggested.isEmpty {
                Section("Suggested") {
                    ForEach(suggested) { item($0) }
                }
            }
            if !others.isEmpty {
                Section("Other Apps That Can Open This") {
                    ForEach(others) { item($0) }
                }
            }
            if !state.visibleApps.isEmpty {
                Menu("All Applications") {
                    ForEach(state.visibleApps) { item($0) }
                }
            }
            Divider()
            Button("Choose Another Application\u{2026}") { chooseOther() }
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

    @MainActor private func item(_ app: AppInfo) -> some View {
        Toggle(isOn: Binding(get: { chosen.wrappedValue?.bundleID == app.bundleID },
                             set: { _ in chosen.wrappedValue = app })) {
            Label {
                Text(menuTitle(app, note: state.supportNote(app, for: specs)))
            } icon: {
                Image(nsImage: IconCache.icon(for: app.url))
            }
        }
    }

    @MainActor private func chooseOther() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Use This App"
        // Only selects. The app is registered with macOS if and when the change is made.
        if panel.runModal() == .OK, let url = panel.url, let app = AppInfo(url: url), confirmUnusualApp(app) {
            chosen.wrappedValue = app
        }
    }
}

/// An app's name in a picker menu, with a short note when it doesn't list every type,
/// e.g. "QuickTime Player (may not open this type)" or "VLC (opens 5 of 6)".
func menuTitle(_ app: AppInfo, note: String?) -> String {
    guard let note else { return app.name }
    return "\(app.name) (\(note))"
}

/// The label of the app dropdown: a soft rounded box with the app's icon, its name and a chevron.
struct PickerPill: View {
    let title: String
    let icon: NSImage?
    var dimmed = false

    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 18, height: 18)
            }
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(dimmed ? Color.secondary : Color.primary)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.10), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 7))
    }
}

/// Before using an app picked in Finder: a check that it's the app the user means when it was
/// never opened, or lives somewhere unusual. Returns true to go ahead.
@MainActor func confirmUnusualApp(_ app: AppInfo) -> Bool {
    let unopened = app.isUnopenedDownload
    let unusual = !app.location.isUsual
    guard unopened || unusual else { return true }
    let alert = NSAlert()
    alert.messageText = unopened ? "\u{201C}\(app.name)\u{201D} hasn't been opened yet" : "\u{201C}\(app.name)\u{201D} isn't in your Applications folder"
    var info: [String] = []
    if unopened {
        info.append("It was downloaded and macOS hasn't checked it on first launch. Opening it once first lets macOS verify it.")
    }
    if unusual {
        info.append("It's in \(app.location.title): \(AppInfo.displayPath(app.url))")
    }
    info.append("Use it anyway?")
    alert.informativeText = info.joined(separator: "\n\n")
    alert.addButton(withTitle: "Use Anyway")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
}

struct KeepButton: View {
    @EnvironmentObject var state: AppState
    let specs: [FileTypeSpec]

    var body: some View {
        let keep = state.keepState(for: specs)
        let fill: Color = keep == .notKept ? Color.primary.opacity(0.06) : (keep == .all ? Brand.signal : Color.orange)
        Button {
            state.toggleKeep(for: specs)
        } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(keep == .notKept ? Color.secondary : Color.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(keep == .notKept ? 0.10 : 0), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(helpText(keep))
        .accessibilityLabel(keep == .notKept ? "Keep" : "Stop keeping")
    }

    private func helpText(_ keep: AppState.KeepState) -> String {
        switch keep {
        case .all: return "Kept: if another app changes this, RePhaze switches it back (when automatic restore is on). Click to stop keeping."
        case .partial: return "Some of these types are kept. Click to keep all of them."
        case .notKept: return "Keep: if another app changes this, RePhaze switches it back (when automatic restore is on)."
        }
    }
}
