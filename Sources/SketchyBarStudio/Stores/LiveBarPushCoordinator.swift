import Foundation

/// Owns the debounced push of the previewed bar to the live bar: the
/// pending confirmation, the running flags, the generations that drop
/// stale results and the cache of the values the last push sent.
///
/// Extracted from `SketchyBarStore` (round-17 decomposition). Behavior is
/// unchanged: the store forwards its former API here, and the source and
/// plan plumbing of `SketchyBarStore+LiveBar.swift` stays on the store.
@MainActor
final class LiveBarPushCoordinator: ObservableObject {
    // Ports to the store, injected by the store after creation (see
    // SketchyBarStore.attachControllers). Each closure is one narrow
    // thing this coordinator needs; it never sees the whole store.
    var liveUpdateModeProvider: () -> LiveUpdateMode = { .never }
    var setStatusHandler: (String, StatusKind) -> Void = { _, _ in }
    var isLiveBarSourceLiveProvider: () -> Bool = { false }
    var liveBarBlockedReasonProvider: () -> String? = { nil }
    var liveBarSourceNameProvider: () -> String = { "" }
    var liveBarPlanProvider: (Bool) -> BarRenderPlan = { _ in
        BarRenderPlan(defaults: [], bar: [], items: [], warnings: [])
    }
    var isSelectedConfigLiveProvider: () -> Bool = { false }

    /// The push that waits for the confirmation of the user.
    @Published var pendingLiveBarPush: PendingLiveBarPush?
    /// The message about the live bar, shown under the pane of the preview.
    @Published var liveBarMessage: String = ""
    /// True when a snapshot of the live bar is on disk, so the Restore can
    /// put the live bar back.
    @Published var liveBarHasSnapshot: Bool = false
    /// True while a push or a restore of the live bar runs.
    @Published var liveBarIsWorking = false

    /// The timer of the debounced push of the live bar.
    let liveBarDebouncer: LiveBarDebouncer
    /// The runner of the calls of the daemon of SketchyBar.
    let liveBarRunner: LiveBarRunning
    /// The file of the snapshot of the live bar.
    let liveBarSnapshotStore: LiveBarSnapshotStore
    /// True when the app pushed the live bar already in this session.
    ///
    /// The first push of a session asks the user first, so the user sees
    /// what is about to change. A push that changed nothing does not
    /// count, so the user is asked again.
    private(set) var hasPushedLiveBar = false
    /// The number of the pushes of the session.
    var liveBarPushGeneration = 0
    /// The number of the previews of the session.
    var liveBarPreviewGeneration = 0
    /// How many previews finished, so a test can wait for a dropped
    /// older preview instead of watching a time window.
    var liveBarPreviewFinishCount = 0
    /// True while a push runs.
    var liveBarPushIsRunning = false
    /// True while a restore runs.
    var liveBarRestoreIsRunning = false
    /// The number of the restores of the session.
    var liveBarRestoreGeneration = 0
    /// The push that waits for the running push to end.
    var queuedLiveBarPush: LiveBarPushRequest?
    /// The values of the items of the last push.
    var liveBarKnownValues: [String: [String: String]] = [:]
    /// The number of the invalidations of the known values.
    var liveBarKnownEpoch = 0

    /// The next push asks the user again, like the first push of a session.
    func resetHasPushedLiveBar() {
        hasPushedLiveBar = false
    }

    init(liveBarDebouncer: LiveBarDebouncer, liveBarRunner: LiveBarRunning, liveBarSnapshotStore: LiveBarSnapshotStore) {
        self.liveBarDebouncer = liveBarDebouncer
        self.liveBarRunner = liveBarRunner
        self.liveBarSnapshotStore = liveBarSnapshotStore
        self.liveBarHasSnapshot = liveBarSnapshotStore.exists
    }

    /// Forgets the scheduled push and the push that waits for the user.
    func cancelScheduledPush() {
        liveBarDebouncer.cancel()
        pendingLiveBarPush = nil
    }

    /// Drops the push state of the config that was open on a config switch.
    ///
    /// The queued push goes too, and the generation bumps make the result
    /// of a push or preview or restore that is still running stale, so
    /// its finish cannot act for the old config.
    func resetForConfigSwitch() {
        liveBarDebouncer.cancel()
        queuedLiveBarPush = nil
        liveBarPushGeneration &+= 1
        pendingLiveBarPush = nil
        liveBarMessage = ""
        liveBarPreviewGeneration &+= 1
        liveBarRestoreGeneration &+= 1
    }

    /// Asks for a push of the previewed bar to the live bar.
    ///
    /// The first push of a session waits for the confirmation of the
    /// user: the dialog says how many items and how many properties of
    /// the preview change on the live bar.
    ///
    /// The push is allowed for the live config only. The values of
    /// another config would change the bar of the user without that
    /// config saying so.
    func requestLiveBarPush(structuredOnly: Bool) {
        guard liveUpdateModeProvider() != .never else {
            setStatusHandler("The live bar update mode is 'Never', so the live bar is not changed.", .warning)
            return
        }

        guard isLiveBarSourceLiveProvider() else {
            setStatusHandler(liveBarBlockedReasonProvider() ?? "The live bar cannot be pushed from this source.", .warning)
            return
        }

        if hasPushedLiveBar {
            performLiveBarPush(.items(structuredOnly: structuredOnly))
            return
        }

        prepareLiveBarPush(.items(structuredOnly: structuredOnly))
    }

    /// Asks for the settings of the bar to be pushed to the live bar.
    ///
    /// The settings of the bar change the bar the user looks at, so they
    /// are pushed only by this action and only after the user saw what
    /// changes: the dialog names the config and says every property with
    /// the value it has now and the value it gets.
    func requestLiveBarSettingsPush() {
        guard isLiveBarSourceLiveProvider() else {
            setStatusHandler(liveBarBlockedReasonProvider() ?? "The live bar cannot be pushed from this source.", .warning)
            return
        }

        prepareLiveBarPush(.barSettings)
    }

    /// Works out what the push would change and asks the user about it.
    ///
    /// Every request gets a number, and the preview of a request that is
    /// not the newest one is dropped: a preview that is slower than the
    /// next one must not show the older values of the user.
    private func prepareLiveBarPush(_ request: LiveBarPushRequest) {
        let plan = liveBarPlanProvider(request.structuredOnly)
        let runner = liveBarRunner
        liveBarPreviewGeneration &+= 1
        let generation = liveBarPreviewGeneration
        Task.detached(priority: .userInitiated) { [weak self] in
            switch request {
            case .items:
                let preview = LiveBarService.preview(of: plan, runner: runner)
                await self?.finishLiveBarPreview(preview,
                                                 request: request,
                                                 generation: generation)
            case .barSettings:
                let changes = LiveBarService.barChanges(of: plan, runner: runner)
                await self?.finishLiveBarPreview(LiveBarPushPreview(itemCount: 0,
                                                                     propertyCount: 0,
                                                                     barPropertyCount: changes.count),
                                                  request: request,
                                                  barChanges: changes,
                                                  generation: generation)
            }
        }
    }

    /// Takes over the preview of a push and asks the user about it.
    ///
    /// A preview that is not the newest one is dropped, so the dialog
    /// shows the newest values of the user.
    ///
    /// The values of the items follow the mode of the live bar, so a
    /// preview that was prepared while the mode was on is dropped when
    /// the mode is off now.
    private func finishLiveBarPreview(_ preview: LiveBarPushPreview,
                                      request: LiveBarPushRequest,
                                      barChanges: [LiveBarPropertyChange] = [],
                                      generation: Int) {
        liveBarPreviewFinishCount += 1
        guard generation == liveBarPreviewGeneration else { return }
        if request.pushesItems, liveUpdateModeProvider() == .never {
            setStatusHandler("The live bar update mode is 'Never', so the live bar is not changed.", .warning)
            return
        }
        pendingLiveBarPush = PendingLiveBarPush(
            preview: preview,
            request: request,
            barChanges: barChanges,
            configName: liveBarSourceNameProvider(),
            mode: liveUpdateModeProvider()
        )
    }

    /// Pushes the previewed bar to the live bar, after the user said yes.
    ///
    /// The push runs the way the request says: a push of the settings of
    /// the bar stays a push of the settings of the bar, also when it
    /// changes nothing.
    ///
    /// The values of the items follow the mode of the live bar: a mode
    /// that is off now, or a mode that is not the one the push was
    /// prepared in, stops the push.
    func confirmLiveBarPush() {
        guard let pending = pendingLiveBarPush else { return }
        pendingLiveBarPush = nil
        if pending.request.pushesItems {
            // The mode cannot be Never here: a mode of Never drops the
            // pending push, and a preview of the items is refused in it.
            guard liveUpdateModeProvider() == pending.mode else {
                setStatusHandler("The live bar update mode changed, so the live bar is not changed.", .warning)
                return
            }
        }
        performLiveBarPush(pending.request)
    }

    /// Drops the push the user was asked about.
    func cancelLiveBarPush() {
        pendingLiveBarPush = nil
    }

    /// Pushes the values of the preview to the live bar.
    ///
    /// Only one push runs at a time. A request that comes in while a push
    /// runs waits for it and replaces the request that waits, so the
    /// newest values of the user reach the live bar and not the values of
    /// an older push.
    private func performLiveBarPush(_ request: LiveBarPushRequest) {
        liveBarPushGeneration &+= 1
        // A preview that is still running is older than this push, so it
        // must not ask the user about the older values.
        liveBarPreviewGeneration &+= 1
        queuedLiveBarPush = request
        startQueuedLiveBarPush()
    }

    /// Starts the push that waits, when no push runs.
    ///
    /// A push of the values of the items follows the mode of the live
    /// bar, so a push that waits while the mode is turned off does not
    /// run.
    private func startQueuedLiveBarPush() {
        guard !liveBarPushIsRunning, !liveBarRestoreIsRunning, let request = queuedLiveBarPush else { return }
        queuedLiveBarPush = nil
        if request.pushesItems, liveUpdateModeProvider() == .never {
            setStatusHandler("The live bar update mode is 'Never', so the live bar is not changed.", .warning)
            return
        }
        liveBarPushIsRunning = true
        liveBarIsWorking = true
        let generation = liveBarPushGeneration
        let knownEpoch = liveBarKnownEpoch
        let plan = liveBarPlanProvider(request.structuredOnly)
        let known = liveBarKnownValues
        let runner = liveBarRunner
        let snapshotStore = liveBarSnapshotStore
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome: LiveBarService.PushOutcome
            switch request {
            case .items:
                outcome = LiveBarService.push(plan: plan,
                                              snapshotStore: snapshotStore,
                                              runner: runner,
                                              known: known)
            case .barSettings:
                outcome = LiveBarService.pushBarSettings(plan: plan,
                                                         snapshotStore: snapshotStore,
                                                         runner: runner)
            }
            await self?.finishLiveBarPush(outcome,
                                          generation: generation,
                                          knownEpoch: knownEpoch,
                                          request: request)
        }
    }

    /// The kind of a push result: a failure is an error, a push that
    /// left something out is a warning, and a clean push is a success.
    private func kind(for outcome: LiveBarService.PushOutcome) -> StatusKind {
        if !outcome.failures.isEmpty || outcome.daemonIsMissing { return .error }
        return outcome.notes.isEmpty ? .success : .warning
    }

    /// The kind of a restore result: nothing to put back is info, a
    /// failure that put nothing back is an error, and a restore that
    /// left something out is a warning.
    private func kind(for outcome: LiveBarService.RestoreOutcome) -> StatusKind {
        guard outcome.hasSnapshot else { return .info }
        if outcome.daemonIsMissing { return .error }
        if outcome.failures.isEmpty { return .success }
        return outcome.restoredProperties == 0 ? .error : .warning
    }

    /// Takes over the result of a push.
    ///
    /// The result of a push that is not the newest one is dropped: a
    /// newer push is already on its way, so the values of the older one
    /// would be the wrong ones. The known values of the older push are
    /// the exception: the push did run against the daemon, so they
    /// describe the live bar, and the queued push must compare its
    /// plan against them.
    private func finishLiveBarPush(_ outcome: LiveBarService.PushOutcome,
                                   generation: Int,
                                   knownEpoch: Int,
                                   request: LiveBarPushRequest) {
        liveBarPushIsRunning = false
        liveBarIsWorking = false
        // The push ran against the daemon, so its known values describe
        // the live bar now, also when a request that queued behind it
        // made this outcome stale. They are adopted whenever the epoch
        // still matches: a config switch or a reload clears the known
        // values and bumps the epoch, so a stale outcome cannot put the
        // values of the old config back. Dropping them would let the
        // queued push compare its plan with the values from before this
        // push and skip the change that brings the live bar back.
        // A push of the settings of the bar carries no known values, so
        // it must not throw the values of the items away.
        if knownEpoch == liveBarKnownEpoch, request.pushesItems {
            liveBarKnownValues = outcome.known
        }
        if generation == liveBarPushGeneration, knownEpoch == liveBarKnownEpoch {
            if request.pushesItems {
                // A push that changed nothing does not count: the user is
                // asked again before the next push.
                if outcome.pushedItems > 0 || outcome.pushedProperties > 0 {
                    hasPushedLiveBar = true
                }
            }
            liveBarHasSnapshot = liveBarSnapshotStore.exists
            liveBarMessage = outcome.message
            setStatusHandler(outcome.message, kind(for: outcome))
        }
        // A request that came in while the push was running goes now.
        startQueuedLiveBarPush()
    }

    /// Puts the live bar back to the state it had before the first push.
    func restoreLiveBar() {
        guard !liveBarPushIsRunning, !liveBarRestoreIsRunning else {
            setStatusHandler("Wait for the live bar update that is running, then restore it.", .warning)
            return
        }
        liveBarRestoreIsRunning = true
        liveBarIsWorking = true
        liveBarRestoreGeneration &+= 1
        let generation = liveBarRestoreGeneration
        let runner = liveBarRunner
        let snapshotStore = liveBarSnapshotStore
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = LiveBarService.restore(snapshotStore: snapshotStore, runner: runner)
            await self?.finishLiveBarRestore(outcome, generation: generation)
        }
    }

    /// Takes over the result of a restore.
    ///
    /// The flags are cleared before the generation is checked: a config
    /// switch bumps the generation of a restore that is still running,
    /// and its finish must not leave the store busy forever. The outcome
    /// of a restore that is not the newest one is dropped: the new config
    /// has its own live bar state.
    private func finishLiveBarRestore(_ outcome: LiveBarService.RestoreOutcome, generation: Int) {
        liveBarRestoreIsRunning = false
        liveBarIsWorking = false
        // A push that waited for the restore goes now, also when the
        // outcome is stale: the queued request was made for the new config.
        defer { startQueuedLiveBarPush() }
        guard generation == liveBarRestoreGeneration else { return }
        // The live bar has the old values again, so the values of the last
        // push are dropped: the next push asks the daemon again. The first
        // push after a restore asks the user again, like the first push of
        // a session.
        clearLiveBarKnownValues()
        hasPushedLiveBar = false
        liveBarHasSnapshot = liveBarSnapshotStore.exists
        liveBarMessage = outcome.message
        setStatusHandler(outcome.message, kind(for: outcome))
    }

    func clearLiveBarKnownValues() {
        liveBarKnownValues = [:]
        liveBarKnownEpoch &+= 1
    }

    /// Schedules a push of the previewed bar to the live bar.
    ///
    /// The push waits for the debounce, so a run of changes is one push
    /// and not one push per keystroke. A raw source draft is never pushed:
    /// the source of a file is a whole file, and a half-typed file must
    /// not reach the live bar. The mode `While Editing` pushes the
    /// structured values only.
    func scheduleLiveBarPush() {
        guard liveUpdateModeProvider() == .whileEditing else { return }
        guard isSelectedConfigLiveProvider() else { return }
        guard isLiveBarSourceLiveProvider() else { return }
        liveBarDebouncer.schedule { [weak self] in
            Task { @MainActor in
                self?.requestLiveBarPush(structuredOnly: true)
            }
        }
    }
}
