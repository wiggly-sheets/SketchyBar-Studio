import Foundation

/// Writes a document session's draft to disk, transactionally.
///
/// The session holds the state; this service owns the write: validation,
/// the backup of the bytes being overwritten, and the final write.
struct DocumentSessionSaver {
    private let luaScanner: LuaConfigScanner
    private let shellScanner: ShellConfigScanner
    private let backupService: ConfigBackupService
    private let replacer: SafeFileReplacer

    init(
        luaScanner: LuaConfigScanner,
        shellScanner: ShellConfigScanner,
        backupService: ConfigBackupService,
        replacer: SafeFileReplacer = SafeFileReplacer()
    ) {
        self.luaScanner = luaScanner
        self.shellScanner = shellScanner
        self.backupService = backupService
        self.replacer = replacer
    }

    /// Validates, backs up, and writes the draft (raw or structured) to disk.
    /// Throws on competing drafts, an external edit (fingerprint change), or
    /// write failure. After a successful save, the session's saved contents
    /// reflect the new on-disk content and the raw draft is cleared.
    func save(_ session: inout DocumentSession) throws {
        guard session.hasUnsavedChanges else { return }
        guard !(session.hasRawDraft && session.hasStructuredDraft) else { throw DocumentSessionError.competingDrafts }
        if !session.hasRawDraft,
           let invalid = session.file.values.first(where: {
               $0.draftValue != $0.originalValue
                   && !$0.isMissingFromFile
                   && !SketchyBarValueRules.canSerializeDraft($0)
           }) {
            // A value the scanner cannot write is not dropped silently: the
            // draft stays in memory and the user is told why.
            throw DocumentSessionError.unrepresentableValue(invalid.keyPath, session.file.displayName)
        }
        let currentContents = try String(contentsOf: session.file.url, encoding: .utf8)
        guard currentContents == session.savedContents else { throw DocumentSessionError.changedOnDisk }
        // Re-read right before the backup so an external edit is not lost
        // and a refused save never replaces the previous mirror backup.
        let finalContents = try String(contentsOf: session.file.url, encoding: .utf8)
        guard finalContents == session.savedContents else { throw DocumentSessionError.changedOnDisk }
        // The backup holds the bytes that are about to be overwritten, not
        // whatever another process may have written in the meantime.
        _ = try backupService.backup(fileURL: session.file.url, rootURL: session.file.rootURL, contents: session.savedContents)
        // Mark saved from the text just written, not from a re-read: the
        // write already landed, so a failing read must not turn a
        // successful save into a reported failure.
        let writtenContents: String
        if session.hasRawDraft, let draftContents = session.draftContents {
            try replacer.writeAtomicallyPreservingSymlinks(draftContents, to: session.file.url)
            writtenContents = draftContents
        } else {
            switch session.file.kind {
            case .lua:
                try luaScanner.save(values: session.file.values, to: session.file.url, rootURL: session.file.rootURL)
                writtenContents = luaScanner.updatedContents(values: session.file.values, originalContents: session.savedContents)
            case .shell, .sketchybarRC:
                try shellScanner.save(values: session.file.values, to: session.file.url, rootURL: session.file.rootURL)
                writtenContents = shellScanner.updatedContents(values: session.file.values, originalContents: session.savedContents)
            }
        }
        session.markSaved(with: writtenContents)
    }
}
