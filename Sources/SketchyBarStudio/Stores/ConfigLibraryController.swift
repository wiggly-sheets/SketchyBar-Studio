import Foundation

/// Owns the config library: the saved configs, the selected config and
/// its root, and the select/add/remove operations on them, with the
/// persistence of the library file.
///
/// Extracted from `SketchyBarStore` (round-19 decomposition). Behavior
/// is unchanged: the store forwards its former API here, and this
/// controller touches the store only through the narrow ports below,
/// injected by the store after creation (see
/// `SketchyBarStore.attachControllers`). The text of the new-config
/// form (`newConfigName`/`newConfigPath`) stays on the store, because
/// the settings view binds to it with `$store...`.
@MainActor
final class ConfigLibraryController: ObservableObject {
    // Ports to the store, injected by the store after creation. Each
    // closure is one narrow thing this controller needs; it never sees
    // the whole store.
    var setStatusHandler: (String, StatusKind) -> Void = { _, _ in }
    var hasUnsavedChangesInRootHandler: (URL) -> Bool = { _ in false }
    var registerUndoHandler: (UndoAction) -> Void = { _ in }
    var refreshLibraryProfilesHandler: () -> Void = {}
    var barRenderSourceProvider: () -> BarRenderSource? = { nil }
    var setBarRenderSourceHandler: (BarRenderSource?) -> Void = { _ in }
    var clearNewConfigNameHandler: () -> Void = {}
    var setNewConfigPathHandler: (String) -> Void = { _ in }
    var clearSelectedFileHandler: () -> Void = {}
    var resetLiveBarHasPushedHandler: () -> Void = {}
    var clearLiveBarKnownValuesHandler: () -> Void = {}
    var resetDraftSessionsHandler: () -> Void = {}
    var clearDiskSignatureCacheHandler: () -> Void = {}
    var resetLoaderStateHandler: () -> Void = {}
    var resetLiveBarForConfigSwitchHandler: () -> Void = {}
    var clearUndoHistoryHandler: () -> Void = {}
    var reloadHandler: () -> Void = {}

    private let libraryService: ConfigLibraryService
    private let defaults: UserDefaults

    /// The saved configs of the library.
    @Published private(set) var configs: [ConfigWorkspace]
    /// The folder of the config the app has open.
    @Published private(set) var configRoot: URL
    /// The entry of the library the app has open.
    @Published private(set) var selectedConfigID: ConfigWorkspace.ID?

    init(defaults: UserDefaults,
         configs: [ConfigWorkspace],
         selectedConfigID: ConfigWorkspace.ID?,
         configRoot: URL,
         libraryService: ConfigLibraryService) {
        self.defaults = defaults
        self.configs = configs
        self.selectedConfigID = selectedConfigID
        self.configRoot = configRoot
        self.libraryService = libraryService
    }

    var selectedConfig: ConfigWorkspace? {
        guard let selectedConfigID else { return configs.first }
        return configs.first { $0.id == selectedConfigID } ?? configs.first
    }

    func replaceConfigs(_ configs: [ConfigWorkspace]) {
        self.configs = configs
    }

    func setSelectedConfigID(_ id: ConfigWorkspace.ID?) {
        selectedConfigID = id
    }

    func setConfigRoot(_ url: URL) {
        configRoot = url
    }

    func saveConfigLibrary() {
        do { try libraryService.save(configs) }
        catch { setStatusHandler("Config library save failed: \(error.localizedDescription)", .error) }
    }

    func updateConfigRoot(_ text: String) {
        let expanded = NSString(string: text).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        if let match = configs.first(where: { Self.isSameConfigFolder($0.url, url) }) {
            selectConfig(match.id)
        } else {
            addConfig(name: url.lastPathComponent.isEmpty ? "Config" : url.lastPathComponent, path: url.path, selectAfterAdd: true)
        }
    }

    /// Selects a config.
    ///
    /// `keepHistory` leaves the undo steps of the store alone. The undo of
    /// a new config uses it, so moving away from that config does not take
    /// the history of the user with it.
    func selectConfig(_ id: ConfigWorkspace.ID, keepHistory: Bool = false) {
        guard let config = configs.first(where: { $0.id == id }) else { return }
        if id == selectedConfigID {
            // Same entry: keep the sessions and their drafts, just refresh.
            reloadHandler()
            return
        }
        // Sessions only exist for the current root, so switching configs
        // drops the drafts of the old root. Refuse while they are unsaved.
        if hasUnsavedChangesInRootHandler(configRoot) {
            setStatusHandler("Save or discard your edits in \(selectedConfig?.name ?? configRoot.lastPathComponent) before switching configs.", .warning)
            return
        }
        selectedConfigID = id
        configRoot = config.url
        setNewConfigPathHandler(config.path)
        // The preview follows the config the app has open, so the choice
        // of the picker starts over with the new config.
        setBarRenderSourceHandler(nil)
        // The live bar belongs to the new config now, so the first push of
        // that config asks the user before it changes the bar.
        resetLiveBarHasPushedHandler()
        clearLiveBarKnownValuesHandler()
        defaults.set(id, forKey: "selectedConfigID")
        defaults.set(config.path, forKey: "configRoot")
        clearSelectedFileHandler()
        resetDraftSessionsHandler()
        clearDiskSignatureCacheHandler()
        // Loader state belongs to the undo history, so it only goes with
        // the history: a switch that keeps the history keeps the staged
        // orders its undo steps still refer to.
        if !keepHistory {
            resetLoaderStateHandler()
        }
        // Live bar state of the old config must not survive. The queued
        // push goes too, and the generation bump makes the result of a
        // push that is still running stale, so its finish cannot start
        // the queued push of the old config.
        resetLiveBarForConfigSwitchHandler()
        // The steps belong to the old root, so they go with its drafts.
        if !keepHistory {
            clearUndoHistoryHandler()
        }
        reloadHandler()
    }

    func addConfig(name: String, path: String, selectAfterAdd: Bool) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            setStatusHandler("Give the config a name before adding it.", .warning)
            return
        }
        let expanded = NSString(string: path).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        guard !expanded.isEmpty else {
            setStatusHandler("Choose a config folder first.", .warning)
            return
        }
        if let existing = configs.first(where: { Self.isSameConfigFolder($0.url, url) }) {
            if selectAfterAdd { selectConfig(existing.id) }
            return
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            setStatusHandler("No config folder found at \(url.path).", .warning)
            return
        }
        let config = ConfigWorkspace.make(name: trimmedName, url: url)
        configs.append(config)
        refreshLibraryProfilesHandler()
        saveConfigLibrary()
        clearNewConfigNameHandler()
        setNewConfigPathHandler(url.path)
        setStatusHandler("Added config \(config.name).", .success)
        if selectAfterAdd { selectConfig(config.id) }
    }

    func removeConfig(_ id: ConfigWorkspace.ID) {
        guard configs.count > 1 else {
            setStatusHandler("Keep at least one config.", .warning)
            return
        }
        guard let config = configs.first(where: { $0.id == id }) else { return }
        guard !hasUnsavedChangesInRootHandler(config.url) else {
            setStatusHandler("Save or discard edits in \(config.name) before removing it from the library.", .warning)
            return
        }
        let removedIndex = configs.firstIndex(where: { $0.id == id }) ?? configs.count
        let wasSelected = selectedConfigID == id
        let previousSource = barRenderSourceProvider()
        configs.removeAll { $0.id == id }
        if case .config(let removedID) = barRenderSourceProvider(), removedID == id {
            setBarRenderSourceHandler(nil)
        }
        refreshLibraryProfilesHandler()
        saveConfigLibrary()
        if wasSelected, let first = configs.first { selectConfig(first.id) }
        setStatusHandler("Removed config \(config.name).", .success)
        registerUndoHandler(UndoAction(
            title: "Remove config \(config.name)",
            coalescingKey: nil,
            undo: { [weak self] in
                guard let self else { return false }
                // The same folder may have been re-added under a new id
                // while the undo step sat on the stack; restoring would
                // then duplicate the library entry.
                guard !configs.contains(where: { $0.id == id || Self.isSameConfigFolder($0.url, config.url) }) else {
                    setStatusHandler("A config for this folder is already in the library.", .warning)
                    return false
                }
                configs.insert(config, at: min(removedIndex, configs.count))
                refreshLibraryProfilesHandler()
                saveConfigLibrary()
                if wasSelected { selectConfig(id) }
                setBarRenderSourceHandler(previousSource)
                setStatusHandler("Restored config \(config.name).", .success)
                return true
            },
            redo: { [weak self] in
                guard let self else { return false }
                // Mirror the initial removal: switching away from a config
                // with unsaved edits would be refused, and the redo must
                // fail before it mutates anything.
                guard !hasUnsavedChangesInRootHandler(config.url) else {
                    setStatusHandler("Save or discard edits in \(config.name) before removing it from the library.", .warning)
                    return false
                }
                configs.removeAll { $0.id == id }
                if case .config(let removedID) = barRenderSourceProvider(), removedID == id {
                    setBarRenderSourceHandler(nil)
                }
                refreshLibraryProfilesHandler()
                saveConfigLibrary()
                if wasSelected, let first = configs.first { selectConfig(first.id) }
                setStatusHandler("Removed config \(config.name).", .success)
                return true
            },
            isDead: { [weak self] in self == nil }
        ))
    }

    /// Two paths point at the same folder when they resolve to the same
    /// physical location, so a symlinked config is not added twice. The
    /// paths are compared as strings because a resolved directory URL can
    /// carry a trailing slash.
    static func isSameConfigFolder(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.resolvingSymlinksInPath().standardizedFileURL.path == rhs.resolvingSymlinksInPath().standardizedFileURL.path
    }
}