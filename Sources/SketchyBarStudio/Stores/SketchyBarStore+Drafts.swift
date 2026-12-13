import Foundation

extension SketchyBarStore {
    /// The status when the value of a draft is gone.
    static let missingValueStatusMessage = "That value no longer exists — reload the file to pick up changes."

    @discardableResult
    func update(valueID: LuaEditableValue.ID, draftValue: String) -> Bool {
        guard let location = valueIndex[valueID] else {
            setStatus(Self.missingValueStatusMessage, kind: .warning)
            return false
        }
        guard let previous = value(at: location)?.draftValue else {
            setStatus(Self.missingValueStatusMessage, kind: .warning)
            return false
        }
        guard applyDraft(valueID: valueID, draftValue: draftValue) else { return false }
        registerUndo(UndoAction(
            title: "Change \(value(at: location)?.keyPath ?? "value")",
            coalescingKey: "value:\(location.fileID):\(valueID)",
            // The stack drops a step whose value is gone before it runs
            // the closure, so the value is there.
            undo: { [weak self] in
                guard let self else { return false }
                guard self.applyDraft(valueID: valueID, draftValue: previous) else {
                    self.setStatus("Undo failed: \(self.statusMessage)", kind: .error)
                    return false
                }
                return true
            },
            redo: { [weak self] in self?.applyDraft(valueID: valueID, draftValue: draftValue) ?? false },
            // A step whose value is gone is dropped, so it cannot block the
            // history for good.
            isDead: { [weak self] in self?.valueIsGone(valueID) ?? true }
        ))
        return true
    }

    /// Writes a draft into a value without adding an undo step.
    @discardableResult
    private func applyDraft(valueID: LuaEditableValue.ID, draftValue: String) -> Bool {
        guard let location = valueIndex[valueID] else {
            setStatus(Self.missingValueStatusMessage, kind: .warning)
            return false
        }
        guard sessions[location.fileID]?.hasRawDraft != true else {
            setStatus("Save or revert the source draft before changing this file with controls.", kind: .warning)
            return false
        }
        guard var session = sessions[location.fileID], value(at: location) != nil else {
            setStatus(Self.missingValueStatusMessage, kind: .warning)
            return false
        }
        var values = session.file.values
        values[location.position].draftValue = draftValue
        // The flags of the file are kept, so a file that is missing from
        // disk stays marked as missing after an edit.
        session.file = ConfigFile(
            url: session.file.url,
            rootURL: session.file.rootURL,
            kind: session.file.kind,
            values: values,
            activationReference: session.file.activationReference,
            isMissingFromDisk: session.file.isMissingFromDisk
        )
        sessions[location.fileID] = session
        syncFiles()
        // A background scan that started before this edit must not replace
        // the saved text with an older copy when it finishes.
        reloadGeneration &+= 1
        // The live bar follows the edit when the mode says so.
        scheduleLiveBarPush()
        return true
    }

    /// The value an index entry points at, when it still holds that value.
    private func value(at location: ValueLocation) -> LuaEditableValue? {
        guard let session = sessions[location.fileID],
              session.file.values.indices.contains(location.position),
              session.file.values[location.position].id == location.valueID else { return nil }
        return session.file.values[location.position]
    }

    /// True when the value of an undo step is gone from the file.
    ///
    /// Such a step has nothing left to do, so it must not block the
    /// history.
    private func valueIsGone(_ valueID: LuaEditableValue.ID) -> Bool {
        guard let location = valueIndex[valueID] else { return true }
        return value(at: location) == nil
    }

    /// True when the file of an undo step is gone, so the step has nothing
    /// left to do.
    private func sourceIsGone(_ fileID: ConfigFile.ID) -> Bool {
        sessions[fileID] == nil
    }

    /// Adds an undo step for a change the user made.
    func registerUndo(_ action: UndoAction) {
        undoStack.register(action)
        undoRevision &+= 1
    }

    @discardableResult
    func saveSelectedFile() -> Bool {
        guard let selectedFile, var session = sessions[selectedFile.id] else { return false }
        if session.file.isMissingFromDisk {
            setStatus("\(selectedFile.displayName) is missing from disk, so its draft was kept. Put the file back, then save it.", kind: .warning)
            return false
        }
        guard !(session.hasRawDraft && session.hasStructuredDraft) else {
            setStatus(DocumentSessionError.competingDrafts.localizedDescription, kind: .error)
            return false
        }
        guard session.hasUnsavedChanges || !stagedLoaderOrders.isEmpty else {
            setStatus("No unsaved changes in \(selectedFile.displayName).", kind: .info)
            return true
        }
        let droppedDrafts = missingDraftCount(in: session)
        var fileContentsSaved = false
        do {
            if session.hasUnsavedChanges {
                try sessionSaver.save(&session)
                sessions[selectedFile.id] = session
                fileContentsSaved = true
            }
            for key in stagedLoaderOrders.keys.sorted() { try applyStagedLoaderOrder(forKey: key) }
            reload(preservingDraftsExcept: [selectedFile.id])
            setStatus("Saved \(selectedFile.displayName) and backed up the original under backups/." + droppedDraftSuffix(droppedDrafts), kind: droppedDrafts > 0 ? .warning : .success)
            return true
        } catch {
            if fileContentsSaved {
                reload(preservingDraftsExcept: [selectedFile.id])
                setStatus("Saved \(selectedFile.displayName), but its loader order could not be saved: \(error.localizedDescription)", kind: .warning)
            } else {
                setStatus("Save failed for \(selectedFile.displayName): \(error.localizedDescription)", kind: .error)
            }
            return false
        }
    }

    @discardableResult
    func saveAllChangedFiles() -> Bool {
        // The drafts of files that vanished from disk count too, so the
        // quit guard does not offer a save that cannot save everything.
        let changedIDs = Set((files + missingFiles).compactMap { hasUnsavedChanges(fileID: $0.id) ? $0.id : nil })
        guard !changedIDs.isEmpty else {
            setStatus("No unsaved changes.", kind: .info)
            return true
        }
        var savedFileIDs: Set<ConfigFile.ID> = []
        var droppedDrafts = 0
        var missingFileNames: [String] = []
        guard !files.contains(where: { sessions[$0.id]?.hasRawDraft == true && $0.hasUnsavedChanges }) else {
            setStatus(DocumentSessionError.competingDrafts.localizedDescription, kind: .error)
            return false
        }
        do {
            for fileID in changedIDs {
                guard var session = sessions[fileID] else { continue }
                if session.file.isMissingFromDisk {
                    // There is no file to write, so the draft stays in
                    // memory and is reported instead of being lost.
                    missingFileNames.append(session.file.displayName)
                    continue
                }
                droppedDrafts += missingDraftCount(in: session)
                try sessionSaver.save(&session)
                sessions[fileID] = session
                savedFileIDs.insert(fileID)
            }
            for key in stagedLoaderOrders.keys.sorted() { try applyStagedLoaderOrder(forKey: key) }
            reload(preservingDraftsExcept: savedFileIDs)
            setStatus(savedMessage(savedCount: savedFileIDs.count, missingFileNames: missingFileNames)
                + droppedDraftSuffix(droppedDrafts), kind: missingFileNames.isEmpty && droppedDrafts == 0 ? .success : .warning)
            return missingFileNames.isEmpty
        } catch {
            if !savedFileIDs.isEmpty { reload(preservingDraftsExcept: savedFileIDs) }
            setStatus("Save All stopped: \(error.localizedDescription)", kind: .error)
            return false
        }
    }

    func saveAllAndApply() {
        guard saveAllChangedFiles() else { return }
        applySketchyBarReload()
    }

    /// Discards only the selected file's change; staged orders of other files stay.
    func discardSelectedChanges() {
        guard let selectedFile else { return }
        let fileID = selectedFile.id
        let capturedSession = sessions[fileID]
        let capturedKey = loaderKey(for: selectedFile)
        let capturedOrder = capturedKey.flatMap { stagedLoaderOrders[$0] }
        applyDiscardChanges(for: fileID)
        setStatus("Discarded unsaved edits for \(selectedFile.displayName).", kind: .success)
        registerUndo(UndoAction(
            title: "Discard edits of \(selectedFile.displayName)",
            coalescingKey: nil,
            undo: { [weak self] in
                self?.restoreDiscardedChanges(
                    fileID: fileID,
                    session: capturedSession,
                    key: capturedKey,
                    order: capturedOrder
                ) ?? false
            },
            redo: { [weak self] in self?.applyDiscardChanges(for: fileID) ?? false }
        ))
    }

    /// Drops the drafts and the staged loader order of a file.
    @discardableResult
    private func applyDiscardChanges(for fileID: ConfigFile.ID) -> Bool {
        sessions.removeValue(forKey: fileID)
        discardStagedLoaderChange(fileID: fileID)
        reload(preservingDraftsExcept: [fileID])
        if files.contains(where: { $0.id == fileID }) { selectedFileID = fileID }
        // The live bar follows the change when the mode says so.
        scheduleLiveBarPush()
        return true
    }

    /// Puts back the drafts and the staged loader order a discard removed.
    /// The drafts go through the normal merge, so a draft only lands on the
    /// value it was made on.
    @discardableResult
    private func restoreDiscardedChanges(
        fileID: ConfigFile.ID,
        session: DocumentSession?,
        key: String?,
        order: [ConfigFile.ID]?
    ) -> Bool {
        if let session {
            sessions[fileID] = session
        }
        if let key, let order {
            stagedLoaderOrders[key] = order
        } else if let key {
            stagedLoaderOrders.removeValue(forKey: key)
        }
        reload(preservingDraftsExcept: [])
        stagedOrderRevision &+= 1
        return true
    }

    func prepareSourceEditing(for file: ConfigFile) {
        guard !file.hasUnsavedChanges else {
            setStatus("Save or discard control edits in \(file.displayName) before editing its source.", kind: .warning)
            return
        }
        guard var session = sessions[file.id] else { return }
        let loaded = session.savedContents
        if session.draftContents == nil { session.loadRawDraft() }
        // The values are read again, so their offsets belong to the text the
        // app writes with.
        store(session: rescanValues(in: session))
        sourceDraftRevision &+= 1
        if loaded != session.savedContents {
            setStatus("\(file.displayName) changed on disk. It was read again, so the preview shows the file as it is now.", kind: .warning)
        }
    }

    func canEditSource(for file: ConfigFile) -> Bool {
        !file.hasUnsavedChanges
    }

    func sourceContents(for file: ConfigFile) -> String { sessions[file.id]?.sourceContents ?? "" }
    func sourceLoadError(for file: ConfigFile) -> String? { loadError(for: file) }
    func sourceHasUnsavedChanges(for file: ConfigFile) -> Bool {
        _ = sourceDraftRevision
        return sessions[file.id]?.sourceHasUnsavedChanges == true
    }

    /// The contents the file would have with the pending drafts applied: the
    /// raw source draft when there is one, otherwise the saved contents with
    /// the structured drafts applied.
    ///
    /// The result is nil when the drafts cannot be applied to the text the
    /// app holds. That happens when the file changed on disk after the
    /// values were scanned, because the offsets of a value belong to the
    /// text it was scanned from.
    func effectiveContents(for file: ConfigFile) -> String? {
        guard let session = sessions[file.id] else { return nil }
        if session.hasRawDraft { return session.sourceContents }
        guard session.hasStructuredDraft else { return session.savedContents }
        guard Self.draftsFitBase(session.file.values, base: session.savedContents) else {
            reportPreviewIssue(for: file)
            return nil
        }
        switch file.kind {
        case .lua:
            return luaScanner.updatedContents(values: session.file.values, originalContents: session.savedContents)
        case .shell, .sketchybarRC:
            return shellScanner.updatedContents(values: session.file.values, originalContents: session.savedContents)
        }
    }

    /// The contents of a file for the push to the live bar.
    ///
    /// A raw source draft is never pushed: the source of a file is a whole
    /// file, and a half-typed file must not reach the live bar. The mode
    /// `While Editing` pushes the structured values only.
    func structuredContents(for file: ConfigFile) -> String? {
        guard let session = sessions[file.id] else { return nil }
        if session.hasRawDraft { return session.savedContents }
        return effectiveContents(for: file)
    }

    /// True when the edited values of a file can be written into the text
    /// the app holds.
    ///
    /// The offsets of a value belong to the text it was scanned from, so
    /// they may only be used on that text.
    static func draftsFitBase(_ values: [LuaEditableValue], base: String) -> Bool {
        for value in values where value.draftValue != value.originalValue && !value.isMissingFromFile {
            guard value.sourceSnapshot == base,
                  value.valueStartOffset >= 0,
                  value.valueEndOffset >= value.valueStartOffset,
                  value.valueStartOffset <= base.count,
                  value.valueEndOffset <= base.count else { return false }
        }
        return true
    }

    /// The reason the preview of a file cannot be shown, when it cannot.
    func previewIssue(for file: ConfigFile) -> String? {
        guard let session = sessions[file.id] else { return nil }
        guard !session.hasRawDraft, session.hasStructuredDraft else { return nil }
        guard Self.draftsFitBase(session.file.values, base: session.savedContents) else {
            return "\(file.displayName) changed on disk, so the preview cannot be shown. Reload the config first."
        }
        return nil
    }

    /// Tells the user that the preview of a file cannot be shown.
    ///
    /// The message is set outside the view update, so the view is not
    /// redrawn while it draws.
    private func reportPreviewIssue(for file: ConfigFile) {
        guard let message = previewIssue(for: file), statusMessage != message else { return }
        Task { [weak self] in
            guard let self, self.statusMessage != message else { return }
            self.setStatus(message, kind: .warning)
        }
    }

    /// What a save would write, with the text it is compared against.
    ///
    /// The base is the text the app holds, not the text on disk, so the
    /// review shows the change the write really makes. A file that changed
    /// on disk gets a notice, because the save will be refused.
    func saveReview(for file: ConfigFile) -> SaveReviewPreview? {
        guard let session = sessions[file.id], session.loadError == nil else { return nil }
        guard let contents = effectiveContents(for: file) else { return nil }
        let base = session.savedContents
        let disk = try? String(contentsOf: file.url, encoding: .utf8)
        let notice = disk != nil && disk != base
            ? "\(file.displayName) changed on disk since it was loaded. Reload it before saving; the diff below shows the change against the loaded text."
            : nil
        return SaveReviewPreview(base: base, contents: contents, notice: notice)
    }

    /// The read error of a file, if it could not be loaded. Such a file is
    /// not editable until it is read again.
    func loadError(for file: ConfigFile) -> String? { sessions[file.id]?.loadError }

    func updateSourceContents(_ contents: String, for file: ConfigFile) {
        guard !file.hasUnsavedChanges else {
            setStatus("Save or discard control edits before changing this file's source.", kind: .warning)
            return
        }
        guard var session = sessions[file.id] else { return }
        let previous = session.sourceContents
        let base = session.savedContents
        session.updateSourceContents(contents)
        // The values are read again when the text the app writes with
        // changed, so their offsets belong to that text.
        if base != session.savedContents {
            session = rescanValues(in: session)
        }
        store(session: session)
        sourceDraftRevision &+= 1
        reloadGeneration &+= 1
        registerUndo(UndoAction(
            title: "Edit source of \(file.displayName)",
            coalescingKey: "source:\(file.id)",
            undo: { [weak self] in self?.applySourceContents(previous, for: file.id) ?? false },
            redo: { [weak self] in self?.applySourceContents(contents, for: file.id) ?? false },
            // A step whose file is gone is dropped, so it cannot block the
            // history for good.
            isDead: { [weak self] in self?.sourceIsGone(file.id) ?? true }
        ))
    }

    /// Writes the source draft of a file without adding an undo step.
    @discardableResult
    private func applySourceContents(_ contents: String, for fileID: ConfigFile.ID) -> Bool {
        // The stack drops a step whose file is gone before it runs the
        // closure, so the session is there.
        guard var session = sessions[fileID] else { return false }
        guard !session.file.hasUnsavedChanges else {
            setStatus("Save or discard control edits before changing this file's source.", kind: .warning)
            return false
        }
        session.updateSourceContents(contents)
        store(session: rescanValues(in: session))
        sourceDraftRevision &+= 1
        // The live bar follows the change when the mode says so.
        scheduleLiveBarPush()
        return true
    }

    func discardSourceChanges(for file: ConfigFile) {
        guard var session = sessions[file.id] else { return }
        let previous = session.sourceContents
        session.discardSourceChanges()
        store(session: rescanValues(in: session))
        sourceDraftRevision &+= 1
        if session.loadError == nil { setStatus("Reverted source edits for \(file.displayName).", kind: .success) }
        registerUndo(UndoAction(
            title: "Revert source of \(file.displayName)",
            coalescingKey: nil,
            undo: { [weak self] in self?.applySourceContents(previous, for: file.id) ?? false },
            redo: { [weak self] in self?.applyDiscardSourceChanges(for: file.id) ?? false },
            // A step whose file is gone is dropped, so it cannot block the
            // history for good.
            isDead: { [weak self] in self?.sourceIsGone(file.id) ?? true }
        ))
    }

    /// Reads the source of a file from disk again, without adding an undo
    /// step.
    @discardableResult
    private func applyDiscardSourceChanges(for fileID: ConfigFile.ID) -> Bool {
        guard var session = sessions[fileID] else { return false }
        session.discardSourceChanges()
        store(session: rescanValues(in: session))
        sourceDraftRevision &+= 1
        return true
    }

    @discardableResult
    func saveRawContents(for file: ConfigFile) -> Bool {
        guard var session = sessions[file.id], session.hasRawDraft else {
            setStatus("No unsaved source changes in \(file.displayName).", kind: .info)
            return true
        }
        do {
            try sessionSaver.save(&session)
            sessions[file.id] = session
            sourceDraftRevision &+= 1
            reload(preservingDraftsExcept: [file.id])
            setStatus("Saved source for \(file.displayName) and backed up the original under backups/.", kind: .success)
            return true
        } catch {
            setStatus("Source save failed for \(file.displayName): \(error.localizedDescription)", kind: .error)
            return false
        }
    }

    private func missingDraftCount(in session: DocumentSession) -> Int {
        session.file.values.filter { $0.isMissingFromFile && $0.draftValue != $0.originalValue }.count
    }

    private func droppedDraftSuffix(_ count: Int) -> String {
        guard count > 0 else { return "" }
        return " \(count) edited \(count == 1 ? "value" : "values") no longer \(count == 1 ? "exists" : "exist") in the file and could not be saved."
    }

    /// The message of a save that lists what was saved and what could not
    /// be saved because the file is gone.
    private func savedMessage(savedCount: Int, missingFileNames: [String]) -> String {
        var message = savedCount == 0
            ? "No file was saved."
            : "Saved \(savedCount) \(savedCount == 1 ? "file" : "files")."
        guard !missingFileNames.isEmpty else { return message }
        message += " \(missingFileNames.count) \(missingFileNames.count == 1 ? "file is" : "files are") missing from disk and "
            + "\(missingFileNames.count == 1 ? "its draft was not saved" : "their drafts were not saved"): "
            + missingFileNames.joined(separator: ", ")
        return message
    }
}
