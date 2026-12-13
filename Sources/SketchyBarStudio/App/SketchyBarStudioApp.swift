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

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSApp.reply(toApplicationShouldTerminate: saveAllAndMayTerminate())
        case .alertSecondButtonReturn:
            NSApp.reply(toApplicationShouldTerminate: true)
        default:
            NSApp.reply(toApplicationShouldTerminate: false)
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
                Button(store.undoTitle.map { "Undo \($0)" } ?? "Undo") {
                    performUndo()
                }
                .keyboardShortcut("z", modifiers: .command)

                Button(store.redoTitle.map { "Redo \($0)" } ?? "Redo") {
                    performRedo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }

            SidebarCommands()

            CommandMenu("Config") {
                Button("Add Item…") {
                    store.showsAddItemWizard = true
                }

                Button(store.showModifiedOnly ? "Show All Values" : "Show Changed Only") {
                    store.showModifiedOnly.toggle()
                }

                Divider()

                Button("Close Store") {
                    store.showsStore = false
                }
                .disabled(!store.showsStore)

                Button("Open Store") {
                    store.showsStore = true
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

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
                .preferredColorScheme(.dark)
        }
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
        if let undoManager = focusedTextUndoManager(), undoManager.canUndo {
            undoManager.undo()
        } else {
            store.undo()
        }
    }

    private func performRedo() {
        if let undoManager = focusedTextUndoManager(), undoManager.canRedo {
            undoManager.redo()
        } else {
            store.redo()
        }
    }

    /// The Save command opens the same save review as the Save button of
    /// the editor, so the keyboard never skips the review.
    private func requestSaveReview() {
        if store.selectedHasUnsavedChanges {
            store.saveReviewRequested = true
        } else {
            store.saveSelectedFile()
        }
    }
}
