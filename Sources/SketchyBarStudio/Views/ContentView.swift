import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: SketchyBarStore
    @ObservedObject var quickOpen: QuickOpenPresenter
    @SceneStorage("main.columnVisibility") private var columnVisibilityRaw = "all"
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(store: store)
        } detail: {
            if store.showsStore {
                StoreView(configRoot: store.configRoot, configID: store.selectedConfigProfileID)
                    .id(store.configRoot)
            } else {
                DetailView(store: store)
            }
        }
        .tint(store.appTheme.accent)
        .preferredColorScheme(store.appearanceMode.colorScheme)
        .searchable(text: $store.searchText, placement: .toolbar, prompt: "Search files and values")
        .navigationSubtitle(searchSubtitle)
        .inspector(isPresented: $store.simInspectorPresented) {
            inspectorPanel
        }
        .onChange(of: store.simSelectedAlias) { _, newValue in
            if newValue != nil { store.simInspectorPresented = true }
        }
        .onChange(of: store.detailPaneMode) { _, newValue in
            if newValue != .preview { store.simInspectorPresented = false }
        }
        .onChange(of: store.showsStore) { _, newValue in
            if newValue { store.simInspectorPresented = false }
        }
        .sheet(isPresented: $store.showsReachability) {
            ReachabilityView(rootURL: store.configRoot)
        }
        .sheet(isPresented: $store.showsDiagnostics) {
            DiagnosticsView(rootURL: store.configRoot, store: store)
        }
        .sheet(isPresented: $store.showsDuplicates) {
            DuplicatesView(rootURL: store.configRoot)
        }
        .sheet(isPresented: $store.showsAddItemWizard) {
            AddItemWizard(store: store)
        }
        .onChange(of: store.selectedFileID) { _, newValue in
            if newValue != nil { store.showsStore = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            store.focusRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSControl.textDidBeginEditingNotification)) { _ in
            store.focusRevision += 1
        }
        .onAppear {
            columnVisibility = columnVisibilityRaw == "detailOnly" ? .detailOnly : .all
        }
        .onChange(of: columnVisibility) { _, newValue in
            columnVisibilityRaw = newValue == .detailOnly ? "detailOnly" : "all"
        }
        .sheet(item: $store.cloneFile) {
            CloneItemView(store: store, file: $0)
        }
        .sheet(isPresented: $quickOpen.isPresented) {
            QuickOpenView(store: store)
        }
        .confirmationDialog(
            store.pendingLiveBarPush?.changesTheBar == true
                ? "Apply the bar settings to the live SketchyBar?"
                : "Push the previewed bar to the live SketchyBar?",
            isPresented: Binding(
                get: { store.pendingLiveBarPush != nil },
                set: { if !$0 { store.cancelLiveBarPush() } }
            ),
            titleVisibility: .visible
        ) {
            Button(store.pendingLiveBarPush?.changesTheBar == true
                   ? "Apply to Live Bar"
                   : "Push to Live Bar",
                   role: .destructive) {
                store.confirmLiveBarPush()
            }
            Button("Cancel", role: .cancel) {
                store.cancelLiveBarPush()
            }
        } message: {
            Text(store.pendingLiveBarPush?.summary ?? "")
        }
    }

    private var searchSubtitle: String {
        let filtered = store.files.filter { file in
            file.matchesSearch(store.searchText) &&
                (!store.showModifiedOnly || store.hasUnsavedChanges(fileID: file.id))
        }
        return "\(filtered.count) \(filtered.count == 1 ? "file" : "files")"
    }

    /// True when the simulated bar is the open config, so editing the
    /// simulation writes into a draft instead of a file on disk.
    private var simIsEditable: Bool {
        let source = store.barRenderSource
            ?? BarRenderChoices.defaultSource(configs: store.configs,
                                              openConfigID: store.selectedConfig?.id)
        guard case .config(let id) = source else { return false }
        return id == store.selectedConfig?.id
    }

    /// The inspector panel of the split view. It lives here, not in the
    /// preview pane, so hiding it never moves the pane content.
    @ViewBuilder
    private var inspectorPanel: some View {
        Group {
            if simIsEditable {
                if let alias = store.simSelectedAlias,
                   let file = store.configFile(for: store.barRenderState.itemOrigins[alias]) {
                    SimulationItemInspector(store: store,
                                            theme: store.appTheme,
                                            alias: alias,
                                            file: file,
                                            onOpen: {
                                                store.simSelectedAlias = alias
                                                store.selectedFileID = file.id
                                                store.detailPaneMode = .edit
                                            },
                                            onClose: { store.simSelectedAlias = nil })
                } else {
                    SimulationBarInspector(store: store, theme: store.appTheme)
                }
            } else {
                Label("This bar is shown as it is on disk. Open its config to edit it in the simulation.",
                      systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(store.appTheme.muted)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.simInspectorPresented = false
                } label: {
                    Label("Hide Inspector", systemImage: "sidebar.right")
                }
                .labelStyle(.iconOnly)
                .help("Hide the inspector (Control-Command-I)")
            }
        }
    }
}
