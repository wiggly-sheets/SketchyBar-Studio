import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the undo of the file writes of the store.
///
/// A write is undone only when the file on disk is the file the write made,
/// so the undo never overwrites the work of another program.
@MainActor
final class StoreFileUndoTests: XCTestCase {

    private let itemContents = "local clock = sbar.add(\"item\", \"clock\", {\n\tposition = \"right\",\n})\n"

    // MARK: - Undo of a creation

    func testUndoingACreationChangesNothingWhenTheFileChangedOnDisk() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let loaderURL = root.appendingPathComponent("init.lua")
        try writeTestFile("require(\"items.first\")\n", to: loaderURL)
        let store = try makeTestStore(configRoot: root)
        let url = root.appendingPathComponent("items/right/clock.lua")
        XCTAssertTrue(store.createItemFile(contents: itemContents, at: url))
        XCTAssertTrue(store.insertLoaderLine("require(\"items.right.clock\")", into: loaderURL, forItemFile: url))
        let loaderBefore = try Data(contentsOf: loaderURL)

        // Another program writes the created file.
        try writeTestFile("changed on disk\n", to: url)

        XCTAssertFalse(store.removeCreatedItemFile(at: url, contents: itemContents))

        // Nothing was changed: the loader line is still there and the file
        // is still there.
        XCTAssertEqual(try Data(contentsOf: loaderURL), loaderBefore)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "changed on disk\n")
        XCTAssertTrue(store.statusMessage.contains("Undo failed"))
    }

    func testTheRefusedUndoOfACreationStaysOnTheStack() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let loaderURL = root.appendingPathComponent("init.lua")
        try writeTestFile("require(\"items.first\")\n", to: loaderURL)
        let store = try makeTestStore(configRoot: root)
        let url = root.appendingPathComponent("items/right/clock.lua")
        XCTAssertTrue(store.createItemFile(contents: itemContents, at: url))
        XCTAssertTrue(store.insertLoaderLine("require(\"items.right.clock\")", into: loaderURL, forItemFile: url))

        // Another program writes the created file.
        try writeTestFile("changed on disk\n", to: url)

        store.undo()
        store.undo()

        // The file was not removed, and the step stays on the stack.
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(store.canUndo)
        XCTAssertTrue(store.statusMessage.contains("Undo failed"))
    }

    // MARK: - Undo of an overwrite

    func testUndoingAnOverwritePutsTheOriginalBytesBack() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let url = root.appendingPathComponent("items/clock.lua")
        // A file that is not valid UTF-8.
        let original = Data([0x77, 0x69, 0x64, 0x74, 0x68, 0x3D, 0x20, 0xFF, 0xFE, 0x0A])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: url)
        let store = try makeTestStore(configRoot: root)

        XCTAssertTrue(store.createItemFile(contents: "width = 10\n", at: url, overwrite: true))
        XCTAssertEqual(try Data(contentsOf: url), Data("width = 10\n".utf8))

        store.undo()

        // The bytes of the file that was replaced are back.
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testAFileThatCannotBeReadIsNotReplaced() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let url = root.appendingPathComponent("items/clock.lua")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: url,
            withDestinationURL: root.appendingPathComponent("items/missing.lua")
        )
        let store = try makeTestStore(configRoot: root)

        // A file whose bytes cannot be read is never replaced, because such
        // a change could never be undone.
        XCTAssertFalse(store.createItemFile(contents: "width = 10\n", at: url, overwrite: true))
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: url.path))
        XCTAssertTrue(store.statusMessage.contains("Could not read"))
    }

    // MARK: - A step whose value is gone does not block the history

    func testTheHistoryAdvancesAfterAnExternalEdit() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let fileURL = root.appendingPathComponent("items/clock.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let value = try XCTUnwrap(file.values.first)

        // Undo: the step is dropped instead of blocking the history.
        store.update(valueID: value.id, draftValue: "20")
        try writeTestFile("-- a comment\nwidth = 10\n", to: fileURL)
        store.reload()
        store.undo()
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.statusMessage.contains("dropped"))

        // Redo: the same for a step that was undone before the edit.
        let reloaded = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let reloadedValue = try XCTUnwrap(reloaded.values.first)
        store.update(valueID: reloadedValue.id, draftValue: "20")
        store.undo()
        XCTAssertTrue(store.canRedo)

        try writeTestFile("-- another comment\nwidth = 10\n", to: fileURL)
        store.reload()
        store.redo()
        XCTAssertFalse(store.canRedo)
        XCTAssertTrue(store.statusMessage.contains("dropped"))
    }
}
