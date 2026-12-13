import Foundation

extension SketchyBarStore {
    /// The signature of the files of a source on disk.
    ///
    /// The files of a source that is not open are read from disk, so the
    /// render has to follow the files and not the drafts of the app.
    func diskSignature(for source: BarRenderSource) -> Int {
        FileSignature.of(barRenderFiles(for: source).map(\.url))
    }

    /// Re-reads every config file. Drafts are carried over by stable key, so
    /// they survive line shifts. Files that vanished from disk keep their
    /// session so their drafts are not lost. Returns the warnings that
    /// belong in the status message.
    @discardableResult
    func reload(preservingDraftsExcept discardedFileIDs: Set<ConfigFile.ID>) -> [String] {
        configScanner.bumpReloadGeneration()
        configScanner.clearDiskSignatureCache()
        let scanned = configScanner.scanConfig(rootURL: configRoot, configURLs: locator.configFiles(in: configRoot))
        return apply(scanned, preservingDraftsExcept: discardedFileIDs)
    }

    /// Takes over a freshly scanned config and rebuilds the session state.
    @discardableResult
    private func apply(_ scanned: [ScannedConfigFile], preservingDraftsExcept discardedFileIDs: Set<ConfigFile.ID>) -> [String] {
        var nextSessions: [ConfigFile.ID: DocumentSession] = [:]
        var warnings: [String] = []
        for scannedFile in scanned {
            let scannedConfig = scannedFile.file
            if discardedFileIDs.contains(scannedConfig.id) {
                nextSessions[scannedConfig.id] = DocumentSession(
                    file: scannedConfig,
                    savedContents: scannedFile.contents ?? "",
                    loadError: scannedFile.loadError
                )
            } else if var existing = draftSessions.sessions[scannedConfig.id] {
                if !existing.hasRawDraft {
                    existing.refresh(with: scannedFile.contents, loadError: scannedFile.loadError)
                } else if scannedFile.contents != nil {
                    // The file is back, even when a raw draft is still open.
                    // The stale "missing from disk" error must not hide it.
                    existing.clearMissingState()
                }
                let missingDrafts = existing.merge(from: scannedConfig)
                if missingDrafts > 0 {
                    warnings.append("\(missingDrafts) edited \(missingDrafts == 1 ? "value" : "values") no longer \(missingDrafts == 1 ? "exists" : "exist") in \(scannedConfig.url.lastPathComponent) and \(missingDrafts == 1 ? "was kept as a draft" : "were kept as drafts").")
                }
                nextSessions[scannedConfig.id] = existing
            } else {
                nextSessions[scannedConfig.id] = DocumentSession(
                    file: scannedConfig,
                    savedContents: scannedFile.contents ?? "",
                    loadError: scannedFile.loadError
                )
            }
        }
        // Files that vanished from disk keep their session so drafts survive.
        var vanishedFiles: [ConfigFile] = []
        for (fileID, session) in draftSessions.sessions where nextSessions[fileID] == nil {
            var kept = session
            kept.markMissingFromDisk()
            nextSessions[fileID] = kept
            vanishedFiles.append(kept.file)
        }
        draftSessions.replaceSessionsForScan(nextSessions)
        vanishedFiles.sort { $0.id < $1.id }
        missingFiles = vanishedFiles
        files = scanned.compactMap { nextSessions[$0.file.id]?.file }
        loaderOrderController.pruneStagedLoaderOrders()
        profileController.refreshProfiles(for: selectedConfigProfileID)
        refreshLibraryProfiles()
        draftSessions.rebuildValueIndex()
        if selectedFileID == nil {
            // Prefer the file selected when the app last quit; the
            // first file is only the fallback when nothing was saved
            // or the saved file is gone.
            restoreSavedSelectionIfNeeded()
        }
        if selectedFileID == nil {
            selectedFileID = files.first?.id
        } else if !files.contains(where: { $0.id == selectedFileID }) && !missingFiles.contains(where: { $0.id == selectedFileID }) {
            selectedFileID = files.first?.id
        }
        for file in missingFiles {
            warnings.append("\(file.displayName) is missing from disk; its unsaved draft was kept.")
        }
        var message = files.isEmpty
            ? "No supported Lua or shell config files found in \(configRoot.path)."
            : "Loaded \(files.count) config files from \(selectedConfig?.name ?? configRoot.lastPathComponent)."
        if let libraryErrorMessage {
            message += " Config library could not be read: \(libraryErrorMessage)"
        }
        if !warnings.isEmpty { message += " " + warnings.joined(separator: " ") }
        let kind: StatusKind
        if libraryErrorMessage != nil {
            kind = .error
        } else if !warnings.isEmpty {
            kind = .warning
        } else if files.isEmpty {
            kind = .info
        } else {
            kind = .success
        }
        setStatus(message, kind: kind)
        return warnings
    }

    /// Takes over a scan that finished in the background, unless a newer
    /// reload started in the meantime.
    func applyIfCurrent(_ scanned: [ScannedConfigFile], generation: Int) {
        guard configScanner.reloadGeneration == generation else { return }
        apply(scanned, preservingDraftsExcept: [])
    }

}
