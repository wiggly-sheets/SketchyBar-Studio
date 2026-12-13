import Foundation
@testable import SketchyBarStudio
import XCTest

/// The test of the push and the restore against the real daemon.
final class LiveBarLiveDaemonTests: XCTestCase {

    // MARK: - The daemon of the machine

    /// The push changes the live bar and the restore puts it back.
    ///
    /// The test writes the user's real bar, so it runs only on explicit
    /// opt-in (SKETCHYBAR_LIVE_DAEMON_TESTS=1); a normal run never
    /// touches the bar. With the opt-in it also needs a running daemon:
    /// it is skipped when the daemon does not answer, and it never fails
    /// the build because of that.
    func testThePushAndTheRestorePutTheLiveBarBack() throws {
        guard ProcessInfo.processInfo.environment["SKETCHYBAR_LIVE_DAEMON_TESTS"] == "1" else {
            throw XCTSkip("set SKETCHYBAR_LIVE_DAEMON_TESTS=1 to run against the live bar")
        }

        let runner = SketchyBarRunner()
        guard runner.daemonIsRunning() else {
            throw XCTSkip("the daemon of SketchyBar is not running")
        }

        let alias = try XCTUnwrap(firstLiveBarItemName())
        let live = try XCTUnwrap(runner.liveValues(of: alias))
        let padding = try XCTUnwrap(live["label.padding_left"])
        let changed = (Int(padding) ?? 0) + 1

        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: alias, properties: [
                    BarRenderProperty(key: "label.padding_left", value: String(changed))
                ])
            ],
            warnings: []
        )

        // Restore even when an assertion or unwrap below throws, so a
        // failed test never leaves the live bar changed.
        var restored = false
        defer {
            if !restored {
                _ = LiveBarService.restore(snapshotStore: store, runner: runner)
            }
        }

        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertTrue(outcome.failures.isEmpty, "\(outcome.failures)")
        XCTAssertEqual(outcome.pushedItems, 1)
        XCTAssertEqual(runner.liveValues(of: alias)?["label.padding_left"], String(changed))

        let restore = LiveBarService.restore(snapshotStore: store, runner: runner)
        restored = true
        XCTAssertTrue(restore.failures.isEmpty, "\(restore.failures)")
        XCTAssertEqual(runner.liveValues(of: alias)?["label.padding_left"], padding)
    }
}
