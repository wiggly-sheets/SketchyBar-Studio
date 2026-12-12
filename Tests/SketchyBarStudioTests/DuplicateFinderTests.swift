import Foundation
@testable import SketchyBarStudio
import XCTest

final class DuplicateFinderTests: XCTestCase {
    func testTwoFilesWithTheSameKeysAndValuesAreReportedWithAHighScore() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            itemFile(alias: "battery", icon: "battery"),
            to: root.appendingPathComponent("items/right/battery.lua")
        )
        try writeTestFile(
            itemFile(alias: "power", icon: "battery"),
            to: root.appendingPathComponent("items/right/power.lua")
        )

        let pairs = duplicates(in: root, threshold: 0.8)

        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.first.relativePath, "items/right/battery.lua")
        XCTAssertEqual(pairs.first?.second.relativePath, "items/right/power.lua")
        XCTAssertEqual(pairs.first?.score ?? 0, 1.0, accuracy: 0.001)
        XCTAssertTrue(pairs.first?.differingValues.isEmpty ?? false)
        XCTAssertEqual(pairs.first?.first.alias, "battery")
        XCTAssertEqual(pairs.first?.second.alias, "power")
    }

    func testFilesWithTheSameKeysAndDifferentValuesAreReportedWithTheDifferences() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            twoKeyFile(alias: "battery", icon: "battery"),
            to: root.appendingPathComponent("items/right/battery.lua")
        )
        try writeTestFile(
            twoKeyFile(alias: "power", icon: "power"),
            to: root.appendingPathComponent("items/right/power.lua")
        )

        let pairs = duplicates(in: root, threshold: 0.7)

        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.score ?? 0, 0.75, accuracy: 0.001)
        XCTAssertEqual(pairs.first?.differingValues ?? [], ["icon.string"])
        XCTAssertEqual(pairs.first?.sharedKeys ?? [], ["icon.string", "position"])
        XCTAssertTrue(pairs.first?.onlyInFirst.isEmpty ?? false)
        XCTAssertTrue(pairs.first?.onlyInSecond.isEmpty ?? false)
    }

    func testUnrelatedFilesAreNotReported() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            "sbar.add(\"item\", \"battery\", {\n\tposition = \"right\",\n\ticon = { string = \"battery\" },\n})\n",
            to: root.appendingPathComponent("items/right/battery.lua")
        )
        try writeTestFile(
            "sbar.add(\"item\", \"clock\", {\n\tlabel = { string = \"12:00\" },\n\tupdate_freq = 10,\n})\n",
            to: root.appendingPathComponent("items/right/clock.lua")
        )

        let pairs = duplicates(in: root, threshold: 0.5)

        XCTAssertTrue(pairs.isEmpty)
    }

    func testAFileWithoutAnItemIsIgnored() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            "require(\"items/right/battery\")\n",
            to: root.appendingPathComponent("items/right/init.lua")
        )
        try writeTestFile(
            "return { red = \"0xffff0000\" }\n",
            to: root.appendingPathComponent("themes/colors.lua")
        )

        let signatures = DuplicateFinder().signatures(in: root)

        XCTAssertTrue(signatures.isEmpty)
    }

    func testTheScoreIsTheSameWhenTheTwoFilesChangePlaces() throws {
        let first = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let second = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)

        try writeTestFile(
            twoKeyFile(alias: "battery", icon: "battery"),
            to: first.appendingPathComponent("items/right/a.lua")
        )
        try writeTestFile(
            twoKeyFile(alias: "power", icon: "power"),
            to: first.appendingPathComponent("items/right/b.lua")
        )
        try writeTestFile(
            twoKeyFile(alias: "power", icon: "power"),
            to: second.appendingPathComponent("items/right/a.lua")
        )
        try writeTestFile(
            twoKeyFile(alias: "battery", icon: "battery"),
            to: second.appendingPathComponent("items/right/b.lua")
        )

        let firstScore = duplicates(in: first, threshold: 0.5).first?.score
        let secondScore = duplicates(in: second, threshold: 0.5).first?.score

        XCTAssertNotNil(firstScore)
        XCTAssertEqual(firstScore ?? 0, secondScore ?? 0, accuracy: 0.0001)
    }

    func testAPairIsOnlyReportedOnce() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            itemFile(alias: "battery", icon: "battery"),
            to: root.appendingPathComponent("items/right/battery.lua")
        )
        try writeTestFile(
            itemFile(alias: "power", icon: "battery"),
            to: root.appendingPathComponent("items/right/power.lua")
        )

        let pairs = duplicates(in: root, threshold: 0.8)

        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(Set(pairs.map(\.id)).count, pairs.count)
    }

    func testBackupsAndHiddenFilesAreNotRead() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            itemFile(alias: "battery", icon: "battery"),
            to: root.appendingPathComponent("items/right/battery.lua")
        )
        try writeTestFile(
            itemFile(alias: "power", icon: "battery"),
            to: root.appendingPathComponent("backups/.sketchybar-studio/items/right/battery.lua")
        )
        try writeTestFile(
            itemFile(alias: "power", icon: "battery"),
            to: root.appendingPathComponent(".hidden/secret.lua")
        )
        try writeTestFile(
            itemFile(alias: "power", icon: "battery"),
            to: root.appendingPathComponent("items/right/.secret.lua")
        )

        let signatures = DuplicateFinder().signatures(in: root)

        XCTAssertEqual(signatures.count, 1)
        XCTAssertEqual(signatures.first?.relativePath, "items/right/battery.lua")
        XCTAssertTrue(duplicates(in: root, threshold: 0.8).isEmpty)
    }

    func testAnEmptyDirectoryProducesNoPairs() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)

        let signatures = DuplicateFinder().signatures(in: root)
        let pairs = duplicates(in: root, threshold: 0.8)

        XCTAssertTrue(signatures.isEmpty)
        XCTAssertTrue(pairs.isEmpty)
    }

    func testAPairBelowTheThresholdIsNotReported() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            twoKeyFile(alias: "battery", icon: "battery"),
            to: root.appendingPathComponent("items/right/battery.lua")
        )
        try writeTestFile(
            twoKeyFile(alias: "power", icon: "power"),
            to: root.appendingPathComponent("items/right/power.lua")
        )

        XCTAssertTrue(duplicates(in: root, threshold: 0.9).isEmpty)
        XCTAssertEqual(duplicates(in: root, threshold: 0.75).count, 1)
    }

    func testAValueThatIsAnExpressionIsNotCompared() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            "sbar.add(\"item\", \"battery\", {\n\tposition = \"right\",\n\ticon = { color = colors.green },\n})\n",
            to: root.appendingPathComponent("items/right/battery.lua")
        )
        try writeTestFile(
            "sbar.add(\"item\", \"power\", {\n\tposition = \"right\",\n\ticon = { color = colors.red },\n})\n",
            to: root.appendingPathComponent("items/right/power.lua")
        )

        let signatures = DuplicateFinder().signatures(in: root)

        XCTAssertEqual(signatures.count, 2)
        XCTAssertEqual(signatures.first?.properties.keys.sorted() ?? [], ["position"])
    }

    func testRootHiddenSketchybarrcWithShellItemsIsReadAsShell() throws {
        // The root .sketchybarrc used to be dropped as a hidden file and
        // forced through the Lua parser, so a classic shell rc file and
        // its items were invisible to duplicate detection.
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            "sketchybar --add item one right\n"
                + "sketchybar --set one icon.font.size=12 label.color=0xffffffff\n",
            to: root.appendingPathComponent(".sketchybarrc")
        )
        try writeTestFile(
            "sketchybar --add item two right\n"
                + "sketchybar --set two icon.font.size=12 label.color=0xffffffff\n",
            to: root.appendingPathComponent("items/item2.sh")
        )

        let pairs = duplicates(in: root, threshold: 0.8)

        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.first.relativePath, ".sketchybarrc")
        XCTAssertEqual(pairs.first?.second.relativePath, "items/item2.sh")
    }

    func testShFileWithLuaContentIsNotReadAsLua() throws {
        // Canonical classification decides .sh files as shell, even when
        // the contents look like Lua.
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            itemFile(alias: "battery", icon: "battery"),
            to: root.appendingPathComponent("items/right/battery.lua")
        )
        try writeTestFile(
            itemFile(alias: "power", icon: "battery"),
            to: root.appendingPathComponent("items/right/power.sh")
        )

        let signatures = DuplicateFinder().signatures(in: root)

        XCTAssertEqual(signatures.map(\.relativePath), ["items/right/battery.lua"])
    }

    func testLuaFileWithTwoItemsMergesPropertiesAndJoinsAliases() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            "sbar.add(\"item\", \"one\", {\n\tposition = \"right\",\n\ticon = { string = \"a\" },\n})\n"
                + "sbar.add(\"item\", \"two\", {\n\ticon = { string = \"b\" },\n\tlabel = { string = \"t\" },\n})\n",
            to: root.appendingPathComponent("items/multi.lua")
        )

        let signatures = DuplicateFinder().signatures(in: root)

        XCTAssertEqual(signatures.count, 1)
        XCTAssertEqual(signatures.first?.alias, "one, two")
        XCTAssertEqual(
            signatures.first?.properties,
            ["position": "\"right\"", "icon.string": "\"b\"", "label.string": "\"t\""]
        )
    }

    func testShellFileWithTwoItemsMergesPropertiesAndJoinsAliases() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            "sketchybar --add item one right\n"
                + "sketchybar --set one icon.string=a position=right\n"
                + "sketchybar --add item two right\n"
                + "sketchybar --set two icon.string=b label.string=t\n",
            to: root.appendingPathComponent("items/multi.sh")
        )

        let signatures = DuplicateFinder().signatures(in: root)

        XCTAssertEqual(signatures.count, 1)
        XCTAssertEqual(signatures.first?.alias, "one, two")
        XCTAssertEqual(
            signatures.first?.properties,
            ["icon.string": "b", "position": "right", "label.string": "t"]
        )
    }

    // MARK: - Helpers

    /// The pairs of the config at a root, the way the view reads them:
    /// the signatures first, then the pairs.
    private func duplicates(in root: URL, threshold: Double) -> [DuplicateFinder.Pair] {
        let finder = DuplicateFinder()
        return finder.pairs(in: finder.signatures(in: root), threshold: threshold)
    }

    private func itemFile(alias: String, icon: String) -> String {
        "sbar.add(\"item\", \"\(alias)\", {\n"
            + "\tposition = \"right\",\n"
            + "\tpadding_left = 2,\n"
            + "\ticon = { string = \"\(icon)\", font = { size = 11 } },\n"
            + "})\n"
    }

    private func twoKeyFile(alias: String, icon: String) -> String {
        "sbar.add(\"item\", \"\(alias)\", {\n"
            + "\tposition = \"right\",\n"
            + "\ticon = { string = \"\(icon)\" },\n"
            + "})\n"
    }
}
