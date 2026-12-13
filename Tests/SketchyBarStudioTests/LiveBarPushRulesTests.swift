import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the rules of the push to the live bar.
final class LiveBarPushRulesTests: XCTestCase {

    // MARK: - The rules of the push

    /// The automatic modes push the safe properties of the bar and nothing
    /// else.
    ///
    /// The properties that change the bar of the user are pushed only by
    /// the explicit action of the user.
    func testTheAutomaticModesPushOnlyTheSafePropertiesOfTheBar() {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [
                BarRenderProperty(key: "drawing", value: "true"),
                BarRenderProperty(key: "blur_radius", value: "15"),
                BarRenderProperty(key: "height", value: "30"),
                BarRenderProperty(key: "margin", value: "8"),
                BarRenderProperty(key: "color", value: "0xff000000"),
                BarRenderProperty(key: "topmost", value: "true")
            ],
            items: [],
            warnings: []
        )

        XCTAssertEqual(LiveBarService.liveBarProperties(of: plan).map(\.key),
                       ["drawing", "blur_radius"])
        XCTAssertEqual(LiveBarService.destructiveBarProperties(of: plan).map(\.key),
                       ["height", "margin", "color", "topmost"])
    }

    /// The push of the automatic modes never sends a property that
    /// changes the bar of the user.
    func testThePushNeverSendsTheSettingsOfTheBar() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [
                BarRenderProperty(key: "height", value: "30"),
                BarRenderProperty(key: "drawing", value: "true")
            ],
            items: [],
            warnings: []
        )

        let runner = FakeRunner()
        // The daemon writes the settings of the bar flat, next to the
        // keys of the bar itself (`src/bar_manager.c:1096-1119`).
        runner.values = ["bar": ["height": "25", "drawing": "off"]]

        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(outcome.pushedProperties, 1)
        let call = try XCTUnwrap(runner.calls.first)
        XCTAssertEqual(call.arguments, ["--bar", "drawing=true"])
    }

    /// A property of the bar can repeat when the values of several files
    /// concatenate: only its last value is kept, so an earlier value is
    /// never pushed when the last one already matches the live bar.
    func testARepeatedBarPropertyKeepsOnlyItsLastValue() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [
                BarRenderProperty(key: "drawing", value: "true"),
                BarRenderProperty(key: "drawing", value: "false"),
                BarRenderProperty(key: "blur_radius", value: "10"),
                BarRenderProperty(key: "blur_radius", value: "20"),
                BarRenderProperty(key: "height", value: "30"),
                BarRenderProperty(key: "height", value: "40")
            ],
            items: [],
            warnings: []
        )

        XCTAssertEqual(LiveBarService.liveBarProperties(of: plan).map(\.value), ["false", "20"])
        XCTAssertEqual(LiveBarService.destructiveBarProperties(of: plan).map(\.value), ["40"])

        let runner = FakeRunner()
        runner.values = ["bar": ["drawing": "off", "height": "40"]]
        XCTAssertTrue(LiveBarService.barChanges(of: plan, runner: runner).isEmpty)

        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(outcome.pushedProperties, 0)
        XCTAssertTrue(runner.calls.isEmpty)
    }

    /// A call whose output was not drained is a failure, not a success:
    /// the refusal of the daemon can sit in the output that never arrived.
    func testACommandWhoseOutputWasNotDrainedIsNotASuccess() {
        let drained = SketchyBarRunner.result(from: ProcessRunOutcome(
            status: 0, stdout: Data(), stderr: Data(),
            timedOut: false, drained: true, launchError: nil))
        XCTAssertNil(drained.failureKind)
        XCTAssertNil(drained.failure)

        let notDrained = SketchyBarRunner.result(from: ProcessRunOutcome(
            status: 0, stdout: Data(), stderr: Data(),
            timedOut: false, drained: false, launchError: nil))
        // Its own kind, not a refusal of the daemon, with the sentence
        // the call showed before the kinds were split.
        XCTAssertEqual(notDrained.failureKind, .undrained)
        XCTAssertEqual(notDrained.failure, "the output of the call did not finish")
    }

    /// A refusal handed in as plain text by a test fake is a refusal of
    /// the daemon, named as one at the call site.
    func testADaemonFailureHandedInAsTextIsADaemonRefusal() {
        let refused = LiveBarCommandResult(output: "", daemonFailure: "Item not found 'clock'")
        XCTAssertEqual(refused.failureKind, .daemon("Item not found 'clock'"))
        XCTAssertEqual(refused.failure, "Item not found 'clock'")

        let answered = LiveBarCommandResult(output: "", daemonFailure: nil)
        XCTAssertNil(answered.failureKind)
        XCTAssertNil(answered.failure)
    }

    /// The name of a property of the bar reaches the daemon without the
    /// `bar.` prefix, because the daemon does not know that prefix.
    func testTheNameOfAPropertyOfTheBarReachesTheDaemonWithoutThePrefix() {
        let command = LiveBarCommand.setBar(properties: [
            LiveBarProperty(key: "bar.height", value: "30")
        ])
        XCTAssertEqual(command.arguments, ["--bar", "height=30"])
    }

    /// The settings of the bar are pushed only by the explicit action of
    /// the user, and the action says what changes.
    func testTheSettingsOfTheBarArePushedOnlyByTheExplicitAction() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [
                BarRenderProperty(key: "height", value: "30"),
                BarRenderProperty(key: "margin", value: "8")
            ],
            items: [],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["bar": ["height": "25", "margin": "4"]]

        let changes = LiveBarService.barChanges(of: plan, runner: runner)
        XCTAssertEqual(changes.map(\.key), ["height", "margin"])
        XCTAssertEqual(changes.map(\.oldValue), ["25", "4"])
        XCTAssertEqual(changes.map(\.newValue), ["30", "8"])

        let outcome = LiveBarService.pushBarSettings(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(outcome.pushedProperties, 2)
        let call = try XCTUnwrap(runner.calls.first)
        XCTAssertEqual(call.arguments, ["--bar", "height=30", "margin=8"])
    }

    /// The position of an item is structure and not a value, so it is
    /// never pushed.
    func testThePositionOfAnItemIsNeverPushed() {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "position", value: "right"),
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let live = LiveBarService.liveItems(of: plan)
        XCTAssertEqual(live.items.first?.properties.map(\.key), ["label"])
        XCTAssertTrue(live.notes.contains { $0.contains("positions") })
    }

    /// A value that starts with `popup` would put the item into a popup
    /// of another item, so it is refused.
    func testAValueThatStartsWithPopupIsRefused() {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "position", value: "popup.clock"),
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let live = LiveBarService.liveItems(of: plan)
        XCTAssertEqual(live.items.first?.properties.map(\.key), ["label"])
        XCTAssertTrue(live.notes.contains { $0.contains("popup") })
    }

    /// Only a position puts an item into a popup. A label that starts with
    /// `popup` is a value like any other and is pushed.
    func testAValueThatStartsWithPopupIsPushedWhenItIsNotAPosition() {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "popup test")
                ])
            ],
            warnings: []
        )

        let live = LiveBarService.liveItems(of: plan)
        XCTAssertEqual(live.items.first?.properties.map(\.value), ["popup test"])
        XCTAssertFalse(live.notes.contains { $0.contains("popup") })
    }

    /// A name the daemon reads as a regular expression is never pushed:
    /// the daemon would set every item that matches it.
    func testANameThatLooksLikeARegexIsNeverPushed() {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "/clock/", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let live = LiveBarService.liveItems(of: plan)
        XCTAssertTrue(live.items.isEmpty)
        XCTAssertTrue(live.notes.contains { $0.contains("regular expression") })
    }

    /// The boolean of the config and the boolean of the daemon are the
    /// same value, so the push does not send it again and again.
    func testTheBooleanOfTheConfigAndTheBooleanOfTheDaemonAreTheSameValue() {
        XCTAssertTrue(LiveBarService.sameValue(key: "drawing", planned: "true", live: "on"))
        XCTAssertTrue(LiveBarService.sameValue(key: "label.drawing", planned: "true", live: "on"))
        XCTAssertTrue(LiveBarService.sameValue(key: "scroll_texts", planned: "false", live: "off"))
        XCTAssertTrue(LiveBarService.sameValue(key: "bar.topmost", planned: "window", live: "on"))
        XCTAssertFalse(LiveBarService.sameValue(key: "drawing", planned: "true", live: "off"))
        XCTAssertFalse(LiveBarService.sameValue(key: "label", planned: "10:00", live: "on"))
    }

    /// The push of the automatic modes does not send the boolean of an
    /// item again and again.
    func testThePushDoesNotSendTheBooleanOfTheItemAgain() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "drawing", value: "true"),
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["clock": ["geometry.drawing": "on", "label.value": "10:00"]]

        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(outcome.pushedProperties, 0)
        XCTAssertTrue(runner.calls.isEmpty)
    }

    // MARK: - The config of the user

    /// The push changes nothing on the disk of the user.
    func testThePushChangesNothingOnDisk() throws {
        let root = try liveBarTestRoot()
        let configRoot = root.appendingPathComponent("config")
        try writeTestFile("""
        sbar.add("item", "clock", {
            position = "right",
            label = "10:00",
        })
        """, to: configRoot.appendingPathComponent("items/clock.lua"))

        let before = try liveBarSnapshot(of: configRoot)

        let plan = renderPlan(of: configRoot)
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]

        let outcome = LiveBarService.push(plan: plan,
                                         snapshotStore: LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support")),
                                         runner: runner)

        XCTAssertEqual(outcome.pushedItems, 1)
        XCTAssertEqual(before, try liveBarSnapshot(of: configRoot))
    }
}
