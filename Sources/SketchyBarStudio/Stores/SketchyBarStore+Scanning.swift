import Foundation

extension SketchyBarStore {
    /// The signature of the files of a source on disk.
    ///
    /// The files of a source that is not open are read from disk, so the
    /// render has to follow the files and not the drafts of the app.
    func diskSignature(for source: BarRenderSource) -> Int {
        FileSignature.of(barRenderFiles(for: source).map(\.url))
    }

    /// Reads every config file once and scans it. It only touches file
    /// URLs, so it can run off the main actor.
    nonisolated static func scanConfig(rootURL: URL, configURLs: [URL]) -> [ScannedConfigFile] {
        let locator = SketchyBarConfigLocator()
        let activationReferences = ConfigActivationService().references(for: configURLs, rootURL: rootURL)

        let scanned: [ScannedConfigFile] = configURLs.compactMap { url -> ScannedConfigFile? in
            guard let kind = locator.kind(for: url) else { return nil }
            let scanned = Self.scanCache.scanned(url: url, kind: kind)
            let file = ConfigFile(
                url: url,
                rootURL: rootURL,
                kind: kind,
                values: scanned.values,
                activationReference: activationReferences[url.path]
            )
            return ScannedConfigFile(file: file, contents: scanned.contents, loadError: scanned.loadError)
        }
        Self.scanCache.prune(keeping: Set(configURLs.map(\.path)))
        return scanned
    }

    /// Re-reads every config file. Drafts are carried over by stable key, so
    /// they survive line shifts. Files that vanished from disk keep their
    /// session so their drafts are not lost. Returns the warnings that
    /// belong in the status message.
    @discardableResult
    func reload(preservingDraftsExcept discardedFileIDs: Set<ConfigFile.ID>) -> [String] {
        reloadGeneration += 1
        diskSignatureCache.removeAll()
        let scanned = Self.scanConfig(rootURL: configRoot, configURLs: locator.configFiles(in: configRoot))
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
            } else if var existing = sessions[scannedConfig.id] {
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
        for (fileID, session) in sessions where nextSessions[fileID] == nil {
            var kept = session
            kept.markMissingFromDisk()
            nextSessions[fileID] = kept
            vanishedFiles.append(kept.file)
        }
        sessions = nextSessions
        vanishedFiles.sort { $0.id < $1.id }
        missingFiles = vanishedFiles
        files = scanned.compactMap { nextSessions[$0.file.id]?.file }
        pruneStagedLoaderOrders()
        profiles = profileService.listProfiles(for: selectedConfigProfileID)
        refreshLibraryProfiles()
        rebuildValueIndex()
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
        guard reloadGeneration == generation else { return }
        apply(scanned, preservingDraftsExcept: [])
    }

    /// Reads the values of a file again, so their offsets belong to the
    /// text the app writes with.
    ///
    /// A draft that cannot be matched to a value of the new text is kept,
    /// so no work is lost.
    func rescanValues(in session: DocumentSession) -> DocumentSession {
        var session = session
        let values = ConfigScanCache.scanValues(kind: session.file.kind, fileURL: session.file.url, contents: session.savedContents)
        let scanned = ConfigFile(
            url: session.file.url,
            rootURL: session.file.rootURL,
            kind: session.file.kind,
            values: values,
            activationReference: session.file.activationReference
        )
        let wasMissing = session.file.isMissingFromDisk
        _ = session.merge(from: scanned)
        session.file.isMissingFromDisk = wasMissing
        return session
    }

    /// Puts a session back into the store and keeps the files and the value
    /// index in step with it.
    func store(session: DocumentSession) {
        sessions[session.file.id] = session
        syncFiles()
        rebuildValueIndex()
    }

    func syncFiles() {
        let orderedIDs = files.map(\.id)
        let orderedIDSet = Set(orderedIDs)
        var next = orderedIDs.compactMap { sessions[$0]?.file }
        let leftovers = sessions.values
            .map(\.file)
            .filter { !orderedIDSet.contains($0.id) && !$0.isMissingFromDisk }
            .sorted { $0.id < $1.id }
        next.append(contentsOf: leftovers)
        files = next
        // The files that are missing from disk keep their place in the
        // sidebar, with the drafts they hold.
        missingFiles = sessions.values
            .map(\.file)
            .filter { $0.isMissingFromDisk }
            .sorted { $0.id < $1.id }
    }

    private func rebuildValueIndex() {
        var index: [LuaEditableValue.ID: ValueLocation] = [:]
        for (fileID, session) in sessions {
            for (position, value) in session.file.values.enumerated() where index[value.id] == nil {
                index[value.id] = ValueLocation(fileID: fileID, valueID: value.id, position: position)
            }
        }
        valueIndex = index
    }
}
