import Foundation

/// Owns item and config creation: cloning an item, creating a config,
/// creating an item file, and the loader line that loads a created
/// item, with their undo and redo steps.
///
/// Extracted from `SketchyBarStore+ItemCreation` (round-18
/// decomposition). The store forwards its former API here (see
/// `SketchyBarStore+ItemCreation.swift`). This controller touches the
/// store only through the narrow ports below, injected by the store
/// after creation (see `SketchyBarStore.attachControllers`); the
/// backup and activation services are stateless value types, so it
/// owns its copies instead of borrowing the store's.
@MainActor
final class ItemCreationController {
    // Ports to the store. Each closure is one narrow thing this
    // controller needs; it never sees the whole store.
    var configRootProvider: () -> URL = { URL(fileURLWithPath: "/") }
    var sessionsProvider: () -> [ConfigFile.ID: DocumentSession] = { [:] }
    var effectiveContentsProvider: (ConfigFile) -> String? = { _ in nil }
    var filesProvider: () -> [ConfigFile] = { [] }
    var setStatusHandler: (String, StatusKind) -> Void = { _, _ in }
    var statusMessageProvider: () -> String = { "" }
    var isInsideConfigRootHandler: (URL) -> Bool = { _ in false }
    var canMutateLoaderHandler: (URL) -> Bool = { _ in false }
    var registerUndoHandler: (UndoAction) -> Void = { _ in }
    var reloadHandler: (Set<ConfigFile.ID>) -> Void = { _ in }
    var configsProvider: () -> [ConfigWorkspace] = { [] }
    var setConfigsHandler: ([ConfigWorkspace]) -> Void = { _ in }
    var selectedConfigIDProvider: () -> ConfigWorkspace.ID? = { nil }
    var setNewConfigPathHandler: (String) -> Void = { _ in }
    var saveConfigLibraryHandler: () -> Void = {}
    var selectConfigHandler: (ConfigWorkspace.ID, Bool) -> Void = { _, _ in }
    var setSelectedFileIDHandler: (ConfigFile.ID?) -> Void = { _ in }
    var loaderLineRecordProvider: (String) -> LoaderLineRecord? = { _ in nil }
    var setLoaderLineRecordHandler: (String, LoaderLineRecord?) -> Void = { _, _ in }
    let backupService = ConfigBackupService()
    let activationService = ConfigActivationService()

    // MARK: - Clone item

    /// The effective text of a clone: the session text with the
    /// structured drafts applied, so a clone copies unsaved edits too.
    ///
    /// The preview of the clone and the copy it writes read the same
    /// text, so the file is not read twice. A file without a session is
    /// read from disk, and nil when it cannot be read.
    func cloneSourceText(for file: ConfigFile) -> String? {
        if let session = sessionsProvider()[file.id] {
            guard session.loadError == nil else { return nil }
            return effectiveContentsProvider(file)
        }
        return try? String(contentsOf: file.url, encoding: .utf8)
    }

    /// True when the copy of a file with that name already exists.
    func cloneTargetExists(for file: ConfigFile, newName: String) -> Bool {
        let targetPath = ItemCloner().copyPath(for: file.displayName, newName: newName)
        guard !targetPath.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: configRootProvider().appendingPathComponent(targetPath).path)
    }

    /// Copies an item file with a new name and a new alias.
    ///
    /// The copy is written through the guarded write of the app, so a file
    /// that already exists is never replaced. The loader line goes into
    /// the loader file of the source, so the copy is loaded next to the
    /// source. A file without an SbarLua item has no alias and gets no
    /// loader line.
    ///
    /// Creating the copy and adding the loader line are two undo steps, so
    /// Cmd-Z takes them back one by one.
    @discardableResult
    func cloneItem(file: ConfigFile, newName: String, newAlias: String) -> CloneItemResult? {
        let cloner = ItemCloner()
        guard isInsideConfigRootHandler(file.url) else {
            setStatusHandler("Refusing to clone a file outside the config folder: \(file.url.path)", .warning)
            return nil
        }
        guard let contents = cloneSourceText(for: file) else {
            setStatusHandler("Could not read \(file.displayName).", .error)
            return nil
        }

        let targetPath = cloner.copyPath(for: ConfigPath.relativePath(of: file.url, from: configRootProvider()) ?? file.url.lastPathComponent, newName: newName)
        guard !targetPath.isEmpty else {
            setStatusHandler("\(newName) is not a safe file name.", .warning)
            return nil
        }
        let targetURL = configRootProvider().appendingPathComponent(targetPath)
        guard isInsideConfigRootHandler(targetURL) else {
            setStatusHandler("Refusing to write outside the config folder: \(targetURL.path)", .warning)
            return nil
        }
        guard !FileManager.default.fileExists(atPath: targetURL.path) else {
            setStatusHandler("\(targetURL.lastPathComponent) already exists. Choose another name.", .warning)
            return nil
        }

        let newContents = cloner.clonedContents(of: contents, newAlias: newAlias)
        guard createItemFile(
            contents: newContents,
            at: targetURL,
            overwrite: false,
            undoTitle: "Clone \(targetURL.lastPathComponent)"
        ) else { return nil }

        guard cloner.sourceAlias(in: contents) != nil else {
            setStatusHandler("Cloned \(file.displayName) to \(targetPath). The file has no sbar.add(\"item\", ...) call, so no loader line was added.", .warning)
            return CloneItemResult(
                fileURL: targetURL,
                contents: newContents,
                loaderURL: nil,
                didAddLoaderLine: false,
                loaderFailureMessage: nil
            )
        }
        guard let loaderURL = cloneLoaderURL(for: file) else {
            setStatusHandler("Cloned \(file.displayName) to \(targetPath). No loader file was found, so no loader line was added.", .warning)
            return CloneItemResult(
                fileURL: targetURL,
                contents: newContents,
                loaderURL: nil,
                didAddLoaderLine: false,
                loaderFailureMessage: nil
            )
        }

        let line = ItemScaffolder().loaderLine(for: newAlias, relativePath: targetPath, style: .sbarLua)
        guard insertLoaderLine(line, into: loaderURL, forItemFile: targetURL) else {
            return CloneItemResult(
                fileURL: targetURL,
                contents: newContents,
                loaderURL: loaderURL,
                didAddLoaderLine: false,
                loaderFailureMessage: statusMessageProvider()
            )
        }

        setStatusHandler("Cloned \(file.displayName) to \(targetPath) and added the loader line to \(loaderURL.lastPathComponent).", .success)
        return CloneItemResult(
            fileURL: targetURL,
            contents: newContents,
            loaderURL: loaderURL,
            didAddLoaderLine: true,
            loaderFailureMessage: nil
        )
    }

    /// The loader file that gets the loader line of a clone.
    ///
    /// The loader of the source comes first. Without one, the loader of the
    /// closest folder that holds the source is used, so the copy is loaded
    /// next to its siblings.
    private func cloneLoaderURL(for file: ConfigFile) -> URL? {
        if let entrypoint = file.activationReference?.entrypointURL { return entrypoint }

        let folder = file.url.deletingLastPathComponent().standardizedFileURL
        let candidates = LoaderCandidates.candidates(in: configRootProvider())
        let ancestors = candidates
            .filter { ConfigPath.isInside(folder, root: $0.deletingLastPathComponent().standardizedFileURL) }
            .sorted { $0.path.count > $1.path.count }
        return ancestors.first ?? candidates.first
    }

    // MARK: - New configs

    /// Creates a new config from a template.
    ///
    /// The folder of the config is created inside the folder the user
    /// chose. The files are written through the guarded write of the app,
    /// so a symlinked file keeps its link. A file that already exists is
    /// only replaced with `overwrite`, and a replaced file is kept in the
    /// backup mirror first.
    ///
    /// A file that cannot be written takes the files that were written
    /// before it with it, so a half written config is never left behind.
    ///
    /// The config is added to the library and selected, so the new files
    /// show up right away. The creation is undoable: undoing it removes the
    /// files and the entry of the library.
    @discardableResult
    func createConfig(
        name: String,
        in folder: URL,
        style: ConfigScaffolder.Style,
        starterItems: [ConfigScaffolder.StarterItem],
        overwrite: Bool = false
    ) -> NewConfigResult? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            setStatusHandler("Give the config a name before creating it.", .warning)
            return nil
        }
        guard !trimmedName.contains("/"), trimmedName != ".", trimmedName != ".." else {
            setStatusHandler("The name of the config may not hold a slash.", .warning)
            return nil
        }

        let rootURL = folder.standardizedFileURL.appendingPathComponent(trimmedName)
        let files = ConfigScaffolder().fileContents(style: style, starterItems: starterItems)
        let rootExisted = FileManager.default.fileExists(atPath: rootURL.path)

        guard let write = writeNewConfigFiles(files, rootURL: rootURL, overwrite: overwrite) else {
            // The write took the files it wrote with it. The folder of the
            // config only goes when the app created it. A failure to remove
            // it is reported alongside the write failure, not discarded.
            if !rootExisted, FileManager.default.fileExists(atPath: rootURL.path) {
                do {
                    try FileManager.default.removeItem(at: rootURL)
                } catch {
                    setStatusHandler(statusMessageProvider() + " Could not remove the created config folder \(rootURL.path): \(error.localizedDescription)", .error)
                }
            }
            return nil
        }
        let written = write.urls

        let config = ConfigWorkspace.make(name: trimmedName, url: rootURL)
        var updatedConfigs = configsProvider()
        updatedConfigs.append(config)
        setConfigsHandler(updatedConfigs)
        saveConfigLibraryHandler()
        setNewConfigPathHandler(rootURL.path)
        selectConfigHandler(config.id, false)
        let isSelected = selectedConfigIDProvider() == config.id
        setStatusHandler(createdConfigMessage(trimmedName, fileCount: written.count, isSelected: isSelected), isSelected ? .success : .warning)

        registerUndoHandler(UndoAction(
            title: "Create config \(trimmedName)",
            // The creation of a config is never merged with another change.
            coalescingKey: nil,
            undo: { [weak self] in
                self?.undoNewConfig(config: config,
                                    files: written,
                                    previous: write.previous,
                                    rootURL: rootURL,
                                    removeRoot: !rootExisted) ?? false
            },
            redo: { [weak self] in
                self?.redoNewConfig(config: config, files: files, previous: write.previous, rootURL: rootURL) ?? false
            }
        ))
        return NewConfigResult(rootURL: rootURL, fileURLs: written, configID: config.id)
    }

    /// What a write of a new config produced: the files that were written
    /// and the bytes of the files that were replaced.
    private struct NewConfigWrite {
        let urls: [URL]
        /// The exact text of every file that existed before the write, so
        /// undoing the creation puts the user's file back instead of
        /// deleting it.
        let previous: [URL: Data]
    }

    /// Writes the files of a new config.
    ///
    /// The files are written through the guarded write of the app, so a
    /// symlinked file keeps its link. A file that already exists is only
    /// replaced with `overwrite`, and a replaced file is kept in the backup
    /// mirror first. The bytes of a replaced file travel back with the
    /// result, so an undo restores the file instead of removing it.
    ///
    /// A file that cannot be written takes the files that were written
    /// before it with it, so a half written config is never left behind.
    ///
    /// The write does not throw: callers report through the status,
    /// so a rollback failure is appended to the failure message there
    /// instead of being discarded.
    private func writeNewConfigFiles(
        _ files: [String: String],
        rootURL: URL,
        overwrite: Bool
    ) -> NewConfigWrite? {
        let replacer = SafeFileReplacer()
        var written: [URL] = []
        var previous: [URL: Data] = [:]

        func rollback() -> RollbackReport {
            rollbackNewConfigFiles(written, previous: previous, rootURL: rootURL, removeRoot: false)
        }

        // Non-throwing by contract (see the doc comment above): the
        // failure and any rollback failures both reach the status.
        func fail(_ message: String, kind: StatusKind, rollbackReport: RollbackReport) {
            guard rollbackReport.isEmpty else {
                setStatusHandler("\(message); rollback: \(rollbackReport.failures.joined(separator: "; "))", kind)
                return
            }
            setStatusHandler(message, kind)
        }

        for (relativePath, contents) in files.sorted(by: { $0.key < $1.key }) {
            let url = rootURL.appendingPathComponent(relativePath).standardizedFileURL
            guard ConfigPath.isResolvedInside(url, root: rootURL) else {
                fail("Refusing to write outside the config folder: \(url.path)", kind: .warning, rollbackReport: rollback())
                return nil
            }

            if replacer.itemExists(at: url) {
                guard overwrite else {
                    fail("\(relativePath) already exists. Confirm to replace it.", kind: .warning, rollbackReport: rollback())
                    return nil
                }
                do {
                    // The bytes are kept before the write, so the undo of the
                    // creation can put the user's file back.
                    let data = try Data(contentsOf: replacer.resolvedFileURL(for: url))
                    previous[url] = data
                    // A file that is replaced is kept in the backup mirror
                    // first.
                    _ = try backupService.backup(fileURL: url, rootURL: rootURL)
                } catch {
                    fail("Could not back up \(relativePath): \(error.localizedDescription)", kind: .error, rollbackReport: rollback())
                    return nil
                }
            }

            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try replacer.writeAtomicallyPreservingSymlinks(contents, to: url)
            } catch {
                fail("Could not create \(relativePath): \(error.localizedDescription)", kind: .error, rollbackReport: rollback())
                return nil
            }
            written.append(url)
        }

        return NewConfigWrite(urls: written, previous: previous)
    }

    /// Puts the files of a refused creation back.
    ///
    /// A file that existed before gets its exact bytes back; a file the
    /// creation introduced is removed. This runs when the creation fails
    /// halfway, so the user's folder is exactly what it was.
    @discardableResult
    private func rollbackNewConfigFiles(
        _ urls: [URL],
        previous: [URL: Data],
        rootURL: URL,
        removeRoot: Bool
    ) -> RollbackReport {
        let replacer = SafeFileReplacer()
        var report = RollbackReport()
        for url in urls.reversed() {
            do {
                if let data = previous[url] {
                    try replacer.writeAtomicallyPreservingSymlinks(data, to: url)
                } else {
                    try FileManager.default.removeItem(at: url)
                }
            } catch {
                report.record(label: url.lastPathComponent, error: error)
            }
        }
        removeEmptyNewConfigFolders(urls, rootURL: rootURL, removeRoot: removeRoot)
        return report
    }

    /// Removes the folders a new config created, when they are empty.
    private func removeEmptyNewConfigFolders(_ urls: [URL], rootURL: URL, removeRoot: Bool) {
        var folders: Set<URL> = []
        for url in urls {
            var folder = url.deletingLastPathComponent()
            while ConfigPath.relativePath(of: folder, from: rootURL) != nil {
                folders.insert(folder)
                folder = folder.deletingLastPathComponent()
            }
        }
        for folder in folders.sorted(by: { $0.path.count > $1.path.count }) {
            // A folder that still holds something is not removed.
            try? FileManager.default.removeItem(at: folder)
        }

        if removeRoot {
            try? FileManager.default.removeItem(at: rootURL)
        }
    }

    /// Takes a new config back: the files and the entry of the library go.
    ///
    /// A file the creation replaced gets its exact previous bytes back; only
    /// a file the creation introduced is removed.
    private func undoNewConfig(
        config: ConfigWorkspace,
        files: [URL],
        previous: [URL: Data],
        rootURL: URL,
        removeRoot: Bool
    ) -> Bool {
        let report = rollbackNewConfigFiles(files, previous: previous, rootURL: rootURL, removeRoot: removeRoot)
        guard report.isEmpty else {
            setStatusHandler("Undo failed and part of the config was left on disk: \(report.failures.joined(separator: "; ")). The config stays in the library.", .error)
            return false
        }
        setConfigsHandler(configsProvider().filter { $0.id != config.id })
        saveConfigLibraryHandler()
        if selectedConfigIDProvider() == config.id, let first = configsProvider().first {
            // The history stays, so the creation can be done again.
            selectConfigHandler(first.id, true)
        }
        setStatusHandler("Removed the config \(config.name).", .success)
        return true
    }

    /// True when the file on disk is exactly the state an undo left: the
    /// previous bytes of a replaced file, or no file at all for a file the
    /// creation introduced. A dangling symlink counts as a file.
    private func diskMatchesStateAfterUndo(at url: URL, expected: Data?) -> Bool {
        if let expected {
            return (try? Data(contentsOf: url)) == expected
        }
        return !SafeFileReplacer().itemExists(at: url)
    }

    /// Creates a new config again after an undo.
    ///
    /// The undo put the previous files of a replaced config back, so the
    /// redo writes over them; a file the creation introduced is gone and is
    /// written anew. The redo only runs from that state: when a file on
    /// disk no longer matches what the undo left (a file the creation
    /// introduced exists again, or a replaced file holds other bytes),
    /// the redo refuses and changes nothing, so the next undo can never
    /// restore over or delete the file that appeared outside the app. The
    /// bytes the redo write captures are then the bytes the undo left,
    /// which are the bytes the original undo restores.
    private func redoNewConfig(
        config: ConfigWorkspace,
        files: [String: String],
        previous: [URL: Data],
        rootURL: URL
    ) -> Bool {
        for relativePath in files.keys.sorted() {
            let url = rootURL.appendingPathComponent(relativePath).standardizedFileURL
            guard diskMatchesStateAfterUndo(at: url, expected: previous[url]) else {
                setStatusHandler("Redo failed: \(relativePath) changed on disk.", .error)
                return false
            }
        }
        guard let write = writeNewConfigFiles(files, rootURL: rootURL, overwrite: true) else {
            return false
        }
        let written = write.urls
        if !configsProvider().contains(where: { $0.id == config.id }) {
            var updatedConfigs = configsProvider()
            updatedConfigs.append(config)
            setConfigsHandler(updatedConfigs)
            saveConfigLibraryHandler()
        }
        // The history stays, so the creation can be taken back again.
        selectConfigHandler(config.id, true)
        let isSelected = selectedConfigIDProvider() == config.id
        setStatusHandler(createdConfigMessage(config.name, fileCount: written.count, isSelected: isSelected), isSelected ? .success : .warning)
        return true
    }

    /// The message of a created config.
    private func createdConfigMessage(_ name: String, fileCount: Int, isSelected: Bool) -> String {
        let message = "Created the config \(name) with \(fileCount) files."
        guard !isSelected else { return message }
        return message + " It was not selected, because the current config has unsaved edits."
    }

    // MARK: - New item files

    /// Creates a new config file with the given contents.
    ///
    /// The file is written through the guarded write of the app, so a
    /// symlinked file keeps its link. The folder of the file is created when
    /// it does not exist yet, but only inside the config root. An existing
    /// file is never replaced without `overwrite`, and a replaced file is
    /// kept in the backup mirror first.
    ///
    /// The config is reloaded and the new file is selected, so the file
    /// shows up in the sidebar right away. The change is undoable: undoing
    /// it removes the new file, or puts the old text back when the file
    /// existed before.
    @discardableResult
    func createItemFile(contents: String, at url: URL, overwrite: Bool = false, undoTitle: String? = nil) -> Bool {
        guard isInsideConfigRootHandler(url) else {
            setStatusHandler("Refusing to write outside the config folder: \(url.path)", .warning)
            return false
        }

        let replacer = SafeFileReplacer()
        let existed = replacer.itemExists(at: url)
        if existed, !overwrite {
            setStatusHandler("\(url.lastPathComponent) already exists. Confirm to replace it.", .warning)
            return false
        }

        var previousBytes: Data?
        if existed {
            // The bytes of the file that is replaced are kept, so the undo
            // can put the file back exactly as it was. A file whose bytes
            // cannot be read is never replaced, because such a change
            // could never be undone.
            guard let bytes = try? Data(contentsOf: url) else {
                setStatusHandler("Could not read \(url.lastPathComponent), so it is not replaced.", .error)
                return false
            }
            previousBytes = bytes
            do {
                // A file that is replaced is kept in the backup mirror first.
                _ = try backupService.backup(fileURL: url, rootURL: configRootProvider())
            } catch {
                setStatusHandler("Could not back up \(url.lastPathComponent): \(error.localizedDescription)", .error)
                return false
            }
        }

        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try replacer.writeAtomicallyPreservingSymlinks(contents, to: url)
        } catch {
            setStatusHandler("Could not create \(url.lastPathComponent): \(error.localizedDescription)", .error)
            return false
        }

        reloadHandler([])
        if let created = filesProvider().first(where: { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }) {
            setSelectedFileIDHandler(created.id)
        }
        setStatusHandler("Created \(url.lastPathComponent).", .success)

        registerUndoHandler(UndoAction(
            title: undoTitle ?? "Create \(url.lastPathComponent)",
            // The creation and the loader line are two steps, so they are
            // never merged.
            coalescingKey: nil,
            undo: { [weak self] in
                self?.removeCreatedItemFile(at: url, contents: contents, previousBytes: previousBytes) ?? false
            },
            redo: { [weak self] in self?.writeItemFile(contents: contents, at: url, expectedAfterUndo: previousBytes) ?? false }
        ))
        return true
    }

    /// Removes a file the app created, when it still holds the text the app
    /// wrote. A file that existed before the creation is put back with its
    /// old bytes.
    ///
    /// The content of the file is read and compared first, so a file that
    /// changed on disk is refused before anything is changed.
    @discardableResult
    func removeCreatedItemFile(at url: URL, contents: String, previousBytes: Data? = nil) -> Bool {
        let current = try? Data(contentsOf: url)
        if let current {
            // The file is there, so it must still hold the text the app
            // wrote.
            guard let text = String(data: current, encoding: .utf8), text == contents else {
                setStatusHandler("Undo failed: \(url.lastPathComponent) changed on disk and was not removed.", .error)
                return false
            }
        }

        // The loader line of the item goes with the file.
        let key = url.standardizedFileURL.path
        if let record = loaderLineRecordProvider(key) {
            guard removeLoaderLineIfPresent(record) else { return false }
            setLoaderLineRecordHandler(key, nil)
        }

        guard current != nil else {
            // The file is gone already.
            reloadHandler([])
            return true
        }

        do {
            if let previousBytes {
                // The bytes of the file that was replaced are put back.
                try SafeFileReplacer().writeAtomicallyPreservingSymlinks(previousBytes, to: url)
            } else {
                try FileManager.default.removeItem(at: url)
            }
        } catch {
            setStatusHandler("Undo failed: \(error.localizedDescription)", .error)
            return false
        }

        reloadHandler([])
        setStatusHandler("Removed \(url.lastPathComponent).", .success)
        return true
    }

    /// Writes a loader line through the guarded path of the activation
    /// service, stores its record, and reloads the config.
    ///
    /// The callers keep their own guards and undo steps: `insertLoaderLine`
    /// refuses a loader with a source draft and registers the undo step,
    /// and `redoLoaderLine` refuses a loader that changed on disk and stays
    /// silent when the line is there already.
    private func addLoaderLine(_ line: String, into entrypointURL: URL, key: String, failurePrefix: String) -> LoaderLineRecord? {
        do {
            let change = try activationService.insertLoaderLine(line, into: entrypointURL, rootURL: configRootProvider())
            let record = LoaderLineRecord(change: change, line: line, rootURL: configRootProvider())
            setLoaderLineRecordHandler(key, record)
            reloadHandler([])
            setStatusHandler("Added the loader line to \(entrypointURL.lastPathComponent).", .success)
            return record
        } catch {
            setStatusHandler("\(failurePrefix): \(error.localizedDescription)", .error)
            return nil
        }
    }

    /// Adds a loader line to a loader file.
    ///
    /// The write goes through the guarded path of the activation service:
    /// the file is read again before the write, a backup is made, and a
    /// symlinked file keeps its link. The change is undoable, and the undo
    /// puts the loader file back byte for byte.
    ///
    /// A loader file with an unsaved source draft is refused, because the
    /// draft could never be saved after the loader changed.
    @discardableResult
    func insertLoaderLine(_ line: String, into entrypointURL: URL, forItemFile itemFileURL: URL? = nil) -> Bool {
        guard canMutateLoaderHandler(entrypointURL) else { return false }
        let key = (itemFileURL ?? entrypointURL).standardizedFileURL.path
        guard let record = addLoaderLine(line, into: entrypointURL, key: key, failurePrefix: "Could not add the loader line") else { return false }
        registerUndoHandler(UndoAction(
            title: "Add loader line in \(entrypointURL.lastPathComponent)",
            coalescingKey: nil,
            undo: { [weak self] in self?.undoLoaderLine(record, key: key) ?? false },
            redo: { [weak self] in self?.redoLoaderLine(record, key: key) ?? false }
        ))
        return true
    }

    /// Writes the file of a created item again, after an undo.
    ///
    /// The redo only runs from the state the undo left: no file, or the
    /// previous bytes of a replaced file. When the file on disk no longer
    /// matches that state, the redo refuses and changes nothing, so the
    /// next undo (which deletes the file, or puts the previous bytes
    /// back) can never remove or overwrite a file that appeared outside
    /// the app.
    private func writeItemFile(contents: String, at url: URL, expectedAfterUndo: Data?) -> Bool {
        guard isInsideConfigRootHandler(url) else { return false }
        guard diskMatchesStateAfterUndo(at: url, expected: expectedAfterUndo) else {
            setStatusHandler("Redo failed: \(url.lastPathComponent) changed on disk.", .error)
            return false
        }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try SafeFileReplacer().writeAtomicallyPreservingSymlinks(contents, to: url)
        } catch {
            setStatusHandler("Redo failed: \(error.localizedDescription)", .error)
            return false
        }
        reloadHandler([])
        setStatusHandler("Created \(url.lastPathComponent).", .success)
        return true
    }

    /// Takes the loader line of a created item away.
    private func undoLoaderLine(_ record: LoaderLineRecord, key: String) -> Bool {
        do {
            try activationService.restore([record.change], rootURL: record.rootURL)
        } catch {
            setStatusHandler("Undo failed: \(error.localizedDescription)", .error)
            return false
        }
        setLoaderLineRecordHandler(key, nil)
        reloadHandler([])
        setStatusHandler("Removed the loader line from \(record.change.entrypointURL.lastPathComponent).", .success)
        return true
    }

    /// Puts the loader line of a created item back.
    private func redoLoaderLine(_ record: LoaderLineRecord, key: String) -> Bool {
        let current = (try? String(contentsOf: record.change.entrypointURL, encoding: .utf8)) ?? ""
        if current == record.change.newContents {
            // The line is already there.
            return true
        }
        guard current == record.change.previousContents else {
            setStatusHandler("Redo failed: \(record.change.entrypointURL.lastPathComponent) changed on disk.", .error)
            return false
        }
        return addLoaderLine(record.line, into: record.change.entrypointURL, key: key, failurePrefix: "Redo failed") != nil
    }

    /// Removes the loader line of a created item, when it is still there.
    private func removeLoaderLineIfPresent(_ record: LoaderLineRecord) -> Bool {
        let current = (try? String(contentsOf: record.change.entrypointURL, encoding: .utf8)) ?? ""
        guard current != record.change.newContents else {
            do {
                try activationService.restore([record.change], rootURL: record.rootURL)
            } catch {
                setStatusHandler("Undo failed: \(error.localizedDescription)", .error)
                return false
            }
            return true
        }
        if current.contains(record.line) {
            // The loader file changed on disk, so the line cannot be taken
            // out without losing the other changes.
            setStatusHandler("Undo failed: \(record.change.entrypointURL.lastPathComponent) changed on disk.", .error)
            return false
        }
        // The line is gone already.
        return true
    }
}
