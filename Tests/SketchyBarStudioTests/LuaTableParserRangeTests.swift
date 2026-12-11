import AppKit
import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the ranges the Lua table parser reports.
///
/// Every range is an offset in characters, so a config with multi-byte text
/// is read correctly.
final class LuaTableParserRangeTests: XCTestCase {

    func testEveryRangeOfTheParserIsACharacterOffset() throws {
        let source = """
        local clock = sbar.add("item", "clock", {
        \tposition = "right",
        \ticon = { font = { size = 12 } },
        \tlabel = colors.red,
        \tempty =
        })
        """
        let characters = Array(source)
        let parsed = LuaTableParser.parse(source: source)

        XCTAssertFalse(parsed.tables.isEmpty)
        for table in parsed.tables {
            assertRange(table.range, in: characters.count)

            for entry in table.entries {
                assertRange(entry.keyRange, in: characters.count)
                assertRange(entry.valueRange, in: characters.count)

                XCTAssertGreaterThanOrEqual(
                    entry.valueRange.start,
                    entry.keyRange.end,
                    "the value of \(entry.path) must come after its key"
                )
                XCTAssertEqual(
                    String(characters[entry.valueRange.start..<entry.valueRange.end]),
                    entry.text,
                    "the range of \(entry.path) does not point at its text"
                )
            }
        }

        for call in parsed.calls {
            assertRange(call.range, in: characters.count)
        }
    }

    // MARK: - Helpers

    private func assertRange(
        _ range: LuaSourceRange,
        in count: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertGreaterThanOrEqual(range.start, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(range.end, count, "the range is outside the file", file: file, line: line)
        XCTAssertLessThanOrEqual(range.start, range.end, "the range runs backwards", file: file, line: line)
    }
}
