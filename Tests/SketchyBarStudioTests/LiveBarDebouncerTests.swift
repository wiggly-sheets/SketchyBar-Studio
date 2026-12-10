import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the debounce of the push to the live bar.
final class LiveBarDebouncerTests: XCTestCase {

    // MARK: - The debounce

    /// Ten schedules that come at the same time run the push once.
    ///
    /// The test does not say anything about a run of changes that comes
    /// one change after the other: the throttle of the push is the thing
    /// that holds that case.
    func testTenSchedulesAtTheSameTimeRunThePushOnce() {
        let expectation = expectation(description: "the push runs once")
        expectation.expectedFulfillmentCount = 1
        expectation.assertForOverFulfill = true

        let counter = Counter()
        let debouncer = LiveBarDebouncer(interval: 0.001)
        for _ in 0..<10 {
            debouncer.schedule {
                counter.increment()
                expectation.fulfill()
            }
        }

        wait(for: [expectation], timeout: 5)
        // No run can follow: the one run consumed the pending action and
        // no schedule came after it.
        XCTAssertEqual(counter.value, 1)
    }

    /// The throttle runs the push while the user keeps typing.
    ///
    /// A change that comes in while the push waits does not push the wait
    /// away, so the push runs again after the interval.
    func testTheThrottleRunsThePushWhileTheUserKeepsTyping() {
        let expectation = expectation(description: "the push runs twice")
        expectation.expectedFulfillmentCount = 2
        expectation.assertForOverFulfill = false

        let counter = Counter()
        let debouncer = LiveBarDebouncer(interval: 0.05)
        // The user keeps typing: one schedule every 20 milliseconds, so
        // the typing spans more than one interval of the throttle.
        for step in 0..<8 {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.02 * Double(step)) {
                debouncer.schedule {
                    counter.increment()
                    expectation.fulfill()
                }
            }
        }

        wait(for: [expectation], timeout: 5)
        XCTAssertGreaterThanOrEqual(counter.value, 2)
    }

    /// The mode `While Editing` asks for a push after the debounce, and the
    /// mode `Never` asks for nothing.
    ///
    /// The test confirms the push and looks at what the daemon got, so a
    /// push that does nothing cannot pass the test.
    @MainActor
    func testTheModeWhileEditingPushesTheValueAndTheModeNeverDoesNot() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = try makeStore(defaults: defaults, runner: runner, liveBarDebounceInterval: 0.05)
        let valueID = try XCTUnwrap(store.files.first?.values.first { $0.keyPath == "label" }?.id)

        store.liveUpdateMode = .never
        store.update(valueID: valueID, draftValue: "changed once")
        // A push that must not happen is the one case that has to wait for
        // the window in which the app could have acted.
        try await settle("no push is prepared", for: 0.3) { store.pendingLiveBarPush == nil }
        XCTAssertNil(store.pendingLiveBarPush)
        XCTAssertTrue(runner.calls.isEmpty)

        store.liveUpdateMode = .whileEditing
        store.update(valueID: valueID, draftValue: "changed twice")
        try await waitUntil("the preview of the push is ready") { store.pendingLiveBarPush != nil }
        let pending = try XCTUnwrap(store.pendingLiveBarPush)
        XCTAssertGreaterThan(pending.preview.propertyCount, 0)

        store.confirmLiveBarPush()
        try await waitUntil("the daemon gets the value of the edit") {
            runner.calls.contains { $0.arguments.contains("label=changed twice") }
        }

        let call = try XCTUnwrap(runner.calls.first)
        XCTAssertEqual(call.arguments.first, "--set")
        XCTAssertEqual(call.arguments[1], "clock")
        XCTAssertTrue(call.arguments.contains("label=changed twice"),
                      "the daemon got \(call.arguments)")
    }
}
