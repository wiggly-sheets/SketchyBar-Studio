import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the preview of the drafts of the store.
///
/// A draft of a value belongs to the text it was scanned from, so an edit
/// of the file under the app may not move it to another value or write it
/// past the end of the text.
@MainActor
final class StorePreviewDraftTests: XCTestCase {

    func testThePreviewSurvivesAFileThatShrankOnDisk() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let fileURL = root.appendingPathComponent("items/clock.lua")
        try writeTestFile("-- clock\nwidth = 10\nlabel = \"clock\"\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })

        // Another program writes a shorter file. The label moves to the
        // front, so the offset of its value is past the end of the new text.
        try writeTestFile("label = \"clock\"\n", to: fileURL)

        // The user opens the source editor and goes back to the controls.
        store.prepareSourceEditing(for: file)
        let reloaded = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let label = try XCTUnwrap(reloaded.values.first { $0.keyPath == "label" })
        store.update(valueID: label.id, draftValue: "time")

        // The preview is the file as it is on disk now, with the edit.
        XCTAssertEqual(store.effectiveContents(for: file), "label = \"time\"\n")
        // The user is told that the file changed on disk.
        XCTAssertTrue(store.statusMessage.contains("changed on disk"))
    }

    // MARK: - The offsets belong to the text they were scanned from

    /// The guard of the preview: the offsets of a value belong to the text
    /// it was scanned from, so they may only be used on that text.
    func testDraftsThatDoNotFitTheLoadedTextAreRefused() throws {
        let scanned = "-- clock\nwidth = 10\n"
        let value = makeValue(sourceSnapshot: scanned, start: 15, end: 17)

        // The text the value was scanned from is not the text of the file.
        XCTAssertFalse(SketchyBarStore.draftsFitBase([value], base: "width = 10\n"))
        // The value belongs to the text of the file.
        XCTAssertTrue(SketchyBarStore.draftsFitBase([value], base: scanned))

        // The offset of the value is past the end of the text.
        let tooLate = makeValue(sourceSnapshot: "width = 10\n", start: 40, end: 42)
        XCTAssertFalse(SketchyBarStore.draftsFitBase([tooLate], base: "width = 10\n"))

        // A value that was not edited does not matter.
        var unchanged = makeValue(sourceSnapshot: "other text\n", start: 7, end: 9)
        unchanged.draftValue = unchanged.originalValue
        XCTAssertTrue(SketchyBarStore.draftsFitBase([unchanged], base: "width = 10\n"))
    }

    /// A value that is not in the file any more is kept as a draft, but it
    /// is never written, so it does not stop the preview.
    func testADraftThatIsNotInTheFileAnyMoreDoesNotStopThePreview() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let fileURL = root.appendingPathComponent("items/clock.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let width = try XCTUnwrap(file.values.first { $0.keyPath == "width" })

        store.update(valueID: width.id, draftValue: "20")
        // The key is gone from the file, so the draft is kept but not
        // written.
        try writeTestFile("label = \"clock\"\n", to: fileURL)
        store.reload()

        let reloaded = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let missing = try XCTUnwrap(reloaded.values.first { $0.isMissingFromFile })
        XCTAssertEqual(missing.draftValue, "20")
        XCTAssertEqual(store.effectiveContents(for: file), "label = \"clock\"\n")
    }

    // MARK: - Helpers

    private func makeValue(sourceSnapshot: String, start: Int, end: Int) -> LuaEditableValue {
        LuaEditableValue(
            id: "value",
            fileURL: URL(fileURLWithPath: "/tmp/clock.lua"),
            keyPath: "width",
            lineNumber: 1,
            kind: .number,
            originalValue: "10",
            draftValue: "20",
            suggestedValues: [],
            valueStartOffset: start,
            valueEndOffset: end,
            sourceSnapshot: sourceSnapshot
        )
    }
}
