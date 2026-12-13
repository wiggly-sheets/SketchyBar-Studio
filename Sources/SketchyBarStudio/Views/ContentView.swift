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
        .preferredColorScheme(.dark)
        .searchable(text: $store.searchText, placement: .toolbar, prompt: "Search files and values")
        .navigationSubtitle(searchSubtitle)
        .sheet(isPresented: $store.showsReachability) {
            ReachabilityView(rootURL: store.configRoot)
        }
        .sheet(isPresented: $store.showsDiagnostics) {
            DiagnosticsView(rootURL: store.configRoot, store: store)
        }
        .sheet(isPresented: $store.showsDuplicates) {
            DuplicatesView(rootURL: store.configRoot)
        }
        .onChange(of: store.selectedFileID) { _, newValue in
            if newValue != nil { store.showsStore = false }
        }
        .onChange(of: store.showsStore) { _, _ in
            store.saveReviewRequested = false
        }
        .onAppear {
            columnVisibility = columnVisibilityRaw == "detailOnly" ? .detailOnly : .all
            store.restoreSavedSelectionIfNeeded()
        }
        .onChange(of: columnVisibility) { _, newValue in
            columnVisibilityRaw = newValue == .detailOnly ? "detailOnly" : "all"
        }
        .onChange(of: store.files.map(\.id)) { _, _ in
            store.restoreSavedSelectionIfNeeded()
        }
        .sheet(isPresented: $store.showsAddItemWizard) {
            AddItemWizard(store: store)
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
}
