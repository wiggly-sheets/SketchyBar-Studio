import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the save review of the store.
///
/// The review shows what the write really does: the old side is the text the
/// app holds, because that is the base of the write.
@MainActor
final class StoreSaveReviewTests: XCTestCase {

    func testTheSaveReviewComparesAgainstTheLoadedText() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let fileURL = root.appendingPathComponent("items/clock.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let value = try XCTUnwrap(file.values.first)
        store.update(valueID: value.id, draftValue: "20")

        // Another program writes the file.
        try writeTestFile("width = 30\n", to: fileURL)

        let review = try XCTUnwrap(store.saveReview(for: file))

        // The old side of the diff is the text the app holds, which is the
        // base of the write, so the review does not show the edit of the
        // other program being reverted.
        XCTAssertEqual(review.base, "width = 10\n")
        XCTAssertEqual(review.contents, "width = 20\n")
        let hunks = DiffEngine.diff(old: review.base, new: review.contents)
        XCTAssertFalse(hunks.flatMap(\.lines).contains { $0.text.contains("30") })
        // The user is told that the file changed on disk.
        XCTAssertNotNil(review.notice)
    }

    func testTheSaveReviewHasNoNoticeWhenTheFileIsUnchanged() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioAuditFixBatchY", on: self)
        let fileURL = root.appendingPathComponent("items/clock.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let value = try XCTUnwrap(file.values.first)
        store.update(valueID: value.id, draftValue: "20")

        let review = try XCTUnwrap(store.saveReview(for: file))

        XCTAssertNil(review.notice)
        XCTAssertEqual(review.base, "width = 10\n")
        XCTAssertEqual(review.contents, "width = 20\n")
    }
}
