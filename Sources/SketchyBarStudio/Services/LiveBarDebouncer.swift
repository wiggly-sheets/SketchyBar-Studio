import Foundation

/// The throttle of the live push.
///
/// The push waits for the interval, so a run of changes is one push and
/// not one push per keystroke. The throttle also runs while the user
/// keeps typing: a change that comes in while the push waits does not
/// push the wait away, so the bar follows the edits of the user while
/// the user writes.
final class LiveBarDebouncer {
    /// The time between two pushes.
    static let interval: TimeInterval = 0.6

    /// Runs an action after a delay.
    ///
    /// The clock is a closure, so a test can pass a millisecond clock
    /// and does not wait for the interval of the app.
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    /// The scheduler of the app: the action runs after the delay.
    static let defaultScheduler: Scheduler = { delay, action in
        DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: action)
    }

    /// The time between two pushes of this debouncer.
    private let interval: TimeInterval
    /// How a waiting run is started.
    private let scheduler: Scheduler

    private let queue = DispatchQueue(label: "com.sketchybarstudio.live-bar.debounce")
    /// The action that runs at the next run.
    private var pending: (() -> Void)?
    /// True while a run waits for its delay.
    private var awaitingRun = false
    /// Bumped by `cancel()`, so a run the scheduler already started
    /// finds its number stale and does nothing. The bump happens on the
    /// caller's thread, so a run block the scheduler enqueued before
    /// `cancel()` still sees the stale number when it runs.
    private var generation = 0
    /// Guards `generation`: `schedule()` and `cancel()` touch it on the
    /// caller's thread, the run block reads it on `queue`.
    private let generationLock = NSLock()

    private var currentGeneration: Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return generation
    }

    /// The moment of the last run.
    private var lastRun: TimeInterval = 0

    /// A debouncer with the clock of the app, or with the clock of a test.
    init(interval: TimeInterval = LiveBarDebouncer.interval,
         scheduler: @escaping Scheduler = LiveBarDebouncer.defaultScheduler) {
        self.interval = interval
        self.scheduler = scheduler
    }

    /// Schedules the action and forgets the one before it.
    func schedule(_ action: @escaping () -> Void) {
        let scheduledGeneration = currentGeneration
        queue.async { [weak self] in
            guard let self else { return }
            guard scheduledGeneration == self.currentGeneration else { return }
            self.pending = action
            self.arm(generation: scheduledGeneration)
        }
    }

    /// Forgets the scheduled action.
    func cancel() {
        generationLock.lock()
        generation += 1
        generationLock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            awaitingRun = false
            self.pending = nil
        }
    }

    /// Makes sure a run waits for the action.
    ///
    /// A run that waits is not pushed away by a later action, so the
    /// action runs at most once per interval.
    private func arm(generation: Int) {
        guard !awaitingRun else { return }
        awaitingRun = true
        let nanoseconds = UInt64(interval * 1_000_000_000)
        var delay = nanoseconds
        if lastRun > 0 {
            let now = DispatchTime.now().uptimeNanoseconds
            let since = now - UInt64(lastRun * 1_000_000_000)
            delay = since >= nanoseconds ? 0 : nanoseconds - since
        }
        scheduler(Double(delay) / 1_000_000_000) { [weak self] in
            self?.queue.async { [weak self] in
                guard let self else { return }
                guard generation == self.currentGeneration, self.awaitingRun else { return }
                self.run()
            }
        }
    }

    /// Runs the action that waits.
    private func run() {
        awaitingRun = false
        lastRun = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        let action = pending
        pending = nil
        action?()
        // A change that came in while the action ran waits for the next
        // run.
        if pending != nil { arm(generation: currentGeneration) }
    }
}
