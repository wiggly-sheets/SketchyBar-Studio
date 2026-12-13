import Foundation

extension BarRendererService {
    /// Starts the timer that runs the scripts of the items again and again.
    ///
    /// The timer runs the scripts of the last request, so the values of the
    /// items stay fresh while the preview is in use. It stops itself when
    /// the requests stop: the pane of the preview cannot tell the service
    /// that it is hidden without a change in the views, so the timer waits
    /// for the idle timeout of the runner.
    func startLiveValuesTimer() {
        guard liveValuesTimer == nil else { return }

        let runner = self.runner
        let queue = DispatchQueue(label: "com.sketchybarstudio.preview.live-values")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.liveValuesInterval,
                       repeating: Self.liveValuesInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            // A tick that is already running is not started again, so the
            // timer does not pile up ticks when a script hangs.
            guard runner.claimTick() else { return }
            Task { await self.tickLiveValues() }
        }
        timer.resume()
        liveValuesTimer = timer
    }

    /// One tick of the timer: the routine of the items, the way the daemon
    /// runs it.
    ///
    /// The daemon runs the script of an item from its clock, with the
    /// routine of the item and nothing else (`src/bar_manager.c:554`). The
    /// counter of the item decides when its script runs, so the routine
    /// runs once per tick of the timer and not once per render.
    ///
    /// The tick builds a tree of its own, because the vendored core keeps
    /// one tree at a time and the render uses it. The counter of every item
    /// is kept between the trees, so the cadence of the daemon survives.
    private func tickLiveValues() {
        defer { runner.releaseTick() }

        guard !runner.isIdle else {
            stopLiveValuesTimer()
            return
        }
        guard let plan = livePlan, let display = liveDisplay else {
            stopLiveValuesTimer()
            return
        }

        // A config without a script has nothing to run: the tick skips it
        // instead of building a tree and a directory for nothing.
        guard plan.items.contains(where: { item in
            item.properties.contains { $0.key == "script" && !$0.value.isEmpty }
        }) else { return }

        autoreleasepool {
            let outcome = runner.runItems(of: plan,
                                          widthPoints: display.width,
                                          heightPoints: display.height)
            if !outcome.assignments.isEmpty {
                liveValuesRevision &+= 1
            }
        }
    }

    /// Stops the timer of the scripts of the items.
    private func stopLiveValuesTimer() {
        liveValuesTimer?.cancel()
        liveValuesTimer = nil
    }

    /// Stops the timer of the scripts of the items.
    ///
    /// The pane of the preview cannot tell the service that it is hidden
    /// without a change in the views, so the timer stops when the requests
    /// stop. A stage that may change the views calls this when the pane is
    /// hidden.
    func stopLiveValues() {
        stopLiveValuesTimer()
        livePlan = nil
        liveDisplay = nil
    }

    /// Marks the simulation as still on screen.
    ///
    /// The pane calls this while it polls the revision, so the timer of the
    /// scripts does not stop under a bar whose scripts have a slow cadence.
    func keepAlive() {
        runner.touch()
    }
}
