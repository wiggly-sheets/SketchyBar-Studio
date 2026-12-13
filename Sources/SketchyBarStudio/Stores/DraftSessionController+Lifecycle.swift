import Foundation

/// Lifecycle resets of `DraftSessionController` that the store drives
/// on a config switch and on a scan: the one place that writes the
/// sessions, the value index and the undo stack from outside the
/// controller, so the store itself never reaches into them.
extension DraftSessionController {
    /// Drops every session and the index of their values. The drafts
    /// of the old root go with them; the caller has already refused
    /// the switch while work was unsaved.
    func clearSessionsForConfigSwitch() {
        sessions.removeAll()
        valueIndex.removeAll()
    }

    /// Drops the undo history of the old root.
    func clearUndoHistoryForConfigSwitch() {
        undoStack.clear()
        undoRevision &+= 1
    }

    /// Takes over the sessions a fresh scan built.
    func replaceSessionsForScan(_ sessions: [ConfigFile.ID: DocumentSession]) {
        self.sessions = sessions
    }
}