import SwiftUI

struct ProfilesView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var profiles: ProfileStore
    @StateObject private var showSave = LocalState(false)
    @StateObject private var applying = LocalState<Profile?>(nil)
    @StateObject private var deleting = LocalState<Profile?>(nil)

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("A profile is a saved set of default apps. Export it to set up another Mac the same way. Applying a profile shows the changes first, and macOS asks you to confirm each one. Profiles don't include Keep choices or RePhaze's settings.")
                    Text("To add a profile, set your file types the way you want them, then choose Save Current Profile. Repeat to save more, for example one for work and one for personal use.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            if let undo = profiles.undoSnapshot {
                Section {
                    HStack {
                        Image(systemName: "arrow.uturn.backward")
                        Text("Applied \u{201C}\(undo.profileName)\u{201D} \(undo.date.formatted(.relative(presentation: .named))).")
                        Spacer()
                        Button("Undo") { Task { await profiles.undoLastApply() } }
                            .disabled(state.isBatchRunning)
                    }
                }
            }

            Section("Saved profiles") {
                if profiles.profiles.isEmpty {
                    Text("No profiles yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(profiles.profiles) { profile in
                        HStack(spacing: 10) {
                            Image(systemName: "person.crop.rectangle.stack")
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name).fontWeight(.medium)
                                Text(summary(profile))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Apply\u{2026}") { applying.value = profile }
                                .disabled(state.isBatchRunning)
                            Button("Export\u{2026}") { profiles.export(profile) }
                            Button {
                                deleting.value = profile
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Delete profile")
                        }
                        .padding(.vertical, 3)
                    }
                }
                Button {
                    showSave.value = true
                } label: {
                    Label("Save Current Profile", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                }
            }
        }
        .navigationTitle("Profiles")
        .toolbar {
            ToolbarItemGroup {
                Button { showSave.value = true } label: {
                    Label("Save Current Profile", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                }
                Button { profiles.importProfile() } label: {
                    Label("Import Profile\u{2026}", systemImage: "square.and.arrow.down")
                        .labelStyle(.titleAndIcon)
                }
            }
        }
        .sheet(isPresented: $showSave.value) {
            SaveProfileSheet { name in
                if let name { profiles.saveCurrent(named: name) }
                showSave.value = false
            }
        }
        .sheet(item: $applying.value) { profile in
            ApplyProfileSheet(profile: profile, rows: profiles.preview(profile)) { rows in
                applying.value = nil
                if let rows {
                    Task { await profiles.apply(profile, rows: rows) }
                }
            }
        }
        .confirmationDialog("Delete this profile?",
                            isPresented: Binding(get: { deleting.value != nil }, set: { if !$0 { deleting.value = nil } })) {
            Button("Delete", role: .destructive) {
                if let profile = deleting.value { profiles.delete(profile) }
                deleting.value = nil
            }
        } message: {
            Text("This removes the saved profile. Your current default apps don't change.")
        }
    }

    private func summary(_ profile: Profile) -> String {
        "\(profile.defaults.count) types · saved \(profile.created.formatted(date: .abbreviated, time: .omitted))"
    }
}

struct SaveProfileSheet: View {
    let onDone: (String?) -> Void
    @StateObject var name = LocalState("")

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Current Profile").font(.headline)
            Text("Saves which app opens each file type and link type right now.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Profile name, for example Work", text: $name.value)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { onDone(nil) }
                Button("Save") { onDone(name.value) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

struct ApplyProfileSheet: View {
    let profile: Profile
    let rows: [ProfileStore.PreviewRow]
    /// rows nil = cancelled. The rows passed back are the ticked changes plus any
    /// whose app isn't installed (so the log can say they were skipped).
    let onDone: ([ProfileStore.PreviewRow]?) -> Void
    @StateObject var selected = LocalState<Set<String>>([])
    @StateObject var didLoad = LocalState(false)

    private var changing: [ProfileStore.PreviewRow] { rows.filter(\.changes) }
    private var chosen: [ProfileStore.PreviewRow] {
        changing.filter { $0.isMissing || selected.value.contains($0.id) }
    }
    private var chosenChanges: Int { changing.filter { selected.value.contains($0.id) }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apply \u{201C}\(profile.name)\u{201D}").font(.headline)
            if changing.isEmpty {
                Text("Every file type already matches this profile.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Tick the changes to make. macOS will ask you to confirm each one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if changing.contains(where: \.needsReview) {
                    Text("Rows marked in orange use an app from outside your Applications folders, one that hasn't been opened yet, or one that doesn't list that file type. They start unticked: tick them if that's the app you want.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                List(changing) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Toggle(isOn: Binding(
                                get: { selected.value.contains(row.id) },
                                set: { on in
                                    if on { selected.value.insert(row.id) } else { selected.value.remove(row.id) }
                                }
                            )) {
                                Text(row.spec.label).font(.body.monospaced())
                            }
                            .disabled(row.isMissing)
                            Spacer()
                            Text(row.current?.name ?? "No app").foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            if let target = row.targetApp {
                                Image(nsImage: IconCache.icon(for: target.url))
                                Text(target.name)
                                    .fontWeight(.medium)
                                    .help("\(target.bundleID)\n\(AppInfo.displayPath(target.url))")
                            } else {
                                Text(row.targetName).fontWeight(.medium)
                                Text("Not installed")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        notes(for: row)
                    }
                }
                .frame(minHeight: 240)
            }
            if rows.contains(where: \.isMissing) {
                Text("Apps that aren't installed are skipped. Install them and apply the profile again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(chosenChanges == 0 ? "Close" : "Cancel") { onDone(nil) }
                if chosenChanges > 0 {
                    Button("Apply \(chosenChanges) Change\(chosenChanges == 1 ? "" : "s")") {
                        onDone(chosen)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 600)
        .onAppear {
            guard !didLoad.value else { return }
            didLoad.value = true
            selected.value = Set(changing.filter { !$0.isMissing && !$0.needsReview }.map(\.id))
        }
    }

    /// Small notes under a row: where an unusual copy lives, how many copies there are,
    /// and the name the file uses when it differs from the app's real name.
    @ViewBuilder private func notes(for row: ProfileStore.PreviewRow) -> some View {
        if let target = row.targetApp {
            VStack(alignment: .trailing, spacing: 1) {
                if row.unopened {
                    Label("Downloaded but not opened yet, so macOS hasn't checked it", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if row.unlisted {
                    Label("\(target.name) doesn't list \(row.spec.description), so these files may not open in it", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if row.unusualLocation {
                    Label("From \(target.location.title): \(AppInfo.displayPath(target.url))", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if row.copies > 1 {
                    Text("\(row.copies) copies on this Mac; using the one in \(target.location.title)")
                        .foregroundStyle(.secondary)
                }
                if row.nameDiffers {
                    Text("Called \u{201C}\(ProfileStore.cleanName(row.listedName))\u{201D} in the profile \u{00B7} \(target.bundleID)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
