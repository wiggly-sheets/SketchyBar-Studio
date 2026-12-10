import Foundation

extension SketchyBarStore {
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
        guard liveUpdateMode != .never else {
            statusMessage = "The live bar update mode is 'Never', so the live bar is not changed."
            return
        }

        guard isLiveBarSourceLive else {
            statusMessage = liveBarBlockedReason ?? "The live bar cannot be pushed from this source."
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
        guard isLiveBarSourceLive else {
            statusMessage = liveBarBlockedReason ?? "The live bar cannot be pushed from this source."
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
        let plan = liveBarPlan(structuredOnly: request.structuredOnly)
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
        guard generation == liveBarPreviewGeneration else { return }
        if request.pushesItems, liveUpdateMode == .never {
            statusMessage = "The live bar update mode is 'Never', so the live bar is not changed."
            return
        }
        pendingLiveBarPush = PendingLiveBarPush(
            preview: preview,
            request: request,
            barChanges: barChanges,
            configName: liveBarSourceName,
            mode: liveUpdateMode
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
            guard liveUpdateMode == pending.mode else {
                statusMessage = "The live bar update mode changed, so the live bar is not changed."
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
        if request.pushesItems, liveUpdateMode == .never {
            statusMessage = "The live bar update mode is 'Never', so the live bar is not changed."
            return
        }
        liveBarPushIsRunning = true
        liveBarIsWorking = true
        let generation = liveBarPushGeneration
        let knownEpoch = liveBarKnownEpoch
        let plan = liveBarPlan(structuredOnly: request.structuredOnly)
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

    /// Takes over the result of a push.
    ///
    /// The result of a push that is not the newest one is dropped: a
    /// newer push is already on its way, so the values of the older one
    /// would be the wrong ones.
    private func finishLiveBarPush(_ outcome: LiveBarService.PushOutcome,
                                   generation: Int,
                                   knownEpoch: Int,
                                   request: LiveBarPushRequest) {
        liveBarPushIsRunning = false
        liveBarIsWorking = false
        if generation == liveBarPushGeneration, knownEpoch == liveBarKnownEpoch {
            if request.pushesItems {
                // The known values are the values of the items, so a push
                // of the settings of the bar does not throw them away.
                liveBarKnownValues = outcome.known
                // A push that changed nothing does not count: the user is
                // asked again before the next push.
                if outcome.pushedItems > 0 || outcome.pushedProperties > 0 {
                    hasPushedLiveBar = true
                }
            }
            liveBarHasSnapshot = liveBarSnapshotStore.exists
            liveBarMessage = outcome.message
            statusMessage = outcome.message
        }
        // A request that came in while the push was running goes now.
        startQueuedLiveBarPush()
    }

    /// Puts the live bar back to the state it had before the first push.
    func restoreLiveBar() {
        guard !liveBarPushIsRunning, !liveBarRestoreIsRunning else {
            statusMessage = "Wait for the live bar update that is running, then restore it."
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
        statusMessage = outcome.message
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
        guard liveUpdateMode == .whileEditing else { return }
        guard isSelectedConfigLive else { return }
        liveBarDebouncer.schedule { [weak self] in
            Task { @MainActor in
                self?.requestLiveBarPush(structuredOnly: true)
            }
        }
    }
}
