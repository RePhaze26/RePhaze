import SwiftUI
import UniformTypeIdentifiers

enum LogFilter: String, CaseIterable, Identifiable {
    case all = "All Changes"
    case inRephaze = "Changes Made in RePhaze"
    case outside = "Changes Made Outside RePhaze"

    var id: String { rawValue }

    func matches(_ kind: LogEntry.Kind) -> Bool {
        switch self {
        case .all: return true
        // Your changes, profiles, file changes, "Keep" choices, restores, and anything that failed.
        case .inRephaze: return kind.group == .yours || kind.group == .restores || kind.group == .errors
        case .outside: return kind.group == .others
        }
    }
}

struct ActivityLogView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var filter = LocalState(LogFilter.all)
    @StateObject private var search = LocalState("")
    @StateObject private var confirmClear = LocalState(false)
    @StateObject private var showExport = LocalState(false)

    private var entries: [LogEntry] {
        state.log.filter { entry in
            guard filter.value.matches(entry.kind) else { return false }
            guard !search.value.isEmpty else { return true }
            return [entry.title, entry.detail ?? "", entry.types.joined(separator: " ")]
                .contains { $0.localizedCaseInsensitiveContains(search.value) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $filter.value) {
                    ForEach(LogFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .fixedSize()
                Spacer()
                Text("\(entries.count) entr\(entries.count == 1 ? "y" : "ies")")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            logList
        }
        .navigationTitle("Activity")
        .searchable(text: $search.value, prompt: "Search apps or file types")
        .toolbar {
            ToolbarItemGroup {
                Button { showExport.value = true } label: {
                    Label("Export\u{2026}", systemImage: "square.and.arrow.up")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(state.log.isEmpty)
                .help("Save the log as a CSV file")
                Button { confirmClear.value = true } label: {
                    Label("Clear Log", systemImage: "trash")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(state.log.isEmpty)
            }
        }
        .sheet(isPresented: $showExport.value) {
            ExportLogSheet(entries: state.log) { showExport.value = false }
        }
        .confirmationDialog("Clear the activity log?", isPresented: $confirmClear.value) {
            Button("Clear Log", role: .destructive) { state.clearLog() }
        }
        .onAppear { state.markLogRead() }
    }

    @ViewBuilder private var logList: some View {
        Group {
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 36))
                        .foregroundStyle(.tertiary)
                    Text(state.log.isEmpty ? "No activity yet" : "Nothing matches")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(entries) { LogRow(entry: $0) }
            }
        }
    }
}

struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.kind.symbol)
                .foregroundStyle(entry.kind.tint)
                .frame(width: 20)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).fontWeight(.medium)
                if let source = entry.kind.sourceLabel {
                    Text(source)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(entry.kind.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(entry.kind.tint.opacity(0.12), in: Capsule())
                }
                if let detail = entry.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Text(entry.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .textSelection(.enabled)
    }
}

struct ExportLogSheet: View {
    let entries: [LogEntry]
    let onClose: () -> Void
    @StateObject var everything = LocalState(true)
    @StateObject var from = LocalState(Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date())
    @StateObject var to = LocalState(Date())

    private var selected: [LogEntry] {
        guard !everything.value else { return entries }
        let start = Calendar.current.startOfDay(for: from.value)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: to.value)) ?? to.value
        return entries.filter { $0.date >= start && $0.date < end }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export Activity Log").font(.headline)
            Picker("Entries", selection: $everything.value) {
                Text("All entries").tag(true)
                Text("A date range").tag(false)
            }
            .pickerStyle(.radioGroup)
            if !everything.value {
                DatePicker("From", selection: $from.value, displayedComponents: .date)
                DatePicker("To", selection: $to.value, displayedComponents: .date)
            }
            Text("\(selected.count) entr\(selected.count == 1 ? "y" : "ies") will be saved as a CSV file.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", action: onClose)
                Button("Export\u{2026}") { export() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "RePhaze Activity \(Date().formatted(.iso8601.year().month().day())).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try LogExport.csv(selected).write(to: url, atomically: true, encoding: .utf8)
            onClose()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't export the log"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

extension LogEntry.Kind {
    var symbol: String {
        switch self {
        case .baseline: return "eye"
        case .userChange: return "person.crop.circle"
        case .declined: return "hand.thumbsdown"
        case .profile: return "person.crop.rectangle.stack"
        case .files: return "folder"
        case .externalChange: return "exclamationmark.triangle.fill"
        case .reverted: return "arrow.uturn.backward.circle.fill"
        case .revertStopped: return "hand.raised.fill"
        case .error: return "xmark.octagon.fill"
        case .scan: return "magnifyingglass"
        }
    }

    var tint: Color {
        switch self {
        case .baseline, .scan, .declined: return .secondary
        case .userChange, .profile, .files: return .blue
        case .externalChange: return .orange
        case .reverted: return .green
        case .revertStopped, .error: return .red
        }
    }
}
