import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the push of the previewed bar to the live SketchyBar.
///
/// The tests that need the daemon of SketchyBar are skipped when it does
/// not answer, and they never fail the build because of that. The other
/// tests use a runner of their own, so the cases of a daemon that is not
/// there and of a daemon that refuses a call can be held on a machine
/// without one.
final class LiveBarPushTests: XCTestCase {

    // MARK: - The setting

    /// The mode is `Never` on a fresh install, and it is saved.
    func testTheLiveUpdateModeIsNeverOnAFreshInstallAndIsSaved() throws {
        let defaults = try makeDefaults()

        XCTAssertEqual(LiveUpdateMode.defaultMode, .never)
        XCTAssertEqual(LiveUpdateMode.saved(in: defaults), .never)

        LiveUpdateMode.whileEditing.save(in: defaults)
        XCTAssertEqual(LiveUpdateMode.saved(in: defaults), .whileEditing)

        LiveUpdateMode.onApply.save(in: defaults)
        XCTAssertEqual(LiveUpdateMode.saved(in: defaults), .onApply)

        // A value that is not a mode falls back to the safe one.
        defaults.set("something else", forKey: LiveUpdateMode.defaultsKey)
        XCTAssertEqual(LiveUpdateMode.saved(in: defaults), .never)
    }

    /// The store keeps the mode of the defaults, so the setting survives a
    /// restart of the app.
    @MainActor
    func testTheStoreKeepsTheModeOfTheDefaults() throws {
        let defaults = try makeDefaults()
        LiveUpdateMode.onApply.save(in: defaults)

        let store = try makeStore(defaults: defaults)
        XCTAssertEqual(store.liveUpdateMode, .onApply)

        store.liveUpdateMode = .whileEditing
        XCTAssertEqual(LiveUpdateMode.saved(in: defaults), .whileEditing)
    }

    // MARK: - The calls of the push

    /// The push builds one call per item, with the properties of the item.
    func testThePushBuildsOneCallPerItemWithItsProperties() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00"),
                    BarRenderProperty(key: "label.color", value: "0xff000000")
                ]),
                BarRenderItemModel(alias: "battery", properties: [
                    BarRenderProperty(key: "icon", value: "SF:Battery.100")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = [
            "clock": ["label.value": "09:00", "label.color": "0xff111111"],
            "battery": ["icon.value": "SF:Old"]
        ]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        XCTAssertEqual(outcome.pushedItems, 2)
        XCTAssertEqual(outcome.pushedProperties, 3)
        XCTAssertEqual(runner.calls.count, 2)
        XCTAssertEqual(runner.calls[0].arguments,
                       ["--set", "clock", "label=10:00", "label.color=0xff000000"])
        XCTAssertEqual(runner.calls[1].arguments,
                       ["--set", "battery", "icon=SF:Battery.100"])
    }

    /// A value with a space keeps its space: the transport of SketchyBar
    /// is NUL separated, so the value needs no quoting.
    func testAValueWithASpaceKeepsItsSpace() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "Hello World")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "old"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        XCTAssertEqual(runner.calls.first?.arguments, ["--set", "clock", "label=Hello World"])
    }

    /// A script is never pushed: it belongs to the config and not to the
    /// running bar.
    func testThePushNeverSendsAScriptOrAClickScript() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00"),
                    BarRenderProperty(key: "script", value: "sketchybar --set clock label=12:00"),
                    BarRenderProperty(key: "click_script", value: "sketchybar --set clock label=13:00")
                ])
            ],
            warnings: []
        )

        let live = LiveBarService.liveItems(of: plan)
        XCTAssertEqual(live.items.first?.properties.map(\.key), ["label"])

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        XCTAssertEqual(runner.calls.count, 1)
        let arguments = runner.calls.flatMap(\.arguments)
        XCTAssertFalse(arguments.contains { $0.hasPrefix("script=") })
        XCTAssertFalse(arguments.contains { $0.hasPrefix("click_script=") })
    }

    /// An item without a name cannot be pushed: the daemon sets nothing
    /// when the item does not exist.
    func testAnItemWithoutANameIsReportedAndNotPushed() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ])
            ],
            warnings: []
        )

        let live = LiveBarService.liveItems(of: plan)
        XCTAssertTrue(live.items.isEmpty)
        XCTAssertEqual(live.notes.count, 1)
        XCTAssertTrue(live.notes[0].contains("no name"))

        let runner = FakeRunner()
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertTrue(runner.calls.isEmpty)
    }

    /// A file may declare several items, so the push is per declared item
    /// and never per file.
    func testAFileWithSeveralItemsProducesOnePushPerItem() throws {
        let source = """
        sbar.add("item", "clock", { position = "right", label = "10:00" })
        sbar.add("item", "battery", { position = "right", icon = "SF:Battery" })
        sbar.add("item", "wifi", { position = "right", icon = "SF:Wifi" })
        """

        let plan = PreviewConfigBridge.plan(forLua: source)
        let live = LiveBarService.liveItems(of: plan)
        XCTAssertEqual(live.items.map(\.alias), ["clock", "battery", "wifi"])

        let runner = FakeRunner()
        runner.values = [
            "clock": ["label.value": "09:00"],
            "battery": ["icon.value": "SF:Old"],
            "wifi": ["icon.value": "SF:Old"]
        ]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        XCTAssertEqual(runner.calls.count, 3)
        XCTAssertEqual(runner.calls.map { $0.arguments[1] }, ["clock", "battery", "wifi"])
    }
}
