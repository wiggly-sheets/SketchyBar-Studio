import Foundation
@testable import SketchyBarStudio
import XCTest

final class ConfigBackupTests: XCTestCase {
    func testBackupMirrorsRelativePathUnderBackupsFolder() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let fileURL = root
            .appendingPathComponent("items")
            .appendingPathComponent("left")
            .appendingPathComponent("battery.lua")
        try writeTestFile("battery_width = 42\n", to: fileURL)

        let backupURL = try ConfigBackupService().backup(fileURL: fileURL, rootURL: root)

        XCTAssertEqual(
            backupURL.path,
            root.appendingPathComponent("backups/.sketchybar-studio/items/left/battery.lua").path
        )
        XCTAssertEqual(try String(contentsOf: backupURL, encoding: .utf8), "battery_width = 42\n")
    }

    func testConfigLocatorSkipsABackupFolderAtEveryDepth() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let itemURL = root.appendingPathComponent("items/left/battery.lua")
        let rootBackupURL = root.appendingPathComponent("backups/items/left/battery.lua")
        let nestedBackupURL = root.appendingPathComponent("items/backups/old.lua")
        try writeTestFile("battery_width = 42\n", to: itemURL)
        try writeTestFile("battery_width = 10\n", to: rootBackupURL)
        try writeTestFile("battery_width = 10\n", to: nestedBackupURL)

        let files = SketchyBarConfigLocator().configFiles(in: root)

        XCTAssertEqual(files.map { $0.standardizedFileURL.path }, [itemURL.standardizedFileURL.path])
    }

    func testActivationLookupScansEntrypointsOnceAndFindsActiveAndInactiveItems() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let batteryURL = root.appendingPathComponent("items/battery.lua")
        let clockURL = root.appendingPathComponent("items/clock.lua")
        try writeTestFile("width = 42\n", to: batteryURL)
        try writeTestFile("width = 10\n", to: clockURL)
        try writeTestFile("require(\"items.battery\")\n-- require(\"items.clock\")\n", to: root.appendingPathComponent("init.lua"))

        let references = ConfigActivationService().references(for: [batteryURL, clockURL], rootURL: root)

        XCTAssertEqual(references[batteryURL.path]?.lineNumber, 1)
        XCTAssertEqual(references[batteryURL.path]?.isActive, true)
        XCTAssertEqual(references[clockURL.path]?.lineNumber, 2)
        XCTAssertEqual(references[clockURL.path]?.isActive, false)
    }

    func testActivationLookupRecognizesLuaRequireWithoutParentheses() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let batteryURL = root.appendingPathComponent("items/battery.lua")
        try writeTestFile("width = 42\n", to: batteryURL)
        try writeTestFile("require \"items.battery\"\n", to: root.appendingPathComponent("init.lua"))

        let references = ConfigActivationService().references(for: [batteryURL], rootURL: root)

        XCTAssertEqual(references[batteryURL.path]?.lineNumber, 1)
        XCTAssertEqual(references[batteryURL.path]?.isActive, true)
    }

    func testActivationLookupPrefersLongestMatchingToken() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioTests", on: self)
        let spaceURL = root.appendingPathComponent("items/space.lua")
        let spacesURL = root.appendingPathComponent("items/spaces.lua")
        try writeTestFile("width = 42\n", to: spaceURL)
        try writeTestFile("width = 10\n", to: spacesURL)
        try writeTestFile("require(\"items.spaces\")\nrequire(\"items.space\")\n", to: root.appendingPathComponent("init.lua"))

        let references = ConfigActivationService().references(for: [spaceURL, spacesURL], rootURL: root)

        XCTAssertEqual(references[spacesURL.path]?.lineNumber, 1)
        XCTAssertEqual(references[spaceURL.path]?.lineNumber, 2)
    }
}
