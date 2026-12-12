import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the order of the push to the live bar.
final class LiveBarPushOrderTests: XCTestCase {

    // MARK: - The order of the push

    /// The live push follows the order of the files: when a shell file and
    /// a Lua file declare the same item, the file the loader reads last is
    /// pushed last, so its value is the one the daemon keeps.
    func testTheLivePushKeepsTheOrderOfMixedShellAndLuaFiles() throws {
        let root = URL(fileURLWithPath: "/config")
        let files = [
            BarRenderFile(url: root.appendingPathComponent("clock.sh"),
                          kind: .shell,
                          contents: "sketchybar --add item clock right\nsketchybar --set clock label=11:00\n"),
            BarRenderFile(url: root.appendingPathComponent("clock.lua"),
                          kind: .lua,
                          contents: "sbar.add(\"item\", \"clock\", { position = \"right\", label = \"10:00\" })\n")
        ]

        let plan = BarRendererService.parserPlan(for: files, root: root, purpose: .livePush)
        XCTAssertEqual(plan.items.map(\.alias), ["clock", "clock"])

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        XCTAssertEqual(runner.calls.map(\.arguments),
                       [["--set", "clock", "label=11:00"],
                        ["--set", "clock", "label=10:00"]],
                       "the shell file is read first, so the Lua value is pushed last and wins")
    }

    // MARK: - A set of a later run

    /// A `--set` of a later shell run reaches the item an earlier shell
    /// run added, and the run keeps its place in the order of the files.
    func testALaterShellRunSetsAnItemOfAnEarlierShellRun() throws {
        let root = URL(fileURLWithPath: "/config")
        let files = [
            BarRenderFile(url: root.appendingPathComponent("a.sh"),
                          kind: .shell,
                          contents: "sketchybar --add item clock right\n"),
            BarRenderFile(url: root.appendingPathComponent("b.lua"),
                          kind: .lua,
                          contents: "sbar.add(\"item\", \"battery\", { position = \"right\", icon = \"SF:Battery\" })\n"),
            BarRenderFile(url: root.appendingPathComponent("c.sh"),
                          kind: .shell,
                          contents: "sketchybar --set clock label=11:00\n")
        ]

        let plan = BarRendererService.parserPlan(for: files, root: root, purpose: .livePush)
        XCTAssertFalse(plan.warnings.contains(PreviewWarning.setWithoutAdd("clock")),
                       "the set resolves against the item of the earlier shell run")

        let runner = FakeRunner()
        runner.values = [
            "battery": ["icon.value": "SF:Old"],
            "clock": ["label.value": "09:00"]
        ]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        XCTAssertEqual(runner.calls.map(\.arguments),
                       [["--set", "battery", "icon=SF:Battery"],
                        ["--set", "clock", "label=11:00"]],
                       "the set of c.sh is pushed at the place of c.sh, after the items of b.lua")
    }

    /// A `--set` of a shell run reaches the item an earlier Lua file
    /// declared.
    func testAShellRunSetsAnItemOfAnEarlierLuaFile() throws {
        let root = URL(fileURLWithPath: "/config")
        let files = [
            BarRenderFile(url: root.appendingPathComponent("a.lua"),
                          kind: .lua,
                          contents: "sbar.add(\"item\", \"clock\", { position = \"right\", label = \"10:00\" })\n"),
            BarRenderFile(url: root.appendingPathComponent("b.sh"),
                          kind: .shell,
                          contents: "sketchybar --set clock label=11:00\n")
        ]

        let plan = BarRendererService.parserPlan(for: files, root: root, purpose: .livePush)
        XCTAssertFalse(plan.warnings.contains(PreviewWarning.setWithoutAdd("clock")),
                       "the set resolves against the item of the earlier Lua file")

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        XCTAssertEqual(runner.calls.map(\.arguments),
                       [["--set", "clock", "label=10:00"],
                        ["--set", "clock", "label=11:00"]])
    }

    /// A shell run after a Lua file wins over the Lua value: the calls follow
    /// the order of the files, and the daemon keeps the last value it is
    /// pushed.
    func testAShellRunAfterLuaKeepsTheLastShellValue() throws {
        let root = URL(fileURLWithPath: "/config")
        let files = [
            BarRenderFile(url: root.appendingPathComponent("a.sh"),
                          kind: .shell,
                          contents: "sketchybar --add item clock right\nsketchybar --set clock label=10:00\n"),
            BarRenderFile(url: root.appendingPathComponent("b.lua"),
                          kind: .lua,
                          contents: "sbar.add(\"item\", \"clock\", { position = \"right\", label = \"10:30\" })\n"),
            BarRenderFile(url: root.appendingPathComponent("c.sh"),
                          kind: .shell,
                          contents: "sketchybar --set clock label=11:00\n")
        ]

        let plan = BarRendererService.parserPlan(for: files, root: root, purpose: .livePush)

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        let labels = runner.calls.compactMap { call in
            call.arguments.first { $0.hasPrefix("label=") }
        }
        XCTAssertEqual(labels,
                       ["label=10:00", "label=10:30", "label=11:00"],
                       "the calls follow the order of the files, and the daemon keeps the last value")
    }

    /// A duplicated alias keeps the last value on every push: the known
    /// values hold the merged values of the alias, so the next push does
    /// not push the earlier entry again and flip the live bar back.
    func testADuplicatedAliasKeepsTheLastValueOnEveryPush() throws {
        let root = URL(fileURLWithPath: "/config")
        let files = [
            BarRenderFile(url: root.appendingPathComponent("a.sh"),
                          kind: .shell,
                          contents: "sketchybar --add item clock right\nsketchybar --set clock label=10:00\n"),
            BarRenderFile(url: root.appendingPathComponent("b.lua"),
                          kind: .lua,
                          contents: "sbar.add(\"item\", \"battery\", { position = \"right\", icon = \"SF:Battery\" })\n"),
            BarRenderFile(url: root.appendingPathComponent("c.sh"),
                          kind: .shell,
                          contents: "sketchybar --set clock label=11:00\n")
        ]

        let plan = BarRendererService.parserPlan(for: files, root: root, purpose: .livePush)
        XCTAssertEqual(plan.items.map(\.alias), ["clock", "battery", "clock"])

        let runner = FakeRunner()
        runner.values = [
            "battery": ["icon.value": "SF:Old"],
            "clock": ["label.value": "09:00"]
        ]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())

        let preview = LiveBarService.preview(of: plan, runner: runner)
        XCTAssertEqual(preview.itemCount, 2,
                       "the confirmation counts the duplicated clock once")

        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(runner.calls.map(\.arguments),
                       [["--set", "clock", "label=10:00"],
                        ["--set", "battery", "icon=SF:Battery"],
                        ["--set", "clock", "label=11:00"]],
                       "the entries of the duplicated alias are pushed in file order")
        XCTAssertEqual(first.known["clock"], ["label": "11:00"])

        applyCallsToLiveValues(of: runner)
        runner.forgetCalls()
        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertTrue(runner.calls.isEmpty,
                      "the second push must not flip the clock back to the earlier value")
        XCTAssertEqual(second.pushedItems, 0)
        XCTAssertEqual(runner.values["clock"]?["label.value"], "11:00")

        let third = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: second.known)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertEqual(third.pushedItems, 0)
        XCTAssertEqual(runner.values["clock"]?["label.value"], "11:00")
    }

    /// When the live bar already has the last value of a duplicated
    /// alias, the earlier entry is not pushed on its own: the entries
    /// run in file order and the last value is what the daemon keeps.
    func testAPushDoesNotEndOnAnEarlierDuplicateWhenTheLiveBarHasTheLastValue() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ]),
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "11:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "11:00"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())

        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(runner.calls.map(\.arguments),
                       [["--set", "clock", "label=10:00"],
                        ["--set", "clock", "label=11:00"]])
        XCTAssertEqual(first.known["clock"], ["label": "11:00"])

        applyCallsToLiveValues(of: runner)
        runner.forgetCalls()
        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertEqual(runner.values["clock"]?["label.value"], "11:00")
    }

    /// A duplicated key inside one item ends on the last value: the
    /// merged declaration holds `label` twice, and the last value is
    /// the one the live bar already has, so no earlier value is pushed
    /// and the known values record the last value.
    func testADuplicatedKeyInsideOneItemEndsOnTheLastValue() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00"),
                    BarRenderProperty(key: "label", value: "09:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())

        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertTrue(runner.calls.isEmpty,
                      "the last value already stands on the live bar, so the earlier value must not be pushed: \(runner.calls.map(\.arguments))")
        XCTAssertEqual(first.known["clock"], ["label": "09:00"])

        applyCallsToLiveValues(of: runner)
        runner.forgetCalls()
        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertEqual(second.pushedItems, 0)
        XCTAssertEqual(runner.values["clock"]?["label.value"], "09:00")
    }

    /// An edit that only touches an earlier entry of a duplicated alias
    /// is still pushed: the decision compares the merged values of the
    /// alias with the known ones, not the last entry alone.
    func testAnEditOfOnlyAnEarlierDuplicateIsStillPushed() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00"),
                    BarRenderProperty(key: "icon", value: "SF:Blue")
                ]),
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "11:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "11:00", "icon.value": "SF:Red"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        let known = ["clock": ["label": "11:00", "icon": "SF:Red"]]

        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: known)
        XCTAssertEqual(runner.calls.map(\.arguments),
                       [["--set", "clock", "label=10:00", "icon=SF:Blue"],
                        ["--set", "clock", "label=11:00"]])
        XCTAssertEqual(first.known["clock"], ["label": "11:00", "icon": "SF:Blue"])

        applyCallsToLiveValues(of: runner)
        runner.forgetCalls()
        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertEqual(runner.values["clock"]?["label.value"], "11:00")
        XCTAssertEqual(runner.values["clock"]?["icon.value"], "SF:Blue")
    }

    /// A duplicated alias stores the previous value once in the
    /// snapshot, so a restore puts it back once.
    func testADuplicatedAliasStoresThePreviousValueOnceInTheSnapshot() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00")
                ]),
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "11:00")
                ])
            ],
            warnings: []
        )

        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        let snapshot = try XCTUnwrap(store.load())
        XCTAssertEqual(snapshot.properties.filter { $0.alias == "clock" && $0.key == "label" }.map(\.value),
                       ["09:00"],
                       "the previous value of a duplicated alias is stored once")

        let restored = LiveBarService.restore(snapshotStore: store, runner: runner)
        XCTAssertEqual(restored.restoredProperties, 1)
    }

    /// A query that fails for the first entry of a duplicated alias
    /// is not retried for the later entry in the same push: no entry
    /// is pushed, the merged values are not recorded as known, and
    /// the next push sends every entry in file order.
    func testADuplicatedAliasWhoseFirstQueryFailsIsNotRetriedInTheSamePush() throws {
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "10:00"),
                    BarRenderProperty(key: "icon", value: "SF:Blue")
                ]),
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "11:00")
                ])
            ],
            warnings: []
        )

        let runner = FailOnceQueryRunner(values: ["clock": ["label.value": "09:00", "icon.value": "SF:Red"]])
        let store = LiveBarSnapshotStore(appSupportRoot: try liveBarTestRoot())

        let first = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(runner.queries, ["clock"],
                       "the failed alias is not asked about again in the same push")
        XCTAssertTrue(runner.calls.isEmpty,
                      "no entry of the alias is pushed: \(runner.calls.map(\.arguments))")
        XCTAssertNil(first.known["clock"],
                     "the merged values must not be recorded as known")
        XCTAssertTrue(first.notes.contains { $0.contains("clock") })

        let second = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner, known: first.known)
        XCTAssertEqual(runner.queries, ["clock", "clock"])
        XCTAssertEqual(runner.calls.map(\.arguments),
                       [["--set", "clock", "label=10:00", "icon=SF:Blue"],
                        ["--set", "clock", "label=11:00"]],
                       "the next push sends every entry in file order")
        XCTAssertEqual(second.known["clock"], ["label": "11:00", "icon": "SF:Blue"])
    }

    /// A `--set` of a later shell run whose values are all built by the
    /// shell resolves against the earlier item but produces no item for
    /// the preview: the warning that the item is set but never added
    /// stays, so the user is told that nothing of the set was taken.
    func testADynamicOnlySetOfAnEarlierItemKeepsItsWarning() throws {
        let root = URL(fileURLWithPath: "/config")
        let files = [
            BarRenderFile(url: root.appendingPathComponent("a.sh"),
                          kind: .shell,
                          contents: "sketchybar --add item clock right\n"),
            BarRenderFile(url: root.appendingPathComponent("b.lua"),
                          kind: .lua,
                          contents: "sbar.add(\"item\", \"battery\", { position = \"right\", icon = \"SF:Battery\" })\n"),
            BarRenderFile(url: root.appendingPathComponent("c.sh"),
                          kind: .shell,
                          contents: "sketchybar --set clock label=\"$(date)\"\n")
        ]

        let plan = BarRendererService.parserPlan(for: files, root: root, purpose: .livePush)

        XCTAssertTrue(plan.warnings.contains(PreviewWarning.setWithoutAdd("clock")),
                      "the dynamic-only set resolves but yields no previewable item, so it warns")
        XCTAssertEqual(plan.items.map(\.alias), ["clock", "battery"],
                       "the run of c.sh contributes no item")
    }

    /// A runner whose first query of the clock fails and whose later
    /// queries answer, so a fail-then-succeed run inside one push can
    /// be held.
    private final class FailOnceQueryRunner: LiveBarRunning {
        var values: [String: [String: String]]
        var calls: [LiveBarCommand] = []
        var queries: [String] = []
        private var failedClockQuery = false

        init(values: [String: [String: String]]) {
            self.values = values
        }

        func daemonIsRunning() -> Bool { true }

        func liveValues(of alias: String) -> [String: String]? {
            queries.append(alias)
            if alias == "clock", !failedClockQuery {
                failedClockQuery = true
                return nil
            }
            return values[alias]
        }

        func run(_ command: LiveBarCommand) -> LiveBarCommandResult {
            calls.append(command)
            return LiveBarCommandResult(output: "")
        }
    }

    /// Applies the calls the runner received to the values it holds, the
    /// way the daemon applies a `--set`.
    private func applyCallsToLiveValues(of runner: FakeRunner) {
        for call in runner.calls {
            guard call.arguments.first == "--set", call.arguments.count > 2 else { continue }
            let alias = call.arguments[1]
            var values = runner.values[alias] ?? [:]
            for argument in call.arguments.dropFirst(2) {
                guard let separator = argument.firstIndex(of: "="),
                      let path = LiveBarService.livePath(of: String(argument[..<separator])) else { continue }
                values[path] = String(argument[argument.index(after: separator)...])
            }
            runner.setValues(values, for: alias)
        }
    }
}
