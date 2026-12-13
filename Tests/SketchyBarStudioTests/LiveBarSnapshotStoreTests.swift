import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the snapshot store of the live bar and of the restore.
final class LiveBarSnapshotStoreTests: XCTestCase {

    // MARK: - The snapshot

    /// The snapshot holds the live value of every property the push
    /// changes, and it is written before the push.
    func testThePushTakesTheSnapshotOfTheLiveBarBeforeItChangesIt() throws {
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

        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertEqual(outcome.pushedItems, 1)
        XCTAssertEqual(outcome.pushedProperties, 1)
        XCTAssertTrue(outcome.failures.isEmpty)

        let snapshot = try XCTUnwrap(store.load())
        XCTAssertEqual(snapshot.properties.map { "\($0.alias).\($0.key)" }, ["clock.label"])
        XCTAssertEqual(snapshot.properties.first?.value, "09:00")
    }

    /// The snapshot never holds a script.
    func testTheSnapshotNeverHoldsAScript() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)

        let snapshot = LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
            LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00"),
            LiveBarSnapshot.Property(alias: "clock", key: "script", value: "sketchybar --set clock label=12:00"),
            LiveBarSnapshot.Property(alias: "clock", key: "click_script", value: "sketchybar --set clock label=13:00")
        ])
        try store.save(snapshot)

        let text = try String(contentsOf: store.url, encoding: .utf8)
        XCTAssertFalse(text.contains("sketchybar --set"))
        XCTAssertEqual(try XCTUnwrap(store.load()).properties.map(\.key), ["label"])
    }

    /// The snapshot survives a restart: the file is read back through the
    /// same code path.
    func testTheSnapshotSurvivesARestart() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)
        XCTAssertFalse(store.exists)

        let snapshot = LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
            LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00")
        ])
        try store.save(snapshot)

        // A new store, the way the app reads it after a restart.
        let afterRestart = LiveBarSnapshotStore(appSupportRoot: root)
        XCTAssertTrue(afterRestart.exists)
        XCTAssertEqual(afterRestart.load(), snapshot)
    }

    /// The snapshot lives in the Application Support of the app and never
    /// under the config of the user.
    func testTheSnapshotLivesInTheApplicationSupportOfTheApp() throws {
        let store = LiveBarSnapshotStore()

        XCTAssertTrue(store.url.path.contains("SketchyBarStudio"))
        XCTAssertEqual(store.url.lastPathComponent, "LiveBarSnapshot.json")
    }

    /// The file of the snapshot belongs to the user alone.
    func testTheSnapshotFileBelongsToTheUserAlone() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
                                           LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00")
                                       ]))

        let manager = FileManager.default
        let file = try XCTUnwrap(manager.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(file.int16Value, 0o600)

        let folder = try XCTUnwrap(manager.attributesOfItem(atPath: store.url.deletingLastPathComponent().path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(folder.int16Value, 0o700)
    }

    /// A snapshot that was edited by hand never holds a script, so the
    /// daemon cannot run it on a Restore.
    func testASnapshotThatWasEditedByHandNeverHoldsAScript() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)
        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
                                           LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00")
                                       ]))

        // The file on disk gets a script, the way a hand edit would.
        var text = try String(contentsOf: store.url, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"key\" : \"label\"",
                                         with: "\"key\" : \"script\"")
        try text.write(to: store.url, atomically: true, encoding: .utf8)

        let loaded = try XCTUnwrap(store.load())
        XCTAssertFalse(loaded.properties.contains { $0.key == "script" })
    }

    /// A name the daemon reads as a regular expression never reaches the
    /// daemon: the daemon would set every item that matches it.
    func testANameThatLooksLikeARegexNeverReachesTheDaemonOnARestore() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)

        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
                                           LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00")
                                       ]))

        // The file on disk gets the name, the way a hand edit would.
        var text = try String(contentsOf: store.url, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"alias\" : \"clock\"",
                                         with: "\"alias\" : \"/clock/\"")
        try text.write(to: store.url, atomically: true, encoding: .utf8)

        let loaded = try XCTUnwrap(store.load())
        XCTAssertTrue(loaded.properties.isEmpty)

        // A snapshot that is written never holds the name either.
        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
                                           LiveBarSnapshot.Property(alias: "/clock/", key: "label", value: "09:00")
                                       ]))
        let written = try String(contentsOf: store.url, encoding: .utf8)
        XCTAssertFalse(written.contains("/clock/"))
    }

    // MARK: - The restore

    /// The restore sends one call per owner: the properties of an item go
    /// together.
    func testTheRestoreBuildsTheCallsThatPutTheSnapshotBack() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)
        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
            LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00"),
            LiveBarSnapshot.Property(alias: "clock", key: "label.color", value: "0xff111111")
        ]))

        let runner = FakeRunner()
        let outcome = LiveBarService.restore(snapshotStore: store, runner: runner)

        XCTAssertEqual(outcome.restoredProperties, 2)
        XCTAssertEqual(runner.calls.count, 1)
        XCTAssertEqual(runner.calls[0].arguments,
                       ["--set", "clock", "label=09:00", "label.color=0xff111111"])
    }

    /// A restore that cannot put everything back says what it could not
    /// put back, and the rest is left alone.
    func testAPartialRestoreReportsWhatItCouldNotPutBack() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)
        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
            LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00"),
            LiveBarSnapshot.Property(alias: "gone", key: "label", value: "08:00")
        ]))

        let runner = FakeRunner()
        runner.refusedAliases = ["gone"]

        let outcome = LiveBarService.restore(snapshotStore: store, runner: runner)
        XCTAssertEqual(outcome.restoredProperties, 1)
        XCTAssertEqual(outcome.failures.count, 1)
        let failure = outcome.failures.first ?? ""
        XCTAssertTrue(failure.contains("gone"))
        XCTAssertFalse(failure.contains("clock"))

        // The property that could not be put back stays in the snapshot,
        // so the Restore button stays there for the rest.
        let kept = try XCTUnwrap(store.load())
        XCTAssertEqual(kept.properties.map(\.alias), ["gone"])
    }

    /// A restore that puts everything back clears the snapshot.
    func testAFullRestoreClearsTheSnapshot() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)
        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
            LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00")
        ]))

        let outcome = LiveBarService.restore(snapshotStore: store, runner: FakeRunner())
        XCTAssertEqual(outcome.restoredProperties, 1)
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertFalse(store.exists)
    }

    /// A restore without a snapshot says that there is nothing to put back.
    func testARestoreWithoutASnapshotSaysSo() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)

        let outcome = LiveBarService.restore(snapshotStore: store, runner: FakeRunner())
        XCTAssertFalse(outcome.hasSnapshot)
        XCTAssertEqual(outcome.restoredProperties, 0)
    }

    /// A property written under the other spelling after the first push
    /// is not stored again: `height` and `bar.height` are one property
    /// of the bar, so the snapshot keeps the value from before the
    /// first push, and the restore puts that value back once.
    func testALaterPushUnderTheOtherSpellingDoesNotDuplicateTheSnapshotRow() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let runner = FakeRunner()
        runner.values = ["bar": ["height": "25"]]

        let firstPlan = BarRenderPlan(
            defaults: [],
            bar: [
                BarRenderProperty(key: "height", value: "30")
            ],
            items: [],
            warnings: []
        )
        _ = LiveBarService.pushBarSettings(plan: firstPlan, snapshotStore: store, runner: runner)
        XCTAssertEqual(try XCTUnwrap(store.load()).properties.map { "\($0.alias)|\($0.key)|\($0.value)" },
                       ["|height|25"])

        // The daemon now holds the pushed value, and the config writes
        // the same property with its other spelling.
        runner.values = ["bar": ["height": "30"]]
        runner.forgetCalls()
        let secondPlan = BarRenderPlan(
            defaults: [],
            bar: [
                BarRenderProperty(key: "bar.height", value: "35")
            ],
            items: [],
            warnings: []
        )
        _ = LiveBarService.pushBarSettings(plan: secondPlan, snapshotStore: store, runner: runner)
        XCTAssertEqual(runner.calls.map(\.arguments), [["--bar", "height=35"]])

        let snapshot = try XCTUnwrap(store.load())
        XCTAssertEqual(snapshot.properties.map { "\($0.alias)|\($0.key)|\($0.value)" },
                       ["|height|25"],
                       "the second spelling must not store the value the first push left behind")

        runner.forgetCalls()
        let restored = LiveBarService.restore(snapshotStore: store, runner: runner)
        XCTAssertEqual(restored.restoredProperties, 1)
        XCTAssertEqual(runner.calls.map(\.arguments), [["--bar", "height=25"]])
        XCTAssertFalse(store.exists)
    }

    /// The same for an item: a snapshot row written as `label.value`
    /// holds the property a later push writes as `label`.
    func testASnapshotRowUnderLabelValueHoldsALaterLabelPush() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)
        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
                                           LiveBarSnapshot.Property(alias: "clock", key: "label.value", value: "09:00")
                                       ]))

        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: "clock", properties: [
                    BarRenderProperty(key: "label", value: "11:00")
                ])
            ],
            warnings: []
        )
        let runner = FakeRunner()
        runner.values = ["clock": ["label.value": "09:00"]]
        _ = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)

        let snapshot = try XCTUnwrap(store.load())
        XCTAssertEqual(snapshot.properties.map { "\($0.key)|\($0.value)" }, ["label.value|09:00"],
                       "the label push must not add a second row of the same property")

        runner.forgetCalls()
        let restored = LiveBarService.restore(snapshotStore: store, runner: runner)
        XCTAssertEqual(restored.restoredProperties, 1)
        XCTAssertEqual(runner.calls.map(\.arguments), [["--set", "clock", "label.value=09:00"]])
        XCTAssertFalse(store.exists)
    }

    /// A snapshot on disk that already holds one property under two
    /// spellings puts the first value back once: the first row holds
    /// the value from before the first push.
    func testARestoreKeepsOnlyTheFirstRowOfADuplicatedSpelling() throws {
        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root)
        try store.save(LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
                                           LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00"),
                                           LiveBarSnapshot.Property(alias: "clock", key: "label.value", value: "10:00"),
                                           LiveBarSnapshot.Property(alias: "", key: "drawing", value: "off"),
                                           LiveBarSnapshot.Property(alias: "", key: "bar.drawing", value: "on")
                                       ]))

        let runner = FakeRunner()
        let outcome = LiveBarService.restore(snapshotStore: store, runner: runner)

        XCTAssertEqual(outcome.restoredProperties, 2)
        XCTAssertEqual(runner.calls.map(\.arguments), [
            ["--set", "clock", "label=09:00"],
            ["--bar", "drawing=off"]
        ])
        XCTAssertFalse(store.exists)
    }
}
