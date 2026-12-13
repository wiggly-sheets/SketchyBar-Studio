import SwiftUI

struct SidebarView: View {
    @ObservedObject var store: SketchyBarStore
    @SceneStorage("sidebar.expanded.groups") private var expandedGroupStorage = ""
    @State private var expandedGroups: Set<String> = Set(SidebarCategory.defaultExpandedIDs)
    /// The grouped files. They are rebuilt only when the files, the search
    /// text or the filters change, not on every body pass.
    @State private var groups: [SidebarFileGroup] = []
    /// The file the clone sheet copies.
    @State private var cloneFile: ConfigFile?

    static let missingFilesGroupID = "group.missing-files"

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $store.selectedFileID) {
                if groups.isEmpty && store.missingFiles.isEmpty {
                    if !store.searchText.isEmpty {
                        ContentUnavailableView.search(text: store.searchText)
                    } else if store.showModifiedOnly {
                        ContentUnavailableView(
                            "No Changed Files",
                            systemImage: "line.3.horizontal.decrease.circle",
                            description: Text("No file has unsaved changes.")
                        )
                    }
                }
                ForEach(groups) { group in
                    SidebarGroupSection(
                        group: group,
                        store: store,
                        expansionBinding: expansionBinding,
                        erroredFileIDs: erroredFileIDs,
                        onClone: { cloneFile = $0 }
                    )
                }

                if !store.missingFiles.isEmpty {
                    MissingFilesSection(store: store, expansionBinding: expansionBinding)
                }
            }
            .listStyle(.sidebar)

            profilePanel
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.showsAddItemWizard = true
                } label: {
                    Label("Add Item", systemImage: "plus")
                }
                .help("Create a new bar item")

                Button {
                    store.showModifiedOnly.toggle()
                } label: {
                    Label("Changed Only", systemImage: "line.3.horizontal.decrease.circle")
                        .labelStyle(.iconOnly)
                }
                .foregroundStyle(store.showModifiedOnly ? store.appTheme.accent : .primary)
                .help(store.showModifiedOnly ? "Changed Only is on. Show all files" : "Show only changed files")
                .accessibilityLabel(store.showModifiedOnly ? "Changed Only, on" : "Changed Only, off")

                Button {
                    store.showsStore.toggle()
                } label: {
                    Label(
                        store.showsStore ? "Close Store" : "Store",
                        systemImage: store.showsStore ? "xmark.circle" : "shippingbox"
                    )
                    .labelStyle(.iconOnly)
                }
                .help(store.showsStore ? "Close the store (⇧⌘O)" : "Open the store (⇧⌘O)")
            }
        }
        .sheet(item: $cloneFile) { file in
            CloneItemView(store: store, file: file)
        }
        .onAppear {
            rebuildGroups()
            if !expandedGroupStorage.isEmpty {
                expandedGroups = Set(expandedGroupStorage.split(separator: "|").map(String.init))
            }
        }
        .onChange(of: store.files) { _, _ in rebuildGroups() }
        .onChange(of: store.searchText) { _, _ in rebuildGroups() }
        .onChange(of: store.showModifiedOnly) { _, _ in rebuildGroups() }
        .onChange(of: store.sourceDraftRevision) { _, _ in rebuildGroups() }
        .onChange(of: store.stagedChangedFileIDs) { _, _ in rebuildGroups() }
        .onChange(of: store.stagedOrderRevision) { _, _ in rebuildGroups() }
        .onChange(of: expandedGroups) { _, newValue in
            expandedGroupStorage = newValue.sorted().joined(separator: "|")
        }
    }

    @ViewBuilder
    private var profilePanel: some View {
        if #available(macOS 26.0, *) {
            ProfilePanel(store: store)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .liquidGlassSurface(
                    cornerRadius: 14,
                    tint: store.appTheme.accent.opacity(0.08),
                    interactive: true
                )
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 8)
        } else {
            ProfilePanel(store: store)
                .padding()
        }
    }

    private func rebuildGroups() {
        let filtered = store.files.filter { file in
            file.matchesSearch(store.searchText) &&
                (!store.showModifiedOnly || store.hasUnsavedChanges(fileID: file.id))
        }
        groups = SidebarGrouper.group(files: filtered, ranks: store.loaderRanks())
    }

    private var erroredFileIDs: Set<ConfigFile.ID> {
        Set(store.files.filter { store.loadError(for: $0) != nil }.map(\.id))
    }

    private func expansionBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { expandedGroups.contains(id) },
            set: { isExpanded in
                if isExpanded {
                    expandedGroups.insert(id)
                } else {
                    expandedGroups.remove(id)
                }
            }
        )
    }
}

private struct SidebarGroupSection: View {
    let group: SidebarFileGroup
    @ObservedObject var store: SketchyBarStore
    let expansionBinding: (String) -> Binding<Bool>
    let erroredFileIDs: Set<ConfigFile.ID>
    let onClone: (ConfigFile) -> Void

    var body: some View {
        DisclosureGroup(
            isExpanded: expansionBinding(group.id),
            content: {
                ForEach(group.files) { file in
                    ConfigFileRow(
                        file: file,
                        unsavedChangeCount: store.unsavedChangeCount(fileID: file.id),
                        isErrored: erroredFileIDs.contains(file.id),
                        stagedPosition: store.stagedPosition(for: file),
                        onMoveUp: { store.moveItem(fileID: file.id, direction: .up) },
                        onMoveDown: { store.moveItem(fileID: file.id, direction: .down) },
                        onActiveChange: { store.setActive($0, fileID: file.id) },
                        onDropFileID: { droppedID in store.moveItem(fileID: droppedID, before: file.id) },
                        onClone: { onClone(file) }
                    )
                    .tag(file.id)
                }

                ForEach(group.folders) { folder in
                    SidebarFolderNodeView(
                        folder: folder,
                        store: store,
                        expansionBinding: expansionBinding,
                        erroredFileIDs: erroredFileIDs,
                        onClone: onClone
                    )
                }
            },
            label: {
                Label(group.title, systemImage: group.systemImage)
            }
        )
    }
}

private struct MissingFilesSection: View {
    @ObservedObject var store: SketchyBarStore
    let expansionBinding: (String) -> Binding<Bool>

    var body: some View {
        DisclosureGroup(
            isExpanded: expansionBinding(SidebarView.missingFilesGroupID),
            content: {
                ForEach(store.missingFiles) { file in
                    MissingFileRow(
                        file: file,
                        unsavedChangeCount: store.unsavedChangeCount(fileID: file.id)
                    )
                    .tag(file.id)
                }
            },
            label: {
                Label("Missing Files", systemImage: "exclamationmark.triangle")
            }
        )
    }
}

private struct SidebarFolderNodeView: View {
    let folder: SidebarFolderNode
    @ObservedObject var store: SketchyBarStore
    let expansionBinding: (String) -> Binding<Bool>
    let erroredFileIDs: Set<ConfigFile.ID>
    let onClone: (ConfigFile) -> Void

    var body: some View {
        DisclosureGroup(
            isExpanded: expansionBinding(folder.id),
            content: {
                ForEach(folder.files) { file in
                    ConfigFileRow(
                        file: file,
                        unsavedChangeCount: store.unsavedChangeCount(fileID: file.id),
                        isErrored: erroredFileIDs.contains(file.id),
                        stagedPosition: store.stagedPosition(for: file),
                        onMoveUp: { store.moveItem(fileID: file.id, direction: .up) },
                        onMoveDown: { store.moveItem(fileID: file.id, direction: .down) },
                        onActiveChange: { store.setActive($0, fileID: file.id) },
                        onDropFileID: { droppedID in store.moveItem(fileID: droppedID, before: file.id) },
                        onClone: { onClone(file) }
                    )
                    .tag(file.id)
                }

                ForEach(folder.folders) { child in
                    SidebarFolderNodeView(
                        folder: child,
                        store: store,
                        expansionBinding: expansionBinding,
                        erroredFileIDs: erroredFileIDs,
                        onClone: onClone
                    )
                }
            },
            label: {
                Label(folder.title, systemImage: "folder")
                    .foregroundStyle(.secondary)
            }
        )
    }
}

private struct MissingFileRow: View {
    let file: ConfigFile
    let unsavedChangeCount: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)
        }
    }

    private var detail: String {
        if unsavedChangeCount > 0 {
            return "\(unsavedChangeCount) unsaved \(unsavedChangeCount == 1 ? "change" : "changes") kept"
        }
        return "Missing from disk"
    }
}

private struct ConfigFileRow: View {
    let file: ConfigFile
    let unsavedChangeCount: Int
    let isErrored: Bool
    let stagedPosition: Int?
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onActiveChange: (Bool) -> Void
    let onDropFileID: (ConfigFile.ID) -> Bool
    let onClone: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "curlybraces")
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.sidebarTitle)
                    .lineLimit(1)
                    .foregroundStyle(file.isActive ? .primary : .secondary)
                Text(rowDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if isErrored {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .help("This file could not be read")
                    .accessibilityLabel("This file could not be read")
            }

            if let stagedPosition {
                Text("\(stagedPosition)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color.orange))
                    .help("Staged loader position \(stagedPosition). Save to write it to the entrypoint.")
                    .accessibilityLabel("Staged loader position \(stagedPosition), not saved yet")
            }

            if file.activationReference != nil {
                Button { onMoveUp() } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.plain)
                    .help("Move earlier in loader")
                    .accessibilityLabel("Move \(file.sidebarTitle) earlier in loader")
                Button { onMoveDown() } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.plain)
                    .help("Move later in loader")
                    .accessibilityLabel("Move \(file.sidebarTitle) later in loader")
            }

            Toggle(
                "Active",
                isOn: Binding(
                    get: { file.isActive },
                    set: onActiveChange
                )
            )
            .labelsHidden()
            .controlSize(.mini)
            .disabled(file.activationReference == nil)
            .help(file.activationReference == nil ? "No init/sketchybarrc reference found" : "Comment or uncomment reference in entrypoint")
            .accessibilityLabel("\(file.sidebarTitle) active")
        }
        .opacity(file.isActive ? 1 : 0.45)
        .draggable(file.id)
        .dropDestination(for: String.self) { droppedIDs, _ in
            guard let droppedID = droppedIDs.first else { return false }
            return onDropFileID(droppedID)
        }
        .contextMenu {
            Button("Clone Item…") { onClone() }
                .accessibilityLabel("Clone \(file.sidebarTitle)")
        }
    }

    private var rowDetail: String {
        if unsavedChangeCount > 0 {
            return "\(unsavedChangeCount) unsaved \(unsavedChangeCount == 1 ? "change" : "changes")"
        }
        return "\(file.editableCount) \(file.kind.rawValue) values"
    }
}

private struct ProfilePanel: View {
    @ObservedObject var store: SketchyBarStore
    @State private var restoreCandidate: ConfigProfile?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Profiles")
                .font(.headline)

            HStack {
                TextField("New profile", text: $store.profileName)
                Button {
                    store.saveProfile()
                } label: {
                    Image(systemName: "plus")
                }
                .help("Save current config as a profile")
                .accessibilityLabel("Save profile")
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(store.profiles) { profile in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .lineLimit(1)
                                Text(profile.createdAt, style: .date)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Button {
                                restoreCandidate = profile
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .help("Restore profile")
                            .accessibilityLabel("Restore profile \(profile.name)")
                        }
                    }
                }
            }
            .frame(maxHeight: 170)
        }
        .confirmationDialog(
            "Restore profile?",
            isPresented: Binding(
                get: { restoreCandidate != nil },
                set: { if !$0 { restoreCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore", role: .destructive) {
                if let restoreCandidate {
                    store.restore(profile: restoreCandidate)
                }
                restoreCandidate = nil
            }
            Button("Cancel", role: .cancel) {
                restoreCandidate = nil
            }
        } message: {
            Text("This replaces the selected config folder with the saved profile. A timestamped backup is kept next to the config folder.")
        }
    }
}
