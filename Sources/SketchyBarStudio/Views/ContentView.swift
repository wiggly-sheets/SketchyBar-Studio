import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: SketchyBarStore
    @ObservedObject var quickOpen: QuickOpenPresenter
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(store: store, onOpenStore: { store.showsStore = true })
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
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    columnVisibility = sidebarIsVisible ? .detailOnly : .all
                } label: {
                    Label(sidebarIsVisible ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left")
                }
                .help(sidebarIsVisible ? "Hide the left sidebar" : "Show the left sidebar")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if store.showsStore {
                    Button {
                        store.showsStore = false
                    } label: {
                        Label("Close Store", systemImage: "xmark.circle")
                    }
                    .help("Return to the config editor")
                }

                Toggle(isOn: $store.showModifiedOnly) {
                    Label("Changed Only", systemImage: "line.3.horizontal.decrease.circle")
                }
                .help("Show only changed values")

                Button {
                    store.showsAddItemWizard = true
                } label: {
                    Label("Add Item", systemImage: "plus")
                }
                .help("Create a new bar item")

                Button {
                    store.reloadAsync()
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }

                Button {
                    store.saveSelectedFile()
                } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                }
                .disabled(store.selectedFile == nil || !store.selectedHasUnsavedChanges || store.selectedHasLoadError)

                Button {
                    store.saveAllChangedFiles()
                } label: {
                    Label("Save All", systemImage: "square.and.arrow.down.on.square")
                }
                .disabled(store.unsavedFileCount == 0)

                Button {
                    store.applySketchyBarReload()
                } label: {
                    Label("Apply", systemImage: "bolt")
                }

                Button {
                    store.saveAllAndApply()
                } label: {
                    Label("Save & Apply", systemImage: "checkmark.circle")
                }
                .disabled(store.unsavedFileCount == 0)

                Button {
                    store.requestLiveBarSettingsPush()
                } label: {
                    Label("Apply Bar Settings", systemImage: "slider.horizontal.below.rectangle")
                }
                .disabled(!store.isLiveBarSourceLive || store.liveBarIsWorking)
                .help("Push the settings of the bar itself, such as its height, its margin and its colors, to the live SketchyBar. The live update mode never pushes them.")

                Button {
                    store.restoreLiveBar()
                } label: {
                    Label("Restore Bar", systemImage: "arrow.uturn.backward")
                }
                .disabled(!store.liveBarHasSnapshot || store.liveBarIsWorking)
                .help("Put the live SketchyBar back to the state it had before the first push of this app.")

                Button {
                    store.showsReachability = true
                } label: {
                    Label("Reachability", systemImage: "checklist")
                }
                .help("Show which config files are loaded and which ones are dead")

                Button {
                    store.showsDiagnostics = true
                } label: {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
                .help("Check the config for problems SketchyBar ignores")

                Button {
                    store.showsDuplicates = true
                } label: {
                    Label("Duplicates", systemImage: "square.on.square")
                }
                .help("Find item files that are nearly the same")
            }
        }
        .sheet(isPresented: $store.showsReachability) {
            ReachabilityView(rootURL: store.configRoot)
        }
        .sheet(isPresented: $store.showsDiagnostics) {
            DiagnosticsView(rootURL: store.configRoot)
        }
        .sheet(isPresented: $store.showsDuplicates) {
            DuplicatesView(rootURL: store.configRoot)
        }
        .onChange(of: store.selectedFileID) { _, newValue in
            if newValue != nil { store.showsStore = false }
        }
        .onAppear { store.restoreSavedSelectionIfNeeded() }
        .onChange(of: store.files.map(\.id)) { _, _ in
            store.restoreSavedSelectionIfNeeded()
        }
        .sheet(isPresented: $store.showsAddItemWizard) {
            AddItemWizard(store: store)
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

    private var sidebarIsVisible: Bool {
        columnVisibility != .detailOnly
    }
}
