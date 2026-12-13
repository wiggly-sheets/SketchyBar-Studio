import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the push to the live bar through the store.
final class LiveBarPushStoreTests: XCTestCase {

    // MARK: - The store

    /// The push is refused for a source that is not the live config.
    ///
    /// The values of another config would change the bar of the user
    /// without that config saying so, so the control is off and the
    /// message names the source.
    @MainActor
    func testThePushIsRefusedForASourceThatIsNotTheLiveConfig() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        let root = try liveBarTestRoot()
        let store = try makeStore(defaults: defaults,
                                  runner: runner,
                                  liveConfigURL: root.appendingPathComponent("another-config"))

        XCTAssertFalse(store.isLiveBarSourceLive)
        XCTAssertNotNil(store.liveBarBlockedReason)

        store.liveUpdateMode = .whileEditing
        store.requestLiveBarPush(structuredOnly: true)

        XCTAssertNil(store.pendingLiveBarPush)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertEqual(store.statusMessage, store.liveBarBlockedReason,
                       "the message names why the source cannot reach the live bar")
    }

    /// The "Apply Bar Settings" with no change of the bar never pushes
    /// the items: the action pushes the settings of the bar and nothing
    /// else.
    @MainActor
    func testTheApplyBarSettingsWithNoChangeNeverPushesTheItems() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.values = ["bar": ["height": "25"], "clock": ["label.value": "09:00"]]
        let store = try makeStore(defaults: defaults, runner: runner)

        // The config of the test has no settings of the bar, so nothing
        // changes.
        store.requestLiveBarSettingsPush()
        try await waitUntil("the preview of the bar settings is ready") { store.pendingLiveBarPush != nil }
        let pending = try XCTUnwrap(store.pendingLiveBarPush)
        XCTAssertTrue(pending.barChanges.isEmpty)

        store.confirmLiveBarPush()
        try await waitUntil("the push of the bar settings lands") { !store.liveBarIsWorking }

        XCTAssertTrue(runner.calls.isEmpty,
                      "the daemon got \(runner.calls.map(\.arguments))")
    }

    /// The mode `Never` cannot be bypassed by a push that was prepared
    /// while the mode was on.
    ///
    /// The preview of the push runs in the background, and the user can
    /// turn the mode off while it runs. The push must not reach the live
    /// bar then.
    @MainActor
    func testTheModeNeverIsNotBypassedByAPushThatWasPrepared() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        // The query of the daemon takes a while, so the preview is still
        // running when the user changes the mode.
        runner.queryDelays = [1]
        let store = try makeStore(defaults: defaults, runner: runner)

        store.liveUpdateMode = .whileEditing
        store.requestLiveBarPush(structuredOnly: true)
        try await waitUntil("the preview asks the daemon") { runner.queries.count == 1 }

        // The user turns the mode off while the preview runs.
        store.liveUpdateMode = .never
        XCTAssertNil(store.pendingLiveBarPush)

        // The preview applies its answer on the main actor after the query
        // returns. The message of the refused preview proves that the drop
        // path ran; the query count alone does not.
        try await waitUntil("the preview is refused") {
            store.statusMessage.contains("mode is 'Never'")
        }

        XCTAssertNil(store.pendingLiveBarPush,
                     "the preview did not wait for the confirmation of the user")
        XCTAssertTrue(runner.calls.isEmpty,
                      "the daemon got \(runner.calls.map(\.arguments))")
    }

    /// A preview that is older than the newest one does not overwrite
    /// it: the dialog must show the newest values of the user.
    @MainActor
    func testAnOlderPreviewDoesNotOverwriteANewerOne() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        // The first query takes a while, so the first preview lands after
        // the second one.
        runner.queryDelays = [1, 0]
        let store = try makeStore(defaults: defaults, runner: runner)

        store.liveUpdateMode = .whileEditing
        store.requestLiveBarPush(structuredOnly: true)
        try await waitUntil("the first preview asks the daemon") { runner.queries.count == 1 }
        store.requestLiveBarPush(structuredOnly: true)

        // The second preview found a change.
        try await waitUntil("the second preview lands") {
            store.pendingLiveBarPush?.preview.propertyCount == 1
        }

        // The live bar takes the value of the config while the first
        // preview is still running, so the older preview finds no change.
        runner.setValues(["label.value": "10:00"], for: "clock")
        try await waitUntil("both previews returned") { runner.finishedQueries == 2 }

        // The drop of the older preview is silent: no published state marks
        // the moment the store applies it. Watch the dialog through the
        // main-actor hop instead of reading it once.
        // shortcut: the drop has no completion signal, so the window is a
        // time bound; add a preview completion hook to the store if this
        // ever flakes.
        try await settle("the older preview is dropped") {
            store.pendingLiveBarPush?.preview.propertyCount == 1
        }
    }

    /// A push that changed nothing does not use up the confirmation of the
    /// user: the next push asks again.
    @MainActor
    func testAFailedPushDoesNotUseUpTheConfirmationOfTheUser() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.isRunning = false
        let store = try makeStore(defaults: defaults, runner: runner)
        let valueID = try XCTUnwrap(store.files.first?.values.first { $0.keyPath == "label" }?.id)

        store.liveUpdateMode = .whileEditing
        store.update(valueID: valueID, draftValue: "changed")
        try await waitUntil("the preview of the push is ready") { store.pendingLiveBarPush != nil }
        store.confirmLiveBarPush()
        try await waitUntil("the push reports the missing daemon") {
            store.statusMessage.contains("not running")
        }

        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertTrue(store.statusMessage.contains("not running"))

        // The push changed nothing, so the user is asked again.
        store.update(valueID: valueID, draftValue: "changed again")
        try await waitUntil("the next push asks the user again") { store.pendingLiveBarPush != nil }
    }

    /// Two pushes that follow each other do not fight: the older plan
    /// does not win over the newer one.
    @MainActor
    func testTwoPushesThatFollowEachOtherDoNotFight() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = try makeStore(defaults: defaults, runner: runner, liveBarDebounceInterval: 0.05)
        let valueID = try XCTUnwrap(store.files.first?.values.first { $0.keyPath == "label" }?.id)

        store.liveUpdateMode = .whileEditing
        store.update(valueID: valueID, draftValue: "changed once")
        try await waitUntil("the first preview is ready") { store.pendingLiveBarPush != nil }
        store.confirmLiveBarPush()
        try await waitUntil("the first push lands") {
            !runner.calls.isEmpty && !store.liveBarIsWorking
        }

        // The push that follows is slow, so the request that comes after
        // it has to wait for it.
        runner.delays = [0, 1]
        store.update(valueID: valueID, draftValue: "changed twice")
        try await waitUntil("the slow push reaches the daemon") { runner.calls.count >= 2 }

        // The request comes in while the slow push runs.
        store.update(valueID: valueID, draftValue: "changed three times")
        store.requestLiveBarPush(structuredOnly: true)
        try await waitUntil("the queued push lands") {
            runner.calls.count >= 3 && !store.liveBarIsWorking
        }

        let values = runner.calls.flatMap(\.arguments).filter { $0.hasPrefix("label=") }
        XCTAssertEqual(values.last, "label=changed three times",
                       "the daemon got \(runner.calls.map(\.arguments))")

        // The app knows the values of the live bar, so the next push has
        // nothing to do. An older plan that won would send the value
        // again. The debounce of the last edit may still fire, so its
        // window is part of the check.
        runner.forgetCalls()
        store.requestLiveBarPush(structuredOnly: true)
        try await waitUntil("the last push lands") { !store.liveBarIsWorking }
        try await settle("no further push runs", for: 0.3) { runner.calls.isEmpty }
        XCTAssertTrue(runner.calls.isEmpty,
                      "the daemon got \(runner.calls.map(\.arguments))")
    }

    /// A push that queued while a push ran must not reuse the known
    /// values from before the running push.
    ///
    /// The running push puts one value on the live bar, and the user
    /// puts the old value back while it runs, so the queued push has to
    /// change the live bar again. The finish of the running push is
    /// stale, because the queued request bumped the generation, and it
    /// drops its message. Its known values still describe the live bar,
    /// so they are kept: with the old known values the queued push
    /// would see no difference, would skip the daemon, and would leave
    /// the running push's value on the live bar.
    @MainActor
    func testAQueuedPushReQueriesTheDaemonAfterTheConfigRevertsDuringARunningPush() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = try makeStore(defaults: defaults, runner: runner, liveBarDebounceInterval: 0.05)
        let valueID = try XCTUnwrap(store.files.first?.values.first { $0.keyPath == "label" }?.id)

        store.liveUpdateMode = .whileEditing

        // The first push puts "alpha" on the live bar, so the store knows it.
        store.update(valueID: valueID, draftValue: "alpha")
        try await waitUntil("the preview of the first push is ready") { store.pendingLiveBarPush != nil }
        store.confirmLiveBarPush()
        try await waitUntil("the first push lands") {
            !runner.calls.isEmpty && !store.liveBarIsWorking
        }

        // The second push answers slowly, so a third request queues behind it.
        runner.delays = [0, 1]
        store.update(valueID: valueID, draftValue: "bravo")
        store.requestLiveBarPush(structuredOnly: true)
        try await waitUntil("the second push reaches the daemon") { runner.calls.count >= 2 }

        // The live bar now has "bravo", and the user reverts the config
        // to "alpha" while the second push is still running.
        runner.setValues(["label.value": "bravo"], for: "clock")
        runner.forgetQueries()
        store.update(valueID: valueID, draftValue: "alpha")
        store.requestLiveBarPush(structuredOnly: true)

        // The queued push asks the daemon and puts "alpha" back.
        try await waitUntil("the queued push lands") {
            runner.calls.count >= 3 && !store.liveBarIsWorking
        }

        XCTAssertTrue(runner.queries.contains("clock"),
                      "the queued push asked the daemon about the item")
        let values = runner.calls.flatMap(\.arguments).filter { $0.hasPrefix("label=") }
        XCTAssertEqual(values.last, "label=alpha",
                       "the daemon got \(runner.calls.map(\.arguments))")
    }

    /// A restore drops the values of the last push, so the next push asks
    /// the daemon again.
    @MainActor
    func testARestoreDropsTheValuesOfTheLastPush() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = try makeStore(defaults: defaults, runner: runner)
        let valueID = try XCTUnwrap(store.files.first?.values.first { $0.keyPath == "label" }?.id)

        store.liveUpdateMode = .whileEditing
        store.update(valueID: valueID, draftValue: "changed")
        try await waitUntil("the preview of the push is ready") { store.pendingLiveBarPush != nil }
        store.confirmLiveBarPush()
        try await waitUntil("the push lands") {
            !runner.calls.isEmpty && !store.liveBarIsWorking
        }
        XCTAssertTrue(store.liveBarHasSnapshot)

        store.restoreLiveBar()
        try await waitUntil("the restore lands") {
            !store.liveBarHasSnapshot && !store.liveBarIsWorking
        }

        // The next push asks the daemon about the item again.
        runner.forgetQueries()
        store.update(valueID: valueID, draftValue: "changed again")
        try await waitUntil("the next push asks the daemon") { runner.queries.contains("clock") }
    }

    /// A restore that finishes after a config switch does not leave the
    /// store busy.
    ///
    /// A switch bumps the restore generation, so the finish of the
    /// running restore is stale. It must still clear the running flags:
    /// otherwise every push and restore is refused until relaunch.
    @MainActor
    func testARestoreThatFinishesAfterAConfigSwitchClearsTheBusyFlags() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = try makeStore(defaults: defaults, runner: runner, liveBarDebounceInterval: 30)
        let valueID = try XCTUnwrap(store.files.first?.values.first { $0.keyPath == "label" }?.id)

        // A push makes the snapshot the restore puts back.
        store.liveUpdateMode = .whileEditing
        store.update(valueID: valueID, draftValue: "changed")
        store.requestLiveBarPush(structuredOnly: true)
        try await waitUntil("the preview of the push is ready") { store.pendingLiveBarPush != nil }
        store.confirmLiveBarPush()
        try await waitUntil("the push lands") { !runner.calls.isEmpty && !store.liveBarIsWorking }
        XCTAssertTrue(store.saveSelectedFile())
        let originalID = try XCTUnwrap(store.selectedConfigID)

        // A second config the switch goes to.
        let otherRoot = store.configRoot.deletingLastPathComponent().appendingPathComponent("config-b", isDirectory: true)
        try writeTestFile("sbar.add(\"item\", \"clock\", { position = \"right\", label = \"11:00\" })\n",
                         to: otherRoot.appendingPathComponent("items/clock.lua"))
        store.addConfig(name: "Other", path: otherRoot.path, selectAfterAdd: false)
        let otherID = try XCTUnwrap(store.configs.first { $0.id != originalID }?.id)

        // The restore is slow, so the switch lands while it runs.
        let callsBeforeRestore = runner.calls.count
        runner.delays = Array(repeating: 0, count: callsBeforeRestore) + [1.5]
        store.restoreLiveBar()
        try await waitUntil("the restore reaches the daemon") { runner.calls.count > callsBeforeRestore }
        store.selectConfig(otherID)
        XCTAssertEqual(store.selectedConfigID, otherID)

        // The stale finish clears the flags instead of leaving them on.
        try await waitUntil("the stale restore clears the busy flags") {
            !store.liveBarIsWorking && !store.liveBarRestoreIsRunning
        }

        // A push of the config that is open now starts.
        store.selectConfig(originalID)
        let nextValueID = try XCTUnwrap(store.files.first?.values.first { $0.keyPath == "label" }?.id)
        let callsBeforePush = runner.calls.count
        store.update(valueID: nextValueID, draftValue: "after the stale restore")
        store.requestLiveBarPush(structuredOnly: true)
        try await waitUntil("the next preview is ready") { store.pendingLiveBarPush != nil }
        store.confirmLiveBarPush()
        try await waitUntil("the next push lands") {
            runner.calls.count > callsBeforePush && !store.liveBarIsWorking
        }
    }

    /// A debounced push of the old config does not fire after a switch.
    ///
    /// The edit schedules a push, the user saves and switches config
    /// inside the debounce window, so the scheduled push must be
    /// cancelled: the new config is not the live one, and a late fire
    /// would overwrite its status with the blocked reason.
    @MainActor
    func testADebouncedPushDoesNotFireAfterAConfigSwitch() async throws {
        let defaults = try makeDefaults()
        let runner = FakeRunner()
        let store = try makeStore(defaults: defaults, runner: runner, liveBarDebounceInterval: 0.4)
        let otherRoot = store.configRoot.deletingLastPathComponent().appendingPathComponent("config-b", isDirectory: true)
        try writeTestFile("sbar.add(\"item\", \"clock\", { position = \"right\", label = \"11:00\" })\n", to: otherRoot.appendingPathComponent("items/clock.lua"))
        store.addConfig(name: "Other", path: otherRoot.path, selectAfterAdd: false)
        let otherID = try XCTUnwrap(store.configs.first { $0.id != store.selectedConfigID }?.id)
        let valueID = try XCTUnwrap(store.files.first?.values.first { $0.keyPath == "label" }?.id)

        store.liveUpdateMode = .whileEditing
        // The edit schedules the debounced push.
        store.update(valueID: valueID, draftValue: "changed")
        // Save so the switch is allowed, then switch inside the window.
        XCTAssertTrue(store.saveSelectedFile())
        store.selectConfig(otherID)
        XCTAssertEqual(store.selectedConfigID, otherID)

        // The window passes with no request to the daemon, no dialog,
        // and no blocked-source status for the new config.
        try await settle("no debounced push fires after the switch", for: 1.0) {
            runner.queries.isEmpty && runner.calls.isEmpty
                && store.pendingLiveBarPush == nil
                && !store.statusMessage.contains("Only the live config")
        }
        XCTAssertTrue(runner.queries.isEmpty)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertNil(store.pendingLiveBarPush)
    }
}
