import SwiftUI
import UniformTypeIdentifiers

/// One row in the Applications table. The sortable values are plain properties so
/// the table's column headers can sort by them.
struct AppRow: Identifiable {
    let app: AppInfo
    let defaults: Int
    /// Where the copy in use lives, or the most usual copy if none is in use.
    let location: AppLocation
    let copies: Int
    /// At least one copy lives outside the Applications folders and macOS.
    let hasUnusualCopy: Bool
    /// A type opens with a copy that lives outside the Applications folders and macOS.
    let unusualDefault: Bool
    var id: String { app.bundleID }
    var name: String { app.name }
}

enum AppFilter: String, CaseIterable, Identifiable {
    case supported, outside, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .supported: return "Supported Apps"
        case .outside: return "Outside Applications"
        case .all: return "All Apps"
        }
    }
}

struct InstalledAppsView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var search = LocalState("")
    @StateObject private var sortOrder = LocalState([KeyPathComparator(\AppRow.name)])
    @StateObject private var selection = LocalState<String?>(nil)
    @StateObject private var filter = LocalState(AppFilter.supported)

    /// Supported apps: ones that can open at least one type RePhaze manages, or are a
    /// default for one. Every supported app has checkboxes to use in its panel.
    /// Apps that only open their own file types (AirPort Utility, Wireless Diagnostics) are left out.
    private func isSupported(_ app: AppInfo, defaults: Int, candidates: Set<String>) -> Bool {
        !state.isHidden(app) && (defaults > 0 || candidates.contains(app.bundleID))
    }

    private func makeRow(_ app: AppInfo) -> AppRow {
        let copies = state.copies(of: app)
        let inUse = state.pathsInUse(of: app)
        let primary = copies.first { inUse.contains($0.url.path) } ?? copies.first ?? app
        return AppRow(
            app: app,
            defaults: state.defaultsCount(for: app),
            location: primary.location,
            copies: copies.count,
            hasUnusualCopy: copies.contains { !$0.location.isUsual },
            unusualDefault: copies.contains { inUse.contains($0.url.path) && !$0.location.isUsual }
        )
    }

    private var rows: [AppRow] {
        // Include hidden apps' abilities too (candidateApps filters them out for menus).
        let candidates = Set(state.candidates.values.flatMap { $0 }.map(\.bundleID))
        let known = state.knownApps
        let matching = search.value.isEmpty ? known : known.filter {
            $0.name.localizedCaseInsensitiveContains(search.value) || $0.bundleID.localizedCaseInsensitiveContains(search.value)
        }
        return matching
            .map(makeRow)
            .filter { row in
                switch filter.value {
                case .supported: return isSupported(row.app, defaults: row.defaults, candidates: candidates)
                case .outside: return row.hasUnusualCopy
                case .all: return true
                }
            }
            .sorted(using: sortOrder.value)
    }

    private var summary: String {
        guard let last = state.lastScan else { return "Not scanned yet" }
        let shown = rows.count
        let count: String
        switch filter.value {
        case .supported where search.value.isEmpty:
            count = "\(shown) of \(state.knownApps.count) apps supported"
        case .outside where search.value.isEmpty:
            count = "\(shown) app\(shown == 1 ? "" : "s") outside Applications"
        default:
            count = "\(shown) apps"
        }
        return "\(count) · last scanned \(last.formatted(.relative(presentation: .named)))"
    }

    private var selectedApp: AppInfo? {
        // Only show the panel for an app that's in the table as filtered now.
        guard let id = selection.value, rows.contains(where: { $0.id == id }) else { return nil }
        return state.knownApps.first { $0.bundleID == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $filter.value) {
                    ForEach(AppFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 400)
                .onChange(of: filter.value) { _ in selection.value = nil }
                Text(summary).foregroundStyle(.secondary)
                Spacer()
                if state.isScanning { ProgressView().controlSize(.small) }
                Button {
                    Task { await state.scanApplications() }
                } label: {
                    Label("Scan for Apps", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(state.isScanning)
            }
            .padding(12)
            if !state.unusualDefaults.isEmpty {
                unusualDefaultsBanner
            }
            Divider()
            HSplitView {
                Table(rows, selection: $selection.value, sortOrder: $sortOrder.value) {
                    TableColumn("Application", value: \.name) { row in
                        HStack(spacing: 8) {
                            Image(nsImage: IconCache.icon(for: row.app.url, size: 20))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(state.isHidden(row.app) ? "\(row.name) (hidden)" : row.name)
                                    .foregroundStyle(state.isHidden(row.app) ? .secondary : .primary)
                                Text(row.app.bundleID)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    TableColumn("Location", value: \.location) { row in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                if row.unusualDefault {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                        .help("A default app that lives outside your Applications folders")
                                }
                                Text(row.location.title)
                                    .foregroundStyle(row.location.isUsual ? .secondary : .primary)
                            }
                            if row.copies > 1 {
                                Text("\(row.copies) copies")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    .width(min: 110, ideal: 150)
                    TableColumn("Default for", value: \.defaults) { row in
                        Text(row.defaults == 0 ? "\u{2014}" : "\(row.defaults) type\(row.defaults == 1 ? "" : "s")")
                            .foregroundStyle(row.defaults == 0 ? .secondary : .primary)
                    }
                    .width(min: 80, ideal: 100)
                }
                .frame(minWidth: 480)

                Group {
                    if let app = selectedApp {
                        AppTypesPanel(app: app)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "sidebar.right")
                                .font(.system(size: 28))
                                .foregroundStyle(.tertiary)
                            Text("Select an app to see where it lives and the file types it can open.")
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(minWidth: 300, idealWidth: 340)
            }
        }
        .navigationTitle("Applications")
        .searchable(text: $search.value, prompt: "Search apps")
    }

    private var unusualDefaultsBanner: some View {
        let count = state.unusualDefaults.count
        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("\(count) file type\(count == 1 ? "" : "s") open\(count == 1 ? "s" : "") with an app that lives outside your Applications folders.")
                .font(.callout)
            Spacer()
            if filter.value != .outside {
                Button("Show") { filter.value = .outside }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
    }
}

/// The file types one app says it can open, with a checkbox where it's the default.
struct AppTypesPanel: View {
    @EnvironmentObject var state: AppState
    let app: AppInfo
    @StateObject var replacing = LocalState<ReplaceRequest?>(nil)

    struct TypeGroup: Identifiable {
        let category: FileCategory
        let specs: [FileTypeSpec]
        var id: String { category.id }
    }

    private var groups: [TypeGroup] {
        state.categories.compactMap { category in
            let specs = category.specs.filter { spec in
                let key = spec.target.key
                let canOpen = (state.candidates[key] ?? []).contains { $0.bundleID == app.bundleID }
                return canOpen || state.handlers[key]?.bundleID == app.bundleID
            }
            return specs.isEmpty ? nil : TypeGroup(category: category, specs: specs)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: IconCache.icon(for: app.url, size: 32))
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.headline)
                    Text(app.version.map { "Version \($0)" } ?? app.bundleID)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            HStack(spacing: 8) {
                if state.isHidden(app) {
                    Button("Show in RePhaze") { state.unhide(app) }
                } else {
                    Button("Hide from RePhaze") { state.hide(app) }
                        .help("Leave this app out of Supported Apps and every app menu in RePhaze. macOS isn't affected.")
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            locationsSection
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            Divider()
            if state.isHidden(app) {
                Text("\(app.name) is hidden from RePhaze. It isn't offered in app menus, and its file types aren't listed here.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                Spacer()
            } else if groups.isEmpty {
                Text(noTypesMessage)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                Spacer()
            } else {
                List {
                    Text("Ticked types open with \(app.name). Tick a type to make \(app.name) its default; untick one to choose another app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(groups) { group in
                        Section(group.category.name) {
                            ForEach(group.specs) { spec in
                                typeRow(spec)
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $replacing.value) { request in
            ReplaceAppSheet(request: request) { replacing.value = nil }
                .environmentObject(state)
        }
    }

    private var noTypesMessage: String {
        if app.bundleID == Bundle.main.bundleIdentifier {
            return "RePhaze reads profiles saved as .json through its own Import button, but it isn't an app for opening .json files, so it can't be the default for any file type."
        }
        return "\(app.name) doesn't tell macOS it can open any of the file types on the File Types screen, so it can't be set as their default."
    }

    /// Every copy of the app on this Mac and where it lives.
    @MainActor private var locationsSection: some View {
        let copies = state.copies(of: app)
        let anyUnusual = copies.contains { !$0.location.isUsual }
        let inUse = state.pathsInUse(of: app)
        let strayInUse = copies.count > 1 && copies.contains { inUse.contains($0.url.path) && !$0.location.isUsual }
        return VStack(alignment: .leading, spacing: 6) {
            Text(copies.count == 1 ? "Location" : "\(copies.count) copies on this Mac")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(copies, id: \.url) { copy in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: copy.location.isUsual ? "folder" : "exclamationmark.triangle.fill")
                        .foregroundStyle(copy.location.isUsual ? Color.secondary : Color.orange)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(locationText(copy))
                        Text(AppInfo.displayPath(copy.url))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(AppInfo.displayPath(copy.url))
                    }
                    Spacer(minLength: 4)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([copy.url])
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
                }
            }
            if strayInUse {
                Text("macOS is opening files with a copy outside your Applications folders. macOS chooses between copies of the same app itself, so RePhaze can't switch it back: to use the copy in Applications, move the other copy to the Trash.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if anyUnusual {
                Text("macOS can use apps outside your Applications folders as defaults too. If you don't recognize one, check it in Finder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func locationText(_ copy: AppInfo) -> String {
        if copy.location == .insideApp, let outer = copy.containingAppName { return "Inside \(outer)" }
        return copy.location.title
    }

    @MainActor private func typeRow(_ spec: FileTypeSpec) -> some View {
        let key = spec.target.key
        let isDefault = state.handlers[key]?.bundleID == app.bundleID
        let currentName = state.handlers[key]?.name ?? "no app"
        return Toggle(isOn: Binding(
            get: { isDefault },
            set: { on in
                if on {
                    Task { await state.setDefault(app, for: [spec]) }
                } else {
                    // macOS needs an app for every type, so ask which one takes over.
                    replacing.value = ReplaceRequest(spec: spec, current: app)
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 1) {
                Text(spec.label).font(.body.monospaced())
                Text(isDefault ? spec.description : "\(spec.description) · now opens with \(currentName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                let support = state.support(app, for: spec)
                if support != .listed {
                    Text(support == .general
                         ? "\(app.name) only says it opens this kind of file in general, so it may not open this format"
                         : "\(app.name) doesn't list this type, so these files may not open in it")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(state.isBatchRunning)
    }
}

struct ReplaceRequest: Identifiable {
    let id = UUID()
    let spec: FileTypeSpec
    let current: AppInfo
}

/// Shown when a type is unticked: which app should open it instead?
/// Every app is a valid choice; the current one is pre-selected and keeps things as they are.
struct ReplaceAppSheet: View {
    @EnvironmentObject var state: AppState
    let request: ReplaceRequest
    let onClose: () -> Void
    @StateObject var chosen = LocalState<AppInfo?>(nil)
    @StateObject var didLoad = LocalState(false)

    private var suggestedIDs: [String] {
        state.categories.first { $0.specs.contains(request.spec) }?.suggested ?? []
    }

    private var keepsCurrent: Bool { chosen.value?.bundleID == request.current.bundleID }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Which app should open \(request.spec.label)?").font(.headline)
            Text("macOS needs an app for every file type. Choose the app to take over from \(request.current.name), or keep \(request.current.name) to leave things as they are.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Open with")
                AppSelectionMenu(specs: [request.spec], suggestedIDs: suggestedIDs, chosen: $chosen.value)
            }
            HStack {
                Spacer()
                Button("Cancel", action: onClose)
                Button(keepsCurrent ? "Done" : "Change") { change() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.value == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            guard !didLoad.value else { return }
            didLoad.value = true
            chosen.value = request.current
        }
    }

    private func change() {
        let target = chosen.value
        let spec = request.spec
        let currentID = request.current.bundleID
        onClose()
        guard let target, target.bundleID != currentID else { return }
        // An app picked with "Choose Another Application…" may be new to macOS; it's registered
        // only once the change goes ahead.
        Task { await state.setDefault(target, for: [spec], registerFirst: true) }
    }
}
