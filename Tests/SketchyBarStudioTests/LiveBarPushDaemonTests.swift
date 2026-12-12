import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the push to the live bar at the daemon.
final class LiveBarPushDaemonTests: XCTestCase {

    // MARK: - The daemon

    /// The push only asks the daemon about the items whose values
    /// changed, and it only pushes the values that really changed.
    func testThePushOnlyAsksAboutTheItemsThatChanged() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ]),
                BarRenderItemModel(alias: "battery", properties: [
                    BarRenderProperty(key: "label", value: "50%")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = [
            "clock": ["label.value": "09:00"],
            "battery": ["label.value": "50%"]
        ]

        // The first push reads every item of the plan.
        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(runner.queries, ["clock", "battery"])
        XCTAssertEqual(first.pushedItems, 1)
        XCTAssertEqual(first.pushedProperties, 1)

        // The second push has nothing to do: no value changed.
        runner.forgetQueries()
        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertTrue(runner.queries.isEmpty)
        XCTAssertEqual(second.pushedItems, 0)
        XCTAssertEqual(second.pushedProperties, 0)
    }

    /// A push without a daemon pushes nothing.
    func testThePushPushesNothingWhenTheDaemonIsNotRunning() throws {        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.isRunning = false

        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertTrue(outcome.daemonIsMissing)
        XCTAssertEqual(outcome.pushedItems, 0)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertFalse(store.exists)
    }

    /// An item that is not on the live bar is reported and not pushed.
    func testAnItemThatIsNotOnTheLiveBarIsReportedAndNotPushed() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(outcome.pushedItems, 0)
        XCTAssertEqual(outcome.notes.count, 1)
        XCTAssertTrue(outcome.notes[0].contains("clock"))
        XCTAssertTrue(runner.calls.isEmpty)
    }

    // MARK: - The shape of the calls

    /// A value with an equal sign in it keeps the equal sign: the daemon
    /// splits the argument at the first equal sign
    /// (`src/misc/helpers.h:143-162`).
    func testAValueWithAnEqualSignKeepsIt() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "a=b")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "old"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        XCTAssertEqual(runner.calls.first?.arguments, ["--set", "clock", "label=a=b"])
    }

    /// An item the daemon does not know is refused, and the item stays a
    /// candidate, so the next push tries it again.
    func testAnItemTheDaemonDoesNotKnowIsRefusedAndTriedAgain() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        runner.refusedAliases = ["clock"]

        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(first.pushedItems, 0)
        XCTAssertEqual(first.failures.count, 1)
        XCTAssertTrue(first.failures[0].contains("clock"))

        // The item was not pushed, so the next push tries it again.
        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertEqual(second.failures.count, 1)
    }

    /// An item that is not on the live bar is tried again by the next
    /// push.
    func testAnItemThatIsNotOnTheLiveBarIsTriedAgain() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(first.pushedItems, 0)
        XCTAssertNil(first.known["clock"], "the item stays a candidate")

        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertEqual(second.notes.filter { $0.contains("clock") }.count, 1)
    }

    /// A live value the query cannot read back is not recorded as
    /// known when another property of the item is pushed: the
    /// unreadable property is named, and the next push asks about the
    /// item again and pushes the property once it can be read.
    func testAnUnreadableLiveValueIsNotRecordedAsKnownAndIsRetried() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00"),
                    BarRenderProperty(key: "icon", value: "SF:Clock")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        // The label value holds a backslash, so the reader leaves it
        // out; the icon value can be read.
        runner.replies = ["clock": #"{"label": {"value": "C:\Users"}, "icon": {"value": "SF:Old"}}"#]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())

        let preview = LiveBarService.preview(of: plan, runner: runner)
        XCTAssertEqual(preview.propertyCount, 1)
        XCTAssertTrue(preview.notes.contains { $0.contains("label") && $0.contains("clock") },
                      "the preview names the property it cannot read: \(preview.notes)")

        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(runner.calls.map(\.arguments), [["--set", "clock", "icon=SF:Clock"]])
        XCTAssertNil(first.known["clock"],
                     "an alias with an unreadable live value must not be recorded as known")
        XCTAssertTrue(first.notes.contains { $0.contains("label") && $0.contains("clock") })

        // The unreadable value becomes readable again, and the icon
        // already holds the pushed value.
        runner.replies = ["clock": #"{"label": {"value": "09:00"}, "icon": {"value": "SF:Clock"}}"#]
        runner.forgetCalls()
        runner.forgetQueries()
        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertEqual(runner.queries, ["clock"], "the alias is asked about again")
        XCTAssertEqual(runner.calls.map(\.arguments), [["--set", "clock", "label=10:00"]])
        XCTAssertEqual(second.known["clock"], ["label": "10:00", "icon": "SF:Clock"])
    }

    /// A live value the query cannot read back is not recorded as
    /// known when nothing else of the item changes either: the next
    /// push asks about the item again instead of skipping it.
    func testAnUnreadableLiveValueWithNoChangeIsNotRecordedAsKnownAndIsRetried() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.replies = ["clock": #"{"name": "clock", "label": {"value": "C:\Users"}}"#]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())

        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertNil(first.known["clock"],
                     "an alias with an unreadable live value must not be recorded as known")
        XCTAssertTrue(first.notes.contains { $0.contains("label") && $0.contains("clock") })

        runner.replies = ["clock": #"{"name": "clock", "label": {"value": "09:00"}}"#]
        runner.forgetQueries()
        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertEqual(runner.queries, ["clock"], "the alias is asked about again")
        XCTAssertEqual(runner.calls.map(\.arguments), [["--set", "clock", "label=10:00"]])
        XCTAssertEqual(second.known["clock"], ["label": "10:00"])
    }

    /// A malformed answer of the daemon holds no value, so the item is
    /// not on the live bar as far as the app knows it.
    func testAMalformedAnswerOfTheDaemonHoldsNoValue() {
        let runner = FakeRunner()
        runner.replies = ["clock": "{ \"label\": { \"value\": \"10:00\""]
        XCTAssertNil(runner.liveValues(of: "clock"))
    }
}
