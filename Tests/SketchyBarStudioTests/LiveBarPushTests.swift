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
