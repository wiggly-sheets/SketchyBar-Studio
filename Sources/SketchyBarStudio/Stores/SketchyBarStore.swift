import AppKit
import Combine
import Foundation

enum SourceDraftError: LocalizedError {
    case loaderHasSourceDraft(String)

    var errorDescription: String? {
        switch self {
        case let .loaderHasSourceDraft(name):
            return "Save or discard the source draft for \(name) before saving loader order changes."
        }
    }
}

/// One config file read from disk together with the values scanned from it.
struct ScannedConfigFile {
    let file: ConfigFile
    let contents: String?
    let loadError: String?
}

/// A loader line the app added, with the content of the loader file before
/// and after the change.
struct LoaderLineRecord {
    let change: ActivationChange
    /// The line as it was written into the loader file.
    let line: String
    /// The config root the line belongs to.
    ///
    /// The undo history can outlive a config switch, so a restore must use
    /// the root of the record and not the root of the config that is open
    /// now.
    let rootURL: URL
}

/// Where a value lives inside its file.
struct ValueLocation {
    let fileID: ConfigFile.ID
    let valueID: LuaEditableValue.ID
    let position: Int
}

@MainActor
final class SketchyBarStore: ObservableObject {
    @Published var configRoot: URL
    @Published var configs: [ConfigWorkspace] = []
    @Published var selectedConfigID: ConfigWorkspace.ID?
    @Published var files: [ConfigFile] = []
    @Published var selectedFileID: ConfigFile.ID? {
        didSet {
            if let selectedFileID {
                defaults.set(selectedFileID, forKey: "selectedFileID")
            } else {
                defaults.removeObject(forKey: "selectedFileID")
            }
        }
    }
    @Published var missingFiles: [ConfigFile] = []
    @Published var profiles: [ConfigProfile] = []
    /// The saved profiles of every config of the library.
    ///
    /// The profiles of a config live in the archive of that config, so the
    /// preview pane can offer the profile of another config too.
    @Published var libraryProfiles: [BarRenderProfile] = []
    @Published var profileName = ""
    @Published var newConfigName = ""
    @Published var newConfigPath = ""
    /// The status shown to the user. Written only through `setStatus`.
    @Published var status = Status(message: "", kind: .info)
    @Published var searchText = ""
    @Published var showModifiedOnly = false
    /// Presentation state, so the app menus open the same sheets and
    /// panes the toolbar buttons open.
    @Published var showsStore = false
    @Published var showsReachability = false
    @Published var showsDiagnostics = false
    @Published var showsDuplicates = false
    @Published var showsAddItemWizard = false
    /// Set by the Save command. The detail view answers by opening the
    /// save review, so the keyboard save never skips the review.
    @Published var saveReviewRequested = false
    /// Set by the Clone Item command (and the sidebar context menu) so the
    /// clone sheet opens from either place.
    @Published var cloneFile: ConfigFile?
    /// The file URL of the last tapped diagnostic row, so the Config menu
    /// can reveal it in Finder.
    @Published var selectedDiagnosticFileURL: URL?
    /// Bumped whenever first responder may have changed (window became
    /// key, editing began). The Undo/Redo commands read it so their
    /// enabled state and titles track the focused text editor.
    @Published var focusRevision = 0
    /// The item picked in the simulation preview, shared by the preview
    /// pane and the inspector panel on the split view.
    @Published var simSelectedAlias: String?
    @Published var simInspectorPresented = false
    /// Whether the code preview sits beside the controls. Persisted so
    /// the View menu and the editor header share one switch.
    @Published var showCodePreview = true {
        didSet { defaults.set(showCodePreview, forKey: "detail.showCodePreview") }
    }
    /// Whether the editor shows the file source instead of the controls.
    @Published var showSourceEditor = false {
        didSet { defaults.set(showSourceEditor, forKey: "detail.showSourceEditor") }
    }
    /// The simulation render state, owned here so the inspector panel
    /// reads the same item origins the preview pane draws.
    let barRenderState = BarRenderState()
    /// The pane the detail view shows.
    @Published var detailPaneMode: DetailPaneMode = .defaultMode
    /// The config or the profile the preview pane renders. Nil is the
    /// config the app has open.
    @Published var barRenderSource: BarRenderSource?
    /// The width of the display the bar is rendered for, in points. Nil is
    /// the width of the display of the machine.
    @Published var barRenderWidthOverride: Double?
    /// The id of the display the bar is rendered for. Nil is the display
    /// the app is on.
    @Published var barRenderDisplayID: String?
    @Published var appTheme: AppTheme {
        didSet { defaults.set(appTheme.rawValue, forKey: "appTheme") }
    }
    /// Whether the UI follows the system appearance or pins light/dark.
    @Published var appearanceMode: AppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: "appearanceMode") }
    }
    /// How the live bar of the user follows the edits of the app.
    ///
    /// The mode is a setting, so the user can go back to `Never` at any
    /// time. A fresh install starts with `Never`, so nothing of the app
    /// reaches the bar of the user until the user asks for it.
    @Published var liveUpdateMode: LiveUpdateMode {
        didSet {
            liveUpdateMode.save(in: defaults)
            if liveUpdateMode == .never {
                // The mode is off now, so a push that waits for the
                // confirmation of the user is dropped.
                liveBarPushCoordinator.cancelScheduledPush()
            }
        }
    }
    /// The push that waits for the confirmation of the user.
    /// Forwarded to LiveBarPushCoordinator, which owns the push state.
    var pendingLiveBarPush: PendingLiveBarPush? {
        get { liveBarPushCoordinator.pendingLiveBarPush }
        set { liveBarPushCoordinator.pendingLiveBarPush = newValue }
    }
    /// The message about the live bar, shown under the pane of the preview.
    var liveBarMessage: String {
        get { liveBarPushCoordinator.liveBarMessage }
        set { liveBarPushCoordinator.liveBarMessage = newValue }
    }
    /// True when a snapshot of the live bar is on disk, so the Restore can
    /// put the live bar back.
    var liveBarHasSnapshot: Bool {
        get { liveBarPushCoordinator.liveBarHasSnapshot }
        set { liveBarPushCoordinator.liveBarHasSnapshot = newValue }
    }
    /// True while a push or a restore of the live bar runs.
    var liveBarIsWorking: Bool {
        get { liveBarPushCoordinator.liveBarIsWorking }
        set { liveBarPushCoordinator.liveBarIsWorking = newValue }
    }

    /// Owns the document sessions, the value index and the undo stack.
    let draftSessions: DraftSessionController
    /// Owns the staged loader orders and the loader line records.
    let loaderOrderController = LoaderOrderController()
    /// Owns the push state of the live bar.
    let liveBarPushCoordinator: LiveBarPushCoordinator
    /// Owns the scan cache, the disk signatures and the reload generation.
    let configScanner = ConfigScanner()
    /// Owns cloning, config creation, item creation and loader lines.
    let itemCreationController = ItemCreationController()

    /// The files whose loader position differs from the saved loader order.
    var stagedChangedFileIDs: Set<ConfigFile.ID> {
        loaderOrderController.stagedChangedFileIDs
    }
    /// Bumped whenever the staged loader order changes, so the sidebar can
    /// rebuild its rows. Forwarded to LoaderOrderController.
    var stagedOrderRevision: Int {
        get { loaderOrderController.stagedOrderRevision }
        set { loaderOrderController.stagedOrderRevision = newValue }
    }
    /// Bumped whenever a raw source draft changes. Forwarded to
    /// DraftSessionController.
    var sourceDraftRevision: Int {
        get { draftSessions.sourceDraftRevision }
        set { draftSessions.sourceDraftRevision = newValue }
    }
    /// True while a restore of the live bar runs. Forwarded to
    /// LiveBarPushCoordinator.
    var liveBarRestoreIsRunning: Bool {
        get { liveBarPushCoordinator.liveBarRestoreIsRunning }
        set { liveBarPushCoordinator.liveBarRestoreIsRunning = newValue }
    }
    /// Kept so the status message can report a config library that could
    /// not be read.
    var libraryErrorMessage: String?
    /// Subscriptions that forward controller changes to the views that
    /// observe this store.
    private var controllerForwardingCancellables: Set<AnyCancellable> = []

    /// The defaults of the app, where the settings of the store are saved.
    private let defaults: UserDefaults

    let locator = SketchyBarConfigLocator()
    let luaScanner = LuaConfigScanner()
    let shellScanner = ShellConfigScanner()
    let activationService = ConfigActivationService()
    private let configLibraryService: ConfigLibraryService
    let configSwitchService: ConfigSwitchService
    let profileService = ProfileArchiveService()
    let backupService = ConfigBackupService()
    /// Writes a session's draft to disk with the store's scanners and backup.
    var sessionSaver: DocumentSessionSaver {
        DocumentSessionSaver(luaScanner: luaScanner, shellScanner: shellScanner, backupService: backupService)
    }
    /// The runner of the calls of the daemon of SketchyBar.
    ///
    /// A test injects a runner of its own, so a test never pushes to the
    /// daemon of the user.
    let liveBarRunner: LiveBarRunning
    /// The file of the snapshot of the live bar.
    ///
    /// A test injects a file of its own, so a test never writes the
    /// snapshot of the user.
    let liveBarSnapshotStore: LiveBarSnapshotStore

    /// `libraryURL` points the config library at another file, so a test
    /// never writes the library of the user. `defaults` holds the
    /// settings of the store, so a test never writes the settings of the
    /// user.
    /// `liveBarRunner` and `liveBarSnapshotStore` keep a test away from
    /// the daemon and from the snapshot of the user.
    /// `liveSketchyBarConfigURL` is the config the daemon of SketchyBar
    /// runs, so a test can name a config of its own as the live one.
    /// `liveBarDebounceInterval` is the wait before a debounced push, so
    /// a test can use a short interval instead of the interval of the app.
    init(
        configRoot initialConfigRoot: URL? = nil,
        undoStack: UndoStack? = nil,
        libraryURL: URL? = nil,
        defaults: UserDefaults = .standard,
        liveBarRunner: LiveBarRunning = SketchyBarRunner(),
        liveBarSnapshotStore: LiveBarSnapshotStore = LiveBarSnapshotStore(),
        liveSketchyBarConfigURL: URL? = nil,
        liveBarDebounceInterval: TimeInterval = LiveBarDebouncer.interval
    ) {
        self.configLibraryService = ConfigLibraryService(libraryURL: libraryURL)
        self.configSwitchService = ConfigSwitchService(liveSketchyBarConfigURL: liveSketchyBarConfigURL)
        self.draftSessions = DraftSessionController(undoStack: undoStack ?? UndoStack())
        self.defaults = defaults
        self.appTheme = Self.savedTheme(in: defaults)
        self.appearanceMode = Self.savedAppearanceMode(in: defaults)
        self.showCodePreview = defaults.object(forKey: "detail.showCodePreview") as? Bool ?? true
        self.showSourceEditor = defaults.bool(forKey: "detail.showSourceEditor")
        self.liveBarRunner = liveBarRunner
        self.liveBarSnapshotStore = liveBarSnapshotStore
        self.liveBarPushCoordinator = LiveBarPushCoordinator(
            liveBarDebouncer: LiveBarDebouncer(interval: liveBarDebounceInterval),
            liveBarRunner: liveBarRunner,
            liveBarSnapshotStore: liveBarSnapshotStore)
        self.liveUpdateMode = LiveUpdateMode.saved(in: defaults)
        if let initialConfigRoot {
            let config = ConfigWorkspace.make(name: initialConfigRoot.lastPathComponent, url: initialConfigRoot)
            configRoot = initialConfigRoot
            configs = [config]
            selectedConfigID = config.id
            newConfigPath = initialConfigRoot.path
            attachControllers()
            reload()
            return
        }

        let defaultRoot = locator.defaultConfigRoot
        var libraryError: String?
        var loadedConfigs: [ConfigWorkspace]
        do {
            loadedConfigs = try configLibraryService.load(defaultConfigRoot: defaultRoot)
        } catch {
            libraryError = error.localizedDescription
            loadedConfigs = [ConfigWorkspace(id: "default", name: "Default", path: defaultRoot.path, createdAt: .now)]
        }
        let savedConfigID = defaults.string(forKey: "selectedConfigID")
        var selected = loadedConfigs.first { $0.id == savedConfigID }
        if selected == nil, let savedRootPath = defaults.string(forKey: "configRoot") {
            let restoredURL = URL(fileURLWithPath: NSString(string: savedRootPath).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: restoredURL.path) {
                let restored = ConfigWorkspace.make(name: restoredURL.lastPathComponent, url: restoredURL)
                loadedConfigs.append(restored)
                selected = restored
            }
        }
        selected = selected ?? loadedConfigs.first
        configRoot = selected?.url ?? defaultRoot
        configs = loadedConfigs
        selectedConfigID = selected?.id
        newConfigPath = configRoot.path
        libraryErrorMessage = libraryError
        // The first scan runs in the background so the window opens right
        // away instead of waiting for the whole config to be read.
        status = Status(
            message: libraryError.map {
                "Loading config files... Config library could not be read: \($0)"
            } ?? "Loading config files...",
            kind: libraryError == nil ? .info : .error
        )
        attachControllers()
        reloadAsync()
    }

    var selectedConfig: ConfigWorkspace? {
        guard let selectedConfigID else { return configs.first }
        return configs.first { $0.id == selectedConfigID } ?? configs.first
    }

    var selectedFile: ConfigFile? {
        guard let selectedFileID else { return nil }
        return files.first { $0.id == selectedFileID } ?? missingFiles.first { $0.id == selectedFileID }
    }

    /// Restores the file that was selected when the app last quit, once
    /// the scan has found it. A file that is gone leaves the selection
    /// empty.
    func restoreSavedSelectionIfNeeded() {
        guard selectedFileID == nil,
              let savedID = defaults.string(forKey: "selectedFileID"),
              files.contains(where: { $0.id == savedID }) || missingFiles.contains(where: { $0.id == savedID })
        else { return }
        selectedFileID = savedID
    }

    /// True when any session (including files that vanished from disk) or a
    /// staged loader order still holds unsaved work.
    var hasUnsavedChanges: Bool {
        draftSessions.sessions.contains { $0.value.hasUnsavedChanges } || !loaderOrderController.stagedLoaderOrders.isEmpty
    }

    /// True when the loader order of the open config is staged and not on
    /// disk.
    var hasStagedLoaderOrder: Bool { !loaderOrderController.stagedLoaderOrders.isEmpty }

    var selectedHasLoadError: Bool {
        selectedFile.map { loadError(for: $0) != nil } ?? false
    }

    var unsavedFileCount: Int {
        var changed = stagedChangedFileIDs
        // The files that are missing from disk count too, so the save
        // buttons stay in step with the work that is still open.
        for file in files + missingFiles where draftSessions.sessions[file.id]?.hasUnsavedChanges == true {
            changed.insert(file.id)
        }
        return changed.count
    }

    /// True when an edit can be undone.
    var canUndo: Bool { draftSessions.undoStack.canUndo }

    /// True when an undone edit can be done again.
    var canRedo: Bool { draftSessions.undoStack.canRedo }

    /// The name of the edit the Undo menu item undoes.
    var undoTitle: String? { draftSessions.undoStack.undoTitle }

    /// The name of the edit the Redo menu item does again.
    var redoTitle: String? { draftSessions.undoStack.redoTitle }

    /// Undoes the newest edit. The edit itself reports why it was refused.
    func undo() {
        reportDeadStep(draftSessions.undoStack.undoEntries.last?.action)
        guard draftSessions.undoStack.undo() else { return }
        draftSessions.undoRevision &+= 1
    }

    /// Does the newest undone edit again.
    func redo() {
        reportDeadStep(draftSessions.undoStack.redoEntries.last?.action)
        guard draftSessions.undoStack.redo() else { return }
        draftSessions.undoRevision &+= 1
    }

    /// Tells the user that a step was dropped, because the value it
    /// belongs to is gone.
    private func reportDeadStep(_ action: UndoAction?) {
        guard let action, action.isDead() else { return }
        setStatus("The change cannot be undone any more, because the value it belongs to is gone. The step was dropped from the history.", kind: .warning)
    }

    var selectedHasUnsavedChanges: Bool {
        selectedFile.map { hasUnsavedChanges(fileID: $0.id) } ?? false
    }

    var selectedConfigProfileID: String { selectedConfig?.id ?? "default" }

    /// The current status message, for the views and the tests that read it.
    var statusMessage: String { status.message }

    /// How the current status message should be shown.
    var statusKind: StatusKind { status.kind }

    /// Sets the status. This is the one writer of `status` after init:
    /// the caller names the kind, because only the caller knows what
    /// the message means.
    func setStatus(_ message: String, kind: StatusKind) {
        status = Status(message: message, kind: kind)
    }

    /// Sets the status from a status value that was built where the
    /// outcome was known.
    func setStatus(_ newStatus: Status) {
        status = newStatus
    }

    var isSelectedConfigLive: Bool {
        guard let selectedConfig else { return false }
        return configSwitchService.isLive(config: selectedConfig)
    }

    var filesInPreviewOrder: [ConfigFile] {
        let orderIndexes = loaderOrderIndexes()
        return files.sorted { lhs, rhs in
            if let key = loaderKey(for: lhs), key == loaderKey(for: rhs), let indexes = orderIndexes[key] {
                let lhsIndex = indexes[lhs.id] ?? .max
                let rhsIndex = indexes[rhs.id] ?? .max
                if lhsIndex != rhsIndex { return lhsIndex < rhsIndex }
            }
            let lhsLine = lhs.activationReference?.lineNumber ?? .max
            let rhsLine = rhs.activationReference?.lineNumber ?? .max
            if lhsLine != rhsLine { return lhsLine < rhsLine }
            return lhs.displayName < rhs.displayName
        }
    }

    func hasUnsavedChanges(fileID: ConfigFile.ID) -> Bool {
        _ = sourceDraftRevision
        return draftSessions.sessions[fileID]?.hasUnsavedChanges == true || stagedChangedFileIDs.contains(fileID)
    }

    func unsavedChangeCount(fileID: ConfigFile.ID) -> Int {
        guard let session = draftSessions.sessions[fileID] else { return 0 }
        let structured = session.file.values.filter { $0.draftValue != $0.originalValue }.count
        let source = session.hasRawDraft ? 1 : 0
        let order = stagedChangedFileIDs.contains(fileID) ? 1 : 0
        return structured + source + order
    }

    func reload() {
        reload(preservingDraftsExcept: [])
    }

    /// Reloads the config in the background so the window stays responsive
    /// while the files are read and scanned.
    func reloadAsync() {
        let generation = configScanner.bumpReloadGeneration()
        let rootURL = configRoot
        let configURLs = locator.configFiles(in: rootURL)
        let scanner = configScanner
        Task.detached(priority: .userInitiated) { [weak self] in
            let scanned = scanner.scanConfig(rootURL: rootURL, configURLs: configURLs)
            await self?.applyIfCurrent(scanned, generation: generation)
        }
    }

    func updateConfigRoot(_ text: String) {
        let expanded = NSString(string: text).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        if let match = configs.first(where: { SketchyBarStore.isSameConfigFolder($0.url, url) }) {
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
            reload()
            return
        }
        // Sessions only exist for the current root, so switching configs
        // drops the drafts of the old root. Refuse while they are unsaved.
        if hasUnsavedChanges(in: configRoot) {
            setStatus("Save or discard your edits in \(selectedConfig?.name ?? configRoot.lastPathComponent) before switching configs.", kind: .warning)
            return
        }
        selectedConfigID = id
        configRoot = config.url
        newConfigPath = config.path
        // The preview follows the config the app has open, so the choice
        // of the picker starts over with the new config.
        barRenderSource = nil
        // The live bar belongs to the new config now, so the first push of
        // that config asks the user before it changes the bar.
        liveBarPushCoordinator.hasPushedLiveBar = false
        clearLiveBarKnownValues()
        defaults.set(id, forKey: "selectedConfigID")
        defaults.set(config.path, forKey: "configRoot")
        selectedFileID = nil
        draftSessions.sessions.removeAll()
        draftSessions.valueIndex.removeAll()
        configScanner.clearDiskSignatureCache()
        // Loader state belongs to the undo history, so it only goes with
        // the history: a switch that keeps the history keeps the staged
        // orders its undo steps still refer to.
        if !keepHistory {
            loaderOrderController.loaderLineRecords.removeAll()
            loaderOrderController.stagedLoaderOrders.removeAll()
        }
        // Live bar state of the old config must not survive. The queued
        // push goes too, and the generation bump makes the result of a
        // push that is still running stale, so its finish cannot start
        // the queued push of the old config.
        liveBarPushCoordinator.resetForConfigSwitch()
        // The steps belong to the old root, so they go with its drafts.
        if !keepHistory {
            draftSessions.undoStack.clear()
            draftSessions.undoRevision &+= 1
        }
        reload()
    }

    func addConfig(name: String, path: String, selectAfterAdd: Bool) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            setStatus("Give the config a name before adding it.", kind: .warning)
            return
        }
        let expanded = NSString(string: path).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        guard !expanded.isEmpty else {
            setStatus("Choose a config folder first.", kind: .warning)
            return
        }
        if let existing = configs.first(where: { SketchyBarStore.isSameConfigFolder($0.url, url) }) {
            if selectAfterAdd { selectConfig(existing.id) }
            return
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            setStatus("No config folder found at \(url.path).", kind: .warning)
            return
        }
        let config = ConfigWorkspace.make(name: trimmedName, url: url)
        configs.append(config)
        refreshLibraryProfiles()
        saveConfigLibrary()
        newConfigName = ""
        newConfigPath = url.path
        setStatus("Added config \(config.name).", kind: .success)
        if selectAfterAdd { selectConfig(config.id) }
    }

    func removeConfig(_ id: ConfigWorkspace.ID) {
        guard configs.count > 1 else {
            setStatus("Keep at least one config.", kind: .warning)
            return
        }
        guard let config = configs.first(where: { $0.id == id }) else { return }
        guard !hasUnsavedChanges(in: config.url) else {
            setStatus("Save or discard edits in \(config.name) before removing it from the library.", kind: .warning)
            return
        }
        let removedIndex = configs.firstIndex(where: { $0.id == id }) ?? configs.count
        let wasSelected = selectedConfigID == id
        let previousSource = barRenderSource
        configs.removeAll { $0.id == id }
        if case .config(let removedID) = barRenderSource, removedID == id {
            barRenderSource = nil
        }
        refreshLibraryProfiles()
        saveConfigLibrary()
        if wasSelected, let first = configs.first { selectConfig(first.id) }
        setStatus("Removed config \(config.name).", kind: .success)
        draftSessions.registerUndo(UndoAction(
            title: "Remove config \(config.name)",
            coalescingKey: nil,
            undo: { [weak self] in
                guard let self else { return false }
                configs.insert(config, at: min(removedIndex, configs.count))
                refreshLibraryProfiles()
                saveConfigLibrary()
                if wasSelected { selectConfig(id) }
                barRenderSource = previousSource
                setStatus("Restored config \(config.name).", kind: .success)
                return true
            },
            redo: { [weak self] in
                guard let self else { return false }
                // Mirror the initial removal: switching away from a config
                // with unsaved edits would be refused, and the redo must
                // fail before it mutates anything.
                guard !hasUnsavedChanges(in: config.url) else {
                    setStatus("Save or discard edits in \(config.name) before removing it from the library.", kind: .warning)
                    return false
                }
                configs.removeAll { $0.id == id }
                if case .config(let removedID) = barRenderSource, removedID == id {
                    barRenderSource = nil
                }
                refreshLibraryProfiles()
                saveConfigLibrary()
                if wasSelected, let first = configs.first { selectConfig(first.id) }
                setStatus("Removed config \(config.name).", kind: .success)
                return true
            },
            isDead: { [weak self] in self == nil }
        ))
    }

    func activateSelectedConfigAsLiveSymlink() {
        guard let selectedConfig else { return }
        do {
            try configSwitchService.activate(config: selectedConfig)
            liveBarPushCoordinator.hasPushedLiveBar = false
            clearLiveBarKnownValues()
            setStatus("Activated \(selectedConfig.name) as ~/.config/sketchybar symlink.", kind: .success)
            applySketchyBarReload()
        } catch {
            setStatus("Config switch failed: \(error.localizedDescription)", kind: .error)
        }
    }

    func revealSelectedFile() {
        guard let selectedFile else { return }
        NSWorkspace.shared.activateFileViewerSelecting([selectedFile.url])
    }

    func openSelectedFileExternally() {
        guard let selectedFile else { return }
        NSWorkspace.shared.open(selectedFile.url)
    }

    func applySketchyBarReload() {
        setStatus("Reloading SketchyBar...", kind: .info)
        let runner = liveBarRunner
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = SketchyBarStore.runSketchyBarReload(using: runner)
            await self?.finishSketchyBarReload(result)
        }
    }

    /// Takes over the result of a reload.
    ///
    /// The mode `On Apply` pushes the values of the preview after the
    /// reload: the reload rebuilds the items of the daemon, and the push
    /// sets the values of the preview on them. The push carries the
    /// structured values only, exactly as the mode `While Editing` does: a
    /// raw source draft is a whole file, and a half-typed file must not
    /// reach the live bar.
    private func finishSketchyBarReload(_ result: Status) {
        setStatus(result)
        // The reload rebuilds every item from the files on disk, so the
        // values of the last push are gone. The next push has to ask the
        // daemon again, or it would report "nothing changed" for exactly
        // the items the reload reset.
        clearLiveBarKnownValues()
        guard liveUpdateMode == .onApply else { return }
        requestLiveBarPush(structuredOnly: true)
    }

    /// True when the url is inside the config root of the store.
    ///
    /// Both the url and the root are fully resolved first (see
    /// `ConfigPath.isResolvedInside`), so a symlinked folder inside the
    /// root cannot be used to write outside of it. A symlinked root is
    /// fine: the resolved root is the real folder.
    func isInsideConfigRoot(_ url: URL) -> Bool {
        ConfigPath.isResolvedInside(url, root: configRoot)
    }

    /// True when the source is the config the app has open.
    func isOpen(_ source: BarRenderSource) -> Bool {
        if case .config(let id) = source { return id == selectedConfig?.id }
        return false
    }

    /// The warnings about a source the render cannot know itself.
    ///
    /// The render knows the files it reads, but not whether the app has
    /// the config open, so the pane has to say what the render cannot see.
    func barRenderWarnings(for source: BarRenderSource) -> [String] {
        switch source {
        case .config:
            guard isOpen(source) else {
                // A config that is not open is read from disk, so its files
                // come in the order of their names. A config that a Lua
                // interpreter resolves is rendered in the order of the
                // load, which is the order of the daemon, so the warning
                // is only for a config without a Lua entrypoint.
                guard !canBeResolvedWithLua(source) else { return [] }
                return ["This config is not open, so its items are rendered in file order and not in loader order."]
            }
            // A file that changed on disk cannot take the drafts of the
            // app any more, so the bar shows the file as it is on disk.
            return filesInPreviewOrder.compactMap { file in
                guard previewIssue(for: file) != nil else { return nil }
                return "\(file.displayName) changed on disk, so the bar shows the file as it is on disk and not the unsaved drafts."
            }
        case .profile:
            guard !canBeResolvedWithLua(source) else { return [] }
            return ["This profile is rendered in file order and not in loader order."]
        }
    }

    /// True when a Lua interpreter can resolve a source, so the items of
    /// the bar are rendered in the order of the load.
    func canBeResolvedWithLua(_ source: BarRenderSource) -> Bool {
        guard let root = barRenderRoot(for: source) else { return false }
        return LuaConfigRunner.entrypoint(in: root) != nil
    }

    /// True when the files of a source come in the order of their names.
    ///
    /// The files of the config the app has open come in the order of the
    /// loader, and the files of a config that is not open come in the
    /// order of their names.
    func barRenderFilesAreInFileOrder(for source: BarRenderSource) -> Bool {
        if isOpen(source) { return false }
        return true
    }

    /// A number that changes when the rendered source changes.
    ///
    /// The signature of the config the app has open follows the drafts, so
    /// every edit renders the bar again. The signature of a config that is
    /// not open follows the files on disk, so a file that changes on disk
    /// renders the bar again.
    func barRenderSignature(for source: BarRenderSource?) -> Int {
        guard let source else { return 0 }
        if isOpen(source) {
            return draftsSignature()
        }
        let now = Date()
        if let cached = configScanner.cachedDiskSignature(for: source.id, now: now) {
            return cached
        }
        let signature = diskSignature(for: source)
        configScanner.storeDiskSignature(signature, for: source.id, date: now)
        return signature
    }

    /// The signature of the drafts of the app.
    private func draftsSignature() -> Int {
        var hasher = Hasher()
        hasher.combine(sourceDraftRevision)
        for file in files {
            hasher.combine(file.id)
            for value in file.values {
                hasher.combine(value.draftValue)
            }
        }
        return hasher.finalize()
    }

    /// Runs `sketchybar --reload` through the runner of the live bar, so
    /// the call shares its timeout, its SIGKILL escalation and its pipe
    /// draining instead of a process of its own here.
    ///
    /// The status words are the ones the store showed before it delegated,
    /// now formatted from the kind of the failure: the timeout and exit
    /// code sentences word this call, and every other failure is shown
    /// after the `Could not run ...` prefix.
    nonisolated private static func runSketchyBarReload(using runner: LiveBarRunning) -> Status {
        let result = runner.run(LiveBarCommand(arguments: ["--reload"]))
        guard let failure = result.failureKind else { return Status(message: "SketchyBar reloaded.", kind: .success) }
        let message: String
        switch failure {
        case .binaryMissing:
            message = "Could not run sketchybar --reload: the SketchyBar binary was not found. Install SketchyBar with Homebrew, then try again."
        case .launchFailed(let reason):
            message = "Could not run sketchybar --reload: \(reason)"
        case .timedOut(let seconds):
            message = "sketchybar --reload did not finish within \(Int(seconds)) seconds and was stopped."
        case .exited(let code):
            message = "sketchybar --reload exited with code \(code)."
        case .daemon(let reason):
            message = "Could not run sketchybar --reload: \(reason)"
        case .undrained:
            message = "Could not run sketchybar --reload: the output of the call did not finish"
        }
        return Status(message: message, kind: .error)
    }

    /// Two paths point at the same folder when they resolve to the same
    /// physical location, so a symlinked config is not added twice. The
    /// paths are compared as strings because a resolved directory URL can
    /// carry a trailing slash.
    private static func isSameConfigFolder(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.resolvingSymlinksInPath().standardizedFileURL.path == rhs.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Checks every session, not only the files currently listed, so drafts
    /// in files that vanished from disk are counted too. Sessions only exist
    /// for the current config root.
    func hasUnsavedChanges(in rootURL: URL) -> Bool {
        // A staged loader order belongs to the open root, so it counts as
        // unsaved work of that root too. Without this, switching configs
        // would drop a reorder the user has not saved yet.
        if Self.isSameConfigFolder(rootURL, configRoot), !loaderOrderController.stagedLoaderOrders.isEmpty {
            return true
        }
        return draftSessions.sessions.contains { fileID, session in
            ConfigPath.relativePath(of: URL(fileURLWithPath: fileID), from: rootURL) != nil && session.hasUnsavedChanges
        }
    }

    func saveConfigLibrary() {
        do { try configLibraryService.save(configs) }
        catch { setStatus("Config library save failed: \(error.localizedDescription)", kind: .error) }
    }

    /// Wires the controllers to this store and forwards their changes
    /// to the views that observe the store. Called once per init path,
    /// after every stored property has its value and before the first
    /// reload, which already talks to the controllers.
    private func attachControllers() {
        // Narrow ports: each controller gets only the closures it
        // actually calls on the store, captured weakly so the store
        // -> controller -> closure -> store cycle cannot form.
        draftSessions.setStatusHandler = { [weak self] message, kind in self?.setStatus(message, kind: kind) }
        draftSessions.statusMessageProvider = { [weak self] in self?.statusMessage ?? "" }
        draftSessions.selectedFileProvider = { [weak self] in self?.selectedFile }
        draftSessions.selectFileHandler = { [weak self] fileID in self?.selectedFileID = fileID }
        draftSessions.bumpReloadGenerationHandler = { [weak self] in
            guard let self else { return }
            configScanner.bumpReloadGeneration()
        }
        draftSessions.scheduleLiveBarPushHandler = { [weak self] in self?.scheduleLiveBarPush() }
        draftSessions.applySketchyBarReloadHandler = { [weak self] in self?.applySketchyBarReload() }
        draftSessions.reloadHandler = { [weak self] ids in self?.reload(preservingDraftsExcept: ids) ?? [] }
        draftSessions.stagedLoaderOrdersProvider = { [weak self] in self?.loaderOrderController.stagedLoaderOrders ?? [:] }
        draftSessions.applyStagedLoaderOrderHandler = { [weak self] key in
            guard let self else { return }
            try loaderOrderController.applyStagedLoaderOrder(forKey: key)
        }
        draftSessions.discardStagedLoaderChangeHandler = { [weak self] fileID in self?.loaderOrderController.discardStagedLoaderChange(fileID: fileID) }
        draftSessions.restoreStagedOrderHandler = { [weak self] key, order in self?.loaderOrderController.setStagedOrder(order, forKey: key) }
        draftSessions.loaderKeyProvider = { [weak self] file in self?.loaderOrderController.loaderKey(for: file) }
        draftSessions.hasUnsavedChangesProvider = { [weak self] fileID in self?.hasUnsavedChanges(fileID: fileID) ?? false }
        draftSessions.filesProvider = { [weak self] in self?.files ?? [] }
        draftSessions.missingFilesProvider = { [weak self] in self?.missingFiles ?? [] }
        draftSessions.filesSinkHandler = { [weak self] files, missingFiles in
            guard let self else { return }
            self.files = files
            self.missingFiles = missingFiles
        }
        loaderOrderController.filesProvider = { [weak self] in self?.files ?? [] }
        loaderOrderController.sessionsProvider = { [weak self] in self?.draftSessions.sessions ?? [:] }
        loaderOrderController.filesInPreviewOrderProvider = { [weak self] in self?.filesInPreviewOrder ?? [] }
        loaderOrderController.setStatusHandler = { [weak self] message, kind in self?.setStatus(message, kind: kind) }
        loaderOrderController.registerUndoHandler = { [weak self] action in self?.draftSessions.registerUndo(action) }
        loaderOrderController.reloadHandler = { [weak self] ids in self?.reload(preservingDraftsExcept: ids) ?? [] }
        loaderOrderController.updateValueHandler = { [weak self] valueID, draftValue in self?.draftSessions.update(valueID: valueID, draftValue: draftValue) ?? false }
        liveBarPushCoordinator.liveUpdateModeProvider = { [weak self] in self?.liveUpdateMode ?? .never }
        liveBarPushCoordinator.setStatusHandler = { [weak self] message, kind in self?.setStatus(message, kind: kind) }
        liveBarPushCoordinator.isLiveBarSourceLiveProvider = { [weak self] in self?.isLiveBarSourceLive ?? false }
        liveBarPushCoordinator.liveBarBlockedReasonProvider = { [weak self] in self?.liveBarBlockedReason }
        liveBarPushCoordinator.liveBarSourceNameProvider = { [weak self] in self?.liveBarSourceName ?? "" }
        liveBarPushCoordinator.liveBarPlanProvider = { [weak self] structuredOnly in
            self?.liveBarPlan(structuredOnly: structuredOnly)
                ?? BarRenderPlan(defaults: [], bar: [], items: [], warnings: [])
        }
        liveBarPushCoordinator.isSelectedConfigLiveProvider = { [weak self] in self?.isSelectedConfigLive ?? false }
        itemCreationController.configRootProvider = { [weak self] in self?.configRoot ?? URL(fileURLWithPath: "/") }
        itemCreationController.sessionsProvider = { [weak self] in self?.draftSessions.sessions ?? [:] }
        itemCreationController.filesProvider = { [weak self] in self?.files ?? [] }
        itemCreationController.setStatusHandler = { [weak self] message, kind in self?.setStatus(message, kind: kind) }
        itemCreationController.statusMessageProvider = { [weak self] in self?.statusMessage ?? "" }
        itemCreationController.isInsideConfigRootHandler = { [weak self] url in self?.isInsideConfigRoot(url) ?? false }
        itemCreationController.canMutateLoaderHandler = { [weak self] url in self?.loaderOrderController.canMutateLoader(at: url) ?? false }
        itemCreationController.registerUndoHandler = { [weak self] action in self?.draftSessions.registerUndo(action) }
        itemCreationController.reloadHandler = { [weak self] ids in _ = self?.reload(preservingDraftsExcept: ids) }
        itemCreationController.configsProvider = { [weak self] in self?.configs ?? [] }
        itemCreationController.setConfigsHandler = { [weak self] configs in self?.configs = configs }
        itemCreationController.selectedConfigIDProvider = { [weak self] in self?.selectedConfigID }
        itemCreationController.setNewConfigPathHandler = { [weak self] path in self?.newConfigPath = path }
        itemCreationController.saveConfigLibraryHandler = { [weak self] in self?.saveConfigLibrary() }
        itemCreationController.selectConfigHandler = { [weak self] id, keepHistory in self?.selectConfig(id, keepHistory: keepHistory) }
        itemCreationController.setSelectedFileIDHandler = { [weak self] fileID in self?.selectedFileID = fileID }
        itemCreationController.loaderLineRecordProvider = { [weak self] key in self?.loaderOrderController.loaderLineRecords[key] }
        itemCreationController.setLoaderLineRecordHandler = { [weak self] key, record in
            guard let self else { return }
            loaderOrderController.loaderLineRecords[key] = record
        }
        forwardControllerChanges(draftSessions.objectWillChange)
        forwardControllerChanges(loaderOrderController.objectWillChange)
        forwardControllerChanges(liveBarPushCoordinator.objectWillChange)
    }

    /// Forwards one controller's changes to the views that observe
    /// this store. The one sink every controller shares.
    private func forwardControllerChanges(_ publisher: ObservableObjectPublisher) {
        publisher.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.objectWillChange.send() }
        }.store(in: &controllerForwardingCancellables)
    }

    private static func savedTheme(in defaults: UserDefaults) -> AppTheme {
        guard let rawValue = defaults.string(forKey: "appTheme"), let theme = AppTheme(rawValue: rawValue) else { return .nord }
        return theme
    }

    private static func savedAppearanceMode(in defaults: UserDefaults) -> AppearanceMode {
        guard let rawValue = defaults.string(forKey: "appearanceMode"), let mode = AppearanceMode(rawValue: rawValue) else { return .system }
        return mode
    }
}
