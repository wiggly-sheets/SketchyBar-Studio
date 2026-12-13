import Foundation

/// Owns the staged loader orders, the loader lines the app added and
/// the revision the sidebar rebuilds on.
///
/// Extracted from `SketchyBarStore` (round-17 decomposition). Behavior
/// is unchanged: the store forwards its former API here.
@MainActor
final class LoaderOrderController: ObservableObject {
    // Ports to the store, injected by the store after creation (see
    // SketchyBarStore.attachControllers). Each closure is one narrow
    // thing this controller needs; it never sees the whole store.
    var filesProvider: () -> [ConfigFile] = { [] }
    var sessionsProvider: () -> [ConfigFile.ID: DocumentSession] = { [:] }
    var filesInPreviewOrderProvider: () -> [ConfigFile] = { [] }
    var setStatusHandler: (String, StatusKind) -> Void = { _, _ in }
    var registerUndoHandler: (UndoAction) -> Void = { _ in }
    var reloadHandler: (Set<ConfigFile.ID>) -> [String] = { _ in [] }
    var updateValueHandler: (LuaEditableValue.ID, String) -> Bool = { _, _ in false }
    /// The activation service, a stateless value type, so this
    /// controller owns its copy instead of borrowing the store's.
    let activationService = ConfigActivationService()

    /// The loader lines the app added, keyed by the file they load. Undoing
    /// the creation of that file takes the loader line with it.
    private(set) var loaderLineRecords: [String: LoaderLineRecord] = [:]
    /// The staged loader orders, keyed by the entrypoint path.
    @Published private(set) var stagedLoaderOrders: [String: [ConfigFile.ID]] = [:]
    /// Bumped whenever the staged loader order changes, so the sidebar can
    /// rebuild its rows.
    @Published var stagedOrderRevision = 0

    /// The files whose loader position differs from the saved loader order.
    var stagedChangedFileIDs: Set<ConfigFile.ID> {
        var changed: Set<ConfigFile.ID> = []
        for (key, staged) in stagedLoaderOrders {
            let base = baseLoaderOrder(forKey: key)
            for fileID in base where staged.firstIndex(of: fileID) != base.firstIndex(of: fileID) {
                changed.insert(fileID)
            }
        }
        return changed
    }

    /// Drops the loader state of the config that was open, on a config switch.
    func resetForConfigSwitch() {
        loaderLineRecords.removeAll()
        stagedLoaderOrders.removeAll()
    }

    /// Sets (or clears, when nil) the loader line record of a file.
    func setLoaderLineRecord(_ record: LoaderLineRecord?, forKey key: String) {
        loaderLineRecords[key] = record
    }

    @discardableResult
    func moveItem(fileID: ConfigFile.ID, direction: MoveDirection) -> Bool {
        guard let file = filesProvider().first(where: { $0.id == fileID }),
              let key = loaderKey(for: file),
              canMutateLoader(for: file) else { return false }
        var order = stagedLoaderOrders[key] ?? baseLoaderOrder(forKey: key)
        guard let index = order.firstIndex(of: fileID) else { return false }
        let targetIndex = direction == .up ? index - 1 : index + 1
        guard order.indices.contains(targetIndex) else { return false }
        let previous = stagedLoaderOrders[key]
        order.swapAt(index, targetIndex)
        let staged = order
        setStagedLoaderOrder(order, forKey: key)
        setStatusHandler("Staged \(file.displayName) \(direction == .up ? "earlier" : "later"). Save to update the loader.", .warning)
        registerUndoHandler(UndoAction(
            title: "Move \(file.displayName) \(direction == .up ? "earlier" : "later")",
            coalescingKey: "order:\(key):\(fileID)",
            undo: { [weak self] in self?.restoreStagedOrder(previous, forKey: key) ?? false },
            redo: { [weak self] in self?.restoreStagedOrder(staged, forKey: key) ?? false }
        ))
        return true
    }

    @discardableResult
    func moveItem(fileID: ConfigFile.ID, before targetFileID: ConfigFile.ID) -> Bool {
        moveItem(fileID: fileID, relativeTo: targetFileID, after: false)
    }

    @discardableResult
    func moveItem(fileID: ConfigFile.ID, after targetFileID: ConfigFile.ID) -> Bool {
        moveItem(fileID: fileID, relativeTo: targetFileID, after: true)
    }

    @discardableResult
    private func moveItem(fileID: ConfigFile.ID,
                          relativeTo targetFileID: ConfigFile.ID,
                          after: Bool) -> Bool {
        guard let file = filesProvider().first(where: { $0.id == fileID }),
              let targetFile = filesProvider().first(where: { $0.id == targetFileID }),
              file.id != targetFile.id else {
            setStatusHandler("That item cannot be moved here.", .warning)
            return false
        }
        guard canMutateLoader(for: file) else { return false }
        guard let key = loaderKey(for: file) else {
            setStatusHandler("\(file.displayName) is not loaded by an entrypoint, so it has no loader order.", .warning)
            return false
        }
        guard key == loaderKey(for: targetFile) else {
            setStatusHandler("Items loaded by different entrypoints cannot be reordered together.", .warning)
            return false
        }
        var order = stagedLoaderOrders[key] ?? baseLoaderOrder(forKey: key)
        guard let sourceIndex = order.firstIndex(of: fileID),
              order.contains(targetFileID) else {
            setStatusHandler("That item cannot be moved here.", .warning)
            return false
        }
        let previous = stagedLoaderOrders[key]
        order.remove(at: sourceIndex)
        guard let targetIndex = order.firstIndex(of: targetFileID) else {
            setStatusHandler("That item cannot be moved here.", .warning)
            return false
        }
        order.insert(fileID, at: after ? targetIndex + 1 : targetIndex)
        let staged = order
        setStagedLoaderOrder(order, forKey: key)
        setStatusHandler("Staged \(file.displayName) \(after ? "after" : "before") \(targetFile.displayName). Save to update the loader.", .warning)
        registerUndoHandler(UndoAction(
            title: "Move \(file.displayName) \(after ? "after" : "before") \(targetFile.displayName)",
            coalescingKey: "order:\(key):\(fileID)",
            undo: { [weak self] in self?.restoreStagedOrder(previous, forKey: key) ?? false },
            redo: { [weak self] in self?.restoreStagedOrder(staged, forKey: key) ?? false }
        ))
        return true
    }

    /// Puts a staged loader order back.
    @discardableResult
    private func restoreStagedOrder(_ order: [ConfigFile.ID]?, forKey key: String) -> Bool {
        setStagedOrder(order, forKey: key)
        return true
    }

    /// Sets the staged order of a loader (or clears it, when the order
    /// is nil) and bumps the revision the sidebar rebuilds on. The one
    /// mutator every writer of staged orders goes through, so the
    /// revision never has to be bumped by hand at a call site.
    func setStagedOrder(_ order: [ConfigFile.ID]?, forKey key: String) {
        if let order {
            stagedLoaderOrders[key] = order
        } else {
            stagedLoaderOrders.removeValue(forKey: key)
        }
        stagedOrderRevision &+= 1
    }

    /// Moves an item to another bar position and stages its loader order.
    ///
    /// The position is only changed when the order change is accepted, so a
    /// rejected move never leaves half of the edit behind. The order and the
    /// position are two drafts, so undo takes them back one after the other.
    @discardableResult
    func moveItem(fileID: ConfigFile.ID, before targetFileID: ConfigFile.ID?, to position: String) -> Bool {
        moveItem(fileID: fileID, relativeTo: targetFileID, after: false, to: position)
    }

    @discardableResult
    func moveItem(fileID: ConfigFile.ID, after targetFileID: ConfigFile.ID?, to position: String) -> Bool {
        moveItem(fileID: fileID, relativeTo: targetFileID, after: true, to: position)
    }

    private func moveItem(fileID: ConfigFile.ID,
                          relativeTo targetFileID: ConfigFile.ID?,
                          after: Bool,
                          to position: String) -> Bool {
        guard let file = filesProvider().first(where: { $0.id == fileID }) else {
            setStatusHandler("That item is no longer in the config.", .warning)
            return false
        }
        guard sessionsProvider()[fileID]?.hasRawDraft != true else {
            setStatusHandler("Save or revert the source draft before moving this item.", .warning)
            return false
        }
        // The position is resolved before the order is touched, so a file
        // whose position lives in its add command (a shell config) is
        // refused without staging half of the move.
        guard let positionValue = file.values.last(where: {
            SketchyBarValueRules.leaf(of: $0.keyPath) == "position"
        }) else {
            setStatusHandler("The position of \(file.displayName) is part of its add command. Edit the file source to change it.", .warning)
            return false
        }

        if let targetFileID {
            let reordered = after
                ? moveItem(fileID: fileID, after: targetFileID)
                : moveItem(fileID: fileID, before: targetFileID)
            if !reordered {
                guard let target = filesProvider().first(where: { $0.id == targetFileID }),
                      loaderKey(for: file) != loaderKey(for: target) else {
                    return false
                }
                // Items of different loaders cannot share an order, but a
                // move to another position still works: the item keeps its
                // loader and changes only its position.
            }
        }

        guard positionValue.draftValue != position || targetFileID == nil else { return true }
        return updateValueHandler(positionValue.id, position)
    }

    /// The position of every file in the loader order, with the staged
    /// changes applied. The sidebar uses it to show the staged order.
    func loaderRanks() -> [ConfigFile.ID: Int] {
        var ranks: [ConfigFile.ID: Int] = [:]
        for (index, file) in filesInPreviewOrderProvider().enumerated() {
            ranks[file.id] = index
        }
        return ranks
    }

    /// The staged position of a file inside its loader, when the order
    /// changed. The number is not written to disk until the file is saved.
    func stagedPosition(for file: ConfigFile) -> Int? {
        guard stagedChangedFileIDs.contains(file.id),
              let key = loaderKey(for: file),
              let order = stagedLoaderOrders[key],
              let index = order.firstIndex(of: file.id) else { return nil }
        return index + 1
    }

    func setActive(_ isActive: Bool, fileID: ConfigFile.ID) {
        guard let file = filesProvider().first(where: { $0.id == fileID }), canMutateLoader(for: file) else { return }
        do {
            let changes = try activationService.setActive(isActive, for: file)
            let warnings = reloadHandler([])
            let confirmation = isActive ? "Activated \(file.displayName)." : "Deactivated \(file.displayName)."
            setStatusHandler(warnings.isEmpty ? confirmation : confirmation + " " + warnings.joined(separator: " "), warnings.isEmpty ? .success : .warning)
            registerUndoHandler(UndoAction(
                title: isActive ? "Activate \(file.displayName)" : "Deactivate \(file.displayName)",
                // Two toggles are never merged: each one has its own
                // content to put back.
                coalescingKey: nil,
                undo: { [weak self] in self?.restoreActivation(changes, rootURL: file.rootURL) ?? false },
                redo: { [weak self] in self?.applyActivation(isActive, fileID: fileID) ?? false }
            ))
        } catch {
            setStatusHandler("Activation update failed: \(error.localizedDescription)", .error)
        }
    }

    /// Puts the loader content back after an activation change. The write
    /// goes through the same guards as the change itself, so a loader file
    /// that changed on disk is never overwritten.
    @discardableResult
    private func restoreActivation(_ changes: [ActivationChange], rootURL: URL) -> Bool {
        do {
            try activationService.restore(changes, rootURL: rootURL)
        } catch {
            setStatusHandler("Undo failed: \(error.localizedDescription)", .error)
            return false
        }
        reloadHandler([])
        return true
    }

    /// Toggles an item on or off again.
    @discardableResult
    private func applyActivation(_ isActive: Bool, fileID: ConfigFile.ID) -> Bool {
        guard let file = filesProvider().first(where: { $0.id == fileID }), canMutateLoader(for: file) else { return false }
        do {
            _ = try activationService.setActive(isActive, for: file)
        } catch {
            setStatusHandler("Redo failed: \(error.localizedDescription)", .error)
            return false
        }
        reloadHandler([])
        return true
    }

    func loaderKey(for file: ConfigFile) -> String? { file.activationReference?.entrypointURL.standardizedFileURL.path }

    func baseLoaderOrder(forKey key: String) -> [ConfigFile.ID] {
        filesProvider().filter { loaderKey(for: $0) == key }
            .sorted {
                let lhs = $0.activationReference?.lineNumber ?? .max
                let rhs = $1.activationReference?.lineNumber ?? .max
                return lhs == rhs ? $0.displayName < $1.displayName : lhs < rhs
            }
            .map(\.id)
    }

    /// The position of every file inside its loader, built once so the
    /// preview sort does not sort the loader again for every comparison.
    func loaderOrderIndexes() -> [String: [ConfigFile.ID: Int]] {
        var result: [String: [ConfigFile.ID: Int]] = [:]
        for key in Set(filesProvider().compactMap { loaderKey(for: $0) }) {
            let order = stagedLoaderOrders[key] ?? baseLoaderOrder(forKey: key)
            result[key] = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        }
        return result
    }

    private func setStagedLoaderOrder(_ order: [ConfigFile.ID], forKey key: String) {
        if order == baseLoaderOrder(forKey: key) { stagedLoaderOrders.removeValue(forKey: key) }
        else { stagedLoaderOrders[key] = order }
        stagedOrderRevision &+= 1
    }

    func discardStagedLoaderChange(fileID: ConfigFile.ID) {
        guard let file = filesProvider().first(where: { $0.id == fileID }), let key = loaderKey(for: file), var staged = stagedLoaderOrders[key] else { return }
        let base = baseLoaderOrder(forKey: key)
        guard let baseIndex = base.firstIndex(of: fileID), let stagedIndex = staged.firstIndex(of: fileID) else { return }
        staged.remove(at: stagedIndex)
        let preceding = base[..<baseIndex].reversed().first { staged.contains($0) }
        let following = base.dropFirst(baseIndex + 1).first { staged.contains($0) }
        if let preceding, let index = staged.firstIndex(of: preceding) { staged.insert(fileID, at: index + 1) }
        else if let following, let index = staged.firstIndex(of: following) { staged.insert(fileID, at: index) }
        else { staged.append(fileID) }
        setStagedLoaderOrder(staged, forKey: key)
    }

    func pruneStagedLoaderOrders() {
        var pruned: [String: [ConfigFile.ID]] = [:]
        for (key, staged) in stagedLoaderOrders {
            let base = baseLoaderOrder(forKey: key)
            let available = Set(base)
            var next = staged.filter { available.contains($0) }
            next.append(contentsOf: base.filter { !next.contains($0) })
            if next != base { pruned[key] = next }
        }
        stagedLoaderOrders = pruned
        stagedOrderRevision &+= 1
    }

    func applyStagedLoaderOrder(forKey key: String) throws {
        if session(forFileAt: URL(fileURLWithPath: key))?.hasRawDraft == true {
            throw SourceDraftError.loaderHasSourceDraft(URL(fileURLWithPath: key).lastPathComponent)
        }
        guard let desired = stagedLoaderOrders[key], desired.count > 1 else {
            stagedLoaderOrders.removeValue(forKey: key)
            return
        }
        let orderedFiles = desired.compactMap { id in filesProvider().first(where: { $0.id == id }) }
        try activationService.moveReferences(in: orderedFiles, to: desired)
        stagedLoaderOrders.removeValue(forKey: key)
    }

    func canMutateLoader(for file: ConfigFile) -> Bool {
        guard let entrypointURL = file.activationReference?.entrypointURL else { return true }
        return canMutateLoader(at: entrypointURL)
    }

    /// True when the loader file can be changed.
    ///
    /// A loader file with an unsaved source draft is refused, because the
    /// draft could never be saved after the loader changed.
    func canMutateLoader(at entrypointURL: URL) -> Bool {
        guard session(forFileAt: entrypointURL)?.hasRawDraft != true else {
            setStatusHandler("Save or discard the source draft for \(entrypointURL.lastPathComponent) before changing the loader.", .warning)
            return false
        }
        return true
    }

    /// The session of a file, found by its path.
    private func session(forFileAt url: URL) -> DocumentSession? {
        if let session = sessionsProvider()[url.path] { return session }
        let standardizedPath = url.standardizedFileURL.path
        if let session = sessionsProvider()[standardizedPath] { return session }
        // A session can be keyed by a different spelling of the same path.
        return sessionsProvider().first {
            URL(fileURLWithPath: $0.key).standardizedFileURL.path == standardizedPath
        }?.value
    }
}
