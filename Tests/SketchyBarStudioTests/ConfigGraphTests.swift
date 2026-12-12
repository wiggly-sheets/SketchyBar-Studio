import Foundation
@testable import SketchyBarStudio
import XCTest

final class ConfigGraphTests: XCTestCase {
    func testReachableChainIsReachableAndHasNoOrphans() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"items/left/clock\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("require(\"helpers/icons\")\n", to: root.appendingPathComponent("items/left/clock.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("helpers/icons.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertEqual(
            report.reachableFiles.map { $0.lastPathComponent }.sorted(),
            ["clock.lua", "icons.lua", "init.lua"]
        )
        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
        XCTAssertTrue(report.cycles.isEmpty)
    }

    func testMissingTargetIsReportedWithTheLineNumber() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(
            "-- items\nrequire(\"items/left/gone\")\n",
            to: root.appendingPathComponent("init.lua")
        )

        let report = ConfigGraphService().report(for: root)

        XCTAssertEqual(report.missingTargets.count, 1)
        XCTAssertEqual(report.missingTargets.first?.from.lastPathComponent, "init.lua")
        XCTAssertEqual(report.missingTargets.first?.line, 2)
        XCTAssertEqual(report.missingTargets.first?.target, "items/left/gone")
    }

    func testBareNameDoesNotReachANestedFile() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"clock\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/left/clock.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertEqual(report.orphanFiles.map { $0.lastPathComponent }, ["clock.lua"])
        XCTAssertEqual(report.missingTargets.map(\.target), ["clock"])
    }

    func testSlashNameReachesANestedFile() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"items/left/clock\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/left/clock.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
    }

    func testDottedNameReachesANestedFile() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"items.left.clock\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/left/clock.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
    }

    func testBareNameReachesAFileInTheConfigRoot() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"clock\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("clock.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
    }

    func testRequireCycleIsReportedOnce() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"a\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("require(\"b\")\n", to: root.appendingPathComponent("a.lua"))
        try writeTestFile("require(\"a\")\n", to: root.appendingPathComponent("b.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertEqual(report.cycles.count, 1)
        XCTAssertEqual(report.cycles.first?.map { $0.lastPathComponent }.sorted(), ["a.lua", "b.lua"])
    }

    func testBackupsAndHiddenFilesAreNotOrphans() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("return {}\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("backups/old.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("backups/.sketchybar-studio/old.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/backups/old.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent(".hidden.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent(".hidden/item.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
    }

    func testModuleFolderWithAnInitFileIsReached() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"items\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("require(\"items.left.clock\")\n", to: root.appendingPathComponent("items/init.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/left/clock.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
    }

    func testModuleThatSketchyBarBringsItselfIsNotAMissingTarget() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("sbar = require(\"sketchybar\")\n", to: root.appendingPathComponent("init.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.missingTargets.isEmpty)
    }

    func testModuleListInASetupTableIsReached() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"setups\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("return { items = { \"items.left.clock\" } }\n", to: root.appendingPathComponent("setups.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/left/clock.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
    }

    func testRequireWithAComputedNameIsReportedAsDynamic() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"items\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("for _, module in ipairs(items) do require(module) end\n", to: root.appendingPathComponent("items/init.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertEqual(report.dynamicRequireFiles.map { $0.lastPathComponent }, ["init.lua"])
    }

    func testShellLoaderLineIsFollowed() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("source items/left/clock.sh\n", to: root.appendingPathComponent("init.sh"))
        try writeTestFile("echo hi\n", to: root.appendingPathComponent("items/left/clock.sh"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
    }

    func testEmptyDirectoryProducesAnEmptyReport() throws {        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.entrypoints.isEmpty)
        XCTAssertTrue(report.edges.isEmpty)
        XCTAssertTrue(report.reachableFiles.isEmpty)
        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
        XCTAssertTrue(report.cycles.isEmpty)
    }

    func testSymlinkedFileIsReadOnlyOnce() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"alias\")\nrequire(\"items/left/clock\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/left/clock.lua"))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("alias.lua"),
            withDestinationURL: root.appendingPathComponent("items/left/clock.lua")
        )

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertEqual(report.reachableFiles.count, 2)
    }

    func testAThousandFilesAreAnalyzed() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let items = root.appendingPathComponent("items")
        try FileManager.default.createDirectory(at: items, withIntermediateDirectories: true)
        for index in 0..<999 {
            try writeTestFile("return {}\n", to: items.appendingPathComponent("item\(index).lua"))
        }
        try writeTestFile("require(\"items/item0\")\n", to: root.appendingPathComponent("init.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertEqual(report.orphanFiles.count, 998)
    }

    func testAShellLoaderWithTheConfigDirVariableReachesItsFile() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile(". \"${CONFIG_DIR}/items/clock.sh\"\n", to: root.appendingPathComponent("sketchybarrc"))
        try writeTestFile("sketchybar --add item clock right\n", to: root.appendingPathComponent("items/clock.sh"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertEqual(report.reachableFiles.map { $0.lastPathComponent }.sorted(),
                       ["clock.sh", "sketchybarrc"])
        XCTAssertTrue(report.orphanFiles.isEmpty)
    }
    func testAbsoluteLoaderTargetMatchesTheRootRegardlessOfCase() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/clock.lua"))
        try writeTestFile("require(\"\(root.path.uppercased())/items/clock\")\n", to: root.appendingPathComponent("init.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.missingTargets.isEmpty)
        XCTAssertEqual(report.reachableFiles.map { $0.lastPathComponent }.sorted(),
                       ["clock.lua", "init.lua"])
    }

    func testLoaderTargetEscapingTheRootToAnExistingFileIsExternal() throws {
        let base = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let root = base.appendingPathComponent("config")
        try writeTestFile("source items/../../outside.sh\n", to: root.appendingPathComponent("init.sh"))
        try writeTestFile("echo outside\n", to: base.appendingPathComponent("outside.sh"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.edges.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
        XCTAssertEqual(report.reachableFiles.map { $0.lastPathComponent }, ["init.sh"])
    }

    func testLoaderTargetEscapingTheRootToAMissingFileIsNotMissing() throws {
        let base = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let root = base.appendingPathComponent("config")
        try writeTestFile("source items/../../outside.sh\n", to: root.appendingPathComponent("init.sh"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.edges.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
    }

    func testLoaderTargetWithDotDotThatStaysInsideTheRootIsFollowed() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("source items/../items/clock.sh\n", to: root.appendingPathComponent("init.sh"))
        try writeTestFile("echo hi\n", to: root.appendingPathComponent("items/clock.sh"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
    }

    func testShellLoaderLineNumberAccountsForCRLF() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("# comment\r\n\r\nsource missing.sh\r\n", to: root.appendingPathComponent("init.sh"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertEqual(report.missingTargets.count, 1)
        XCTAssertEqual(report.missingTargets.first?.line, 3)
    }

    func testLoaderTargetWithHexEscapesReachesItsFile() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        try writeTestFile("require(\"items\\x2fleft\\x2fclock\")\n", to: root.appendingPathComponent("init.lua"))
        try writeTestFile("return {}\n", to: root.appendingPathComponent("items/left/clock.lua"))

        let report = ConfigGraphService().report(for: root)

        XCTAssertTrue(report.orphanFiles.isEmpty)
        XCTAssertTrue(report.missingTargets.isEmpty)
    }
}
