import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the guards of the writes of the store.
///
/// A write stays inside the config root, follows the symlinks of the root
/// itself, and never touches a loader file that has a source draft.
@MainActor
final class StoreWriteSafetyTests: XCTestCase {

    private let itemContents = "local clock = sbar.add(\"item\", \"clock\", {\n\tposition = \"right\",\n})\n"

    // MARK: - The root

    func testCreatingAFileInAFolderThatPointsOutsideTheRootIsRefused() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let outside = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("items"),
            withDestinationURL: outside
        )
        let store = try makeTestStore(configRoot: root)
        let url = root.appendingPathComponent("items/right/clock.lua")

        XCTAssertFalse(store.createItemFile(contents: itemContents, at: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("right/clock.lua").path))
        XCTAssertTrue(store.statusMessage.contains("Refusing to write outside"))
    }

    func testCreatingAFileInASymlinkedRootIsAllowed() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let link = root.deletingLastPathComponent().appendingPathComponent("link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        let store = try makeTestStore(configRoot: link)
        let url = link.appendingPathComponent("items/right/clock.lua")

        XCTAssertTrue(store.createItemFile(contents: itemContents, at: url))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("items/right/clock.lua").path))
    }

    // MARK: - The loader draft

    func testAddingALoaderLineIsRefusedWhenTheLoaderHasASourceDraft() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let loaderURL = root.appendingPathComponent("init.lua")
        try writeTestFile("require(\"items.first\")\n", to: loaderURL)
        let store = try makeTestStore(configRoot: root)
        let loaderFile = try XCTUnwrap(store.files.first { $0.url == loaderURL })
        store.prepareSourceEditing(for: loaderFile)
        store.updateSourceContents("require(\"items.first\")\n-- a draft\n", for: loaderFile)
        let before = try Data(contentsOf: loaderURL)

        XCTAssertFalse(store.insertLoaderLine(
            "require(\"items.right.clock\")",
            into: loaderURL,
            forItemFile: root.appendingPathComponent("items/right/clock.lua")
        ))

        // The loader file was not written.
        XCTAssertEqual(try Data(contentsOf: loaderURL), before)
        XCTAssertTrue(store.statusMessage.contains("source draft"))
    }
}
