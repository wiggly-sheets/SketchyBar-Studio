import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by the app so the delegate can check for unsaved work.
    weak var store: SketchyBarStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Repair an install that a crash interrupted before the app touches
        // any config.
        SafeFileReplacer().recoverPendingInstalls()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Asks before quitting while drafts are still in memory.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, store.hasUnsavedChanges else { return .terminateNow }

        let alert = NSAlert()
        alert.messageText = "You have unsaved changes."
        alert.informativeText = "Save your edits to your SketchyBar config before quitting SketchyBar Studio?"
        alert.addButton(withTitle: "Save All")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning

        // Defer the modal alert to the next run-loop turn: running it
        // synchronously while answering terminateLater nests a modal
        // session inside the termination sequence.
        DispatchQueue.main.async { [weak self] in
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                NSApp.reply(toApplicationShouldTerminate: self?.saveAllAndMayTerminate() ?? false)
            case .alertSecondButtonReturn:
                NSApp.reply(toApplicationShouldTerminate: true)
            default:
                NSApp.reply(toApplicationShouldTerminate: false)
            }
        }
        return .terminateLater
    }

    /// Saves every change and reports whether the app may quit. A draft
    /// that could not be saved, such as the draft of a file that is missing
    /// from disk, keeps the app open and is named in the status message.
    @MainActor
    func saveAllAndMayTerminate() -> Bool {
        guard let store else { return true }
        store.saveAllChangedFiles()
        return !store.hasUnsavedChanges
    }

    /// Keeps the app alive when the last window closes while drafts exist.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(store?.hasUnsavedChanges ?? false)
    }

    /// Brings the main window back when the user clicks the dock icon
    /// while the app is alive with drafts but no visible window.
    func applicationShouldHandleReopen(_ sender: NSApplication, _ hasVisibleWindows: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        return true
    }
}

@main
struct SketchyBarStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = SketchyBarStore()
    @StateObject private var quickOpen = QuickOpenPresenter()

    var body: some Scene {
        Window("SketchyBar Studio", id: "main") {
            ContentView(store: store, quickOpen: quickOpen)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear { appDelegate.store = store }
        }
        .commands {
            CommandGroup(replacing: .undoRedo) {
                // Reading focusRevision re-evaluates these items when the
                // first responder changes; without it the enabled state
                // would only refresh on unrelated store changes.
                let focusRevision = store.focusRevision
                let textUndoManager = focusedTextUndoManager()
                let canUndo = (textUndoManager.map { $0.canUndo } ?? store.canUndo) || focusRevision < 0
                let canRedo = textUndoManager.map { $0.canRedo } ?? store.canRedo

                Button(textUndoManager?.undoMenuItemTitle ?? (store.undoTitle.map { "Undo \($0)" } ?? "Undo")) {
                    performUndo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!canUndo)

                Button(textUndoManager?.redoMenuItemTitle ?? (store.redoTitle.map { "Redo \($0)" } ?? "Redo")) {
                    performRedo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!canRedo)
            }

            SidebarCommands()
            InspectorCommands()

            CommandGroup(after: .sidebar) {
                Toggle("Show Code Preview", isOn: $store.showCodePreview)
                Toggle("Edit Source", isOn: $store.showSourceEditor)
                    .disabled(!store.showSourceEditor && !(store.selectedFile.map { store.canEditSource(for: $0) } ?? false))

                Divider()

                Button("Show Editor") { store.detailPaneMode = .edit }
                    .disabled(store.detailPaneMode == .edit)
                Button("Show Live Simulation") { store.detailPaneMode = .preview }
                    .disabled(store.detailPaneMode == .preview)
            }

            CommandGroup(after: .windowArrangement) {
                Button("Show SketchyBar Studio") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
                }
            }

            CommandMenu("Config") {
                Button("Add Item…") {
                    store.showsAddItemWizard = true
                }

                Toggle("Changed Only", isOn: $store.showModifiedOnly)

                Divider()

                Button("Close Store") {
                    store.showsStore = false
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!store.showsStore)

                Button("Open Store") {
                    store.showsStore = true
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(store.showsStore)

                Divider()

                Button("Reachability…") {
                    store.showsReachability = true
                }

                Button("Diagnostics…") {
                    store.showsDiagnostics = true
                }

                Button("Duplicates…") {
                    store.showsDuplicates = true
                }

                Divider()

                Button("Save & Apply") {
                    store.saveAllAndApply()
                }
                .disabled(store.unsavedFileCount == 0)

                Button("Discard Changes") {
                    store.discardSelectedChanges()
                }
                .disabled(!store.selectedHasUnsavedChanges)

                Button("Reveal in Finder") {
                    store.revealSelectedFile()
                }
                .disabled(store.selectedFile == nil)

                Button("Open in Default Editor") {
                    store.openSelectedFileExternally()
                }
                .disabled(store.selectedFile == nil)

                Button("Clone Item…") {
                    store.cloneFile = store.selectedFile
                }
                .disabled(store.selectedFile == nil)

                Button("Reveal Selected Diagnostic in Finder") {
                    if let url = store.selectedDiagnosticFileURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .disabled(store.selectedDiagnosticFileURL == nil)

                Divider()

                Button("Apply Bar Settings") {
                    store.requestLiveBarSettingsPush()
                }
                .disabled(!store.isLiveBarSourceLive || store.liveBarIsWorking)

                Button("Restore Bar") {
                    store.restoreLiveBar()
                }
                .disabled(!store.liveBarHasSnapshot || store.liveBarIsWorking)
            }

            CommandGroup(after: .newItem) {
                Button("Quick Open…") {
                    quickOpen.isPresented = true
                }
                .keyboardShortcut("p", modifiers: .command)
            }

            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    requestSaveReview()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(store.selectedFile == nil || !store.selectedHasUnsavedChanges || store.selectedHasLoadError)

                Button("Save All Changed Files") {
                    store.saveAllChangedFiles()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(store.unsavedFileCount == 0)
            }

            CommandGroup(after: .saveItem) {
                Button("Reload Configs") {
                    store.reloadAsync()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Button("Apply to SketchyBar") {
                    store.applySketchyBarReload()
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsView(store: store)
                .preferredColorScheme(store.appearanceMode.colorScheme)
        }
        .windowResizability(.contentSize)
    }

    /// The undo manager of the text editor that has focus, if any. While a
    /// text field or the source editor holds focus, undo and redo belong
    /// to the typing there; the app's own undo history only runs when the
    /// focus is elsewhere.
    private func focusedTextUndoManager() -> UndoManager? {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return nil }
        return editor.undoManager
    }

    private func performUndo() {
        if let undoManager = focusedTextUndoManager() {
            if undoManager.canUndo { undoManager.undo() }
        } else {
            store.undo()
        }
    }

    private func performRedo() {
        if let undoManager = focusedTextUndoManager() {
            if undoManager.canRedo { undoManager.redo() }
        } else {
            store.redo()
        }
    }

    /// The Save command opens the same save review as the Save button of
    /// the editor, so the keyboard never skips the review.
    private func requestSaveReview() {
        if store.selectedHasUnsavedChanges {
            // The editor (and its save-review consumer) is unmounted while
            // the Store pane is shown; return to the editor first so the
            // request is consumed instead of sticking in the flag.
            store.showsStore = false
            store.detailPaneMode = .edit
            store.saveReviewRequested = true
        } else {
            store.saveSelectedFile()
        }
    }
}
