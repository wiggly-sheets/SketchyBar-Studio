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
    /// The first visible file, persisted across relaunches so the list
    /// reopens where the user left it.
    @SceneStorage("sidebar.scrollFirstFileID") private var scrollFirstFileIDStorage = ""
    @State private var scrollPositionFileID: ConfigFile.ID?

    static let missingFilesGroupID = "group.missing-files"

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $store.selectedFileID) {
                if groups.isEmpty && store.missingFiles.isEmpty {
                    listEmptyState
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
            .scrollPosition(id: $scrollPositionFileID)
        }
        .navigationSplitViewColumnWidth(min: 260, ideal: 320, max: 420)
        .sheet(item: $cloneFile) { file in
            CloneItemView(store: store, file: file)
        }
        .onAppear {
            rebuildGroups()
            if expandedGroupStorage == "-" {
                // Lone "-" is the persisted empty set; "" means never saved.
                expandedGroups = []
            } else if !expandedGroupStorage.isEmpty {
                expandedGroups = Set(expandedGroupStorage.split(separator: "|").map(String.init))
            }
            if !scrollFirstFileIDStorage.isEmpty {
                scrollPositionFileID = scrollFirstFileIDStorage
            }
        }
        .onChange(of: scrollPositionFileID) { _, newValue in
            scrollFirstFileIDStorage = newValue ?? ""
        }
        .onChange(of: store.files) { _, _ in rebuildGroups() }
        .onChange(of: store.searchText) { _, _ in rebuildGroups() }
        .onChange(of: store.showModifiedOnly) { _, _ in rebuildGroups() }
        .onChange(of: store.sourceDraftRevision) { _, _ in rebuildGroups() }
        .onChange(of: store.stagedChangedFileIDs) { _, _ in rebuildGroups() }
        .onChange(of: store.stagedOrderRevision) { _, _ in rebuildGroups() }
        .onChange(of: expandedGroups) { _, newValue in
            expandedGroupStorage = newValue.isEmpty ? "-" : newValue.sorted().joined(separator: "|")
        }
    }

    @ViewBuilder
    private var listEmptyState: some View {
        if !store.searchText.isEmpty {
            ContentUnavailableView.search(text: store.searchText)
        } else if store.showModifiedOnly {
            ContentUnavailableView(
                "No Changed Files",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("No file has unsaved changes.")
            )
        } else {
            ContentUnavailableView {
                Label("No SketchyBar Config", systemImage: "folder")
            } description: {
                Text("Choose your SketchyBar config folder to get started.")
            } actions: {
                HStack {
                    Button {
                        store.showConfigDiscoveryPrompt()
                    } label: {
                        Label("Find Configs…", systemImage: "folder.badge.gearshape")
                    }
                    .help("Search the usual places for a SketchyBar config folder")

                    SettingsLink {
                        Label("Open Settings…", systemImage: "gearshape")
                    }
                }
            }
        }
    }

    private func rebuildGroups() {
        groups = SidebarGrouper.group(files: store.visibleFiles, ranks: store.loaderRanks())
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
    var depth: Int = 0

    var body: some View {
        if depth >= 2 {
            // Past two levels, render flat: nested disclosures bury files
            // and make deep folders hard to scan.
            rows
        } else {
            DisclosureGroup(
                isExpanded: expansionBinding(folder.id),
                content: { rows },
                label: {
                    Label(folder.title, systemImage: "folder")
                        .foregroundStyle(.secondary)
                }
            )
        }
    }

    @ViewBuilder
    private var rows: some View {
        if depth >= 2 {
            Label(folder.title, systemImage: "folder")
                .foregroundStyle(.secondary)
        }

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
                onClone: onClone,
                depth: depth + 1
            )
        }
    }
}

private struct MissingFileRow: View {
    let file: ConfigFile
    let unsavedChangeCount: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.errorRed)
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
                .foregroundStyle(file.isActive ? .secondary : .tertiary)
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
                    .foregroundStyle(Color.errorRed)
                    .help("This file could not be read")
                    .accessibilityLabel("This file could not be read")
            }

            if let stagedPosition {
                Text("\(stagedPosition)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.dynamicColor(light: "#ffffff", dark: "#000000"))
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color.warningOrange))
                    .help("Staged loader position \(stagedPosition). Save to write it to the entrypoint.")
                    .accessibilityLabel("Staged loader position \(stagedPosition), not saved yet")
            }

            if file.activationReference != nil {
                Button { onMoveUp() } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.plain)
                    .hitArea()
                    .help("Move earlier in loader")
                    .accessibilityLabel("Move \(file.sidebarTitle) earlier in loader")
                Button { onMoveDown() } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.plain)
                    .hitArea()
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
        .draggable(file.url)
        .dropDestination(for: URL.self) { droppedURLs, _ in
            guard let droppedURL = droppedURLs.first else { return false }
            return onDropFileID(droppedURL.path)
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
