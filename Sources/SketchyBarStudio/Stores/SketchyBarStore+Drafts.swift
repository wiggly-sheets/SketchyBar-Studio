import Foundation

extension SketchyBarStore {
    @discardableResult
    func update(valueID: LuaEditableValue.ID, draftValue: String) -> Bool {
        draftSessions.update(valueID: valueID, draftValue: draftValue)
    }

    func registerUndo(_ action: UndoAction) {
        draftSessions.registerUndo(action)
    }

    @discardableResult
    func saveSelectedFile() -> Bool {
        draftSessions.saveSelectedFile()
    }

    @discardableResult
    func saveAllChangedFiles() -> Bool {
        draftSessions.saveAllChangedFiles()
    }

    func saveAllAndApply() {
        draftSessions.saveAllAndApply()
    }

    func discardSelectedChanges() {
        draftSessions.discardSelectedChanges()
    }

    func prepareSourceEditing(for file: ConfigFile) {
        draftSessions.prepareSourceEditing(for: file)
    }

    func canEditSource(for file: ConfigFile) -> Bool {
        draftSessions.canEditSource(for: file)
    }

    func sourceContents(for file: ConfigFile) -> String {
        draftSessions.sourceContents(for: file)
    }

    func sourceLoadError(for file: ConfigFile) -> String? {
        draftSessions.sourceLoadError(for: file)
    }

    func sourceHasUnsavedChanges(for file: ConfigFile) -> Bool {
        draftSessions.sourceHasUnsavedChanges(for: file)
    }

    func effectiveContents(for file: ConfigFile) -> String? {
        draftSessions.effectiveContents(for: file)
    }

    func structuredContents(for file: ConfigFile) -> String? {
        draftSessions.structuredContents(for: file)
    }

    static func draftsFitBase(_ values: [LuaEditableValue], base: String) -> Bool {
        DraftSessionController.draftsFitBase(values, base: base)
    }

    func previewIssue(for file: ConfigFile) -> String? {
        draftSessions.previewIssue(for: file)
    }

    func saveReview(for file: ConfigFile) -> SaveReviewPreview? {
        draftSessions.saveReview(for: file)
    }

    func loadError(for file: ConfigFile) -> String? {
        draftSessions.loadError(for: file)
    }

    func updateSourceContents(_ contents: String, for file: ConfigFile) {
        draftSessions.updateSourceContents(contents, for: file)
    }

    func discardSourceChanges(for file: ConfigFile) {
        draftSessions.discardSourceChanges(for: file)
    }

    @discardableResult
    func saveRawContents(for file: ConfigFile) -> Bool {
        draftSessions.saveRawContents(for: file)
    }
}
