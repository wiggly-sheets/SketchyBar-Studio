import Foundation
@testable import SketchyBarStudio
import XCTest

final class SourceRegionsTests: XCTestCase {
    func testShellSingleQuotedBackslashEndsRegionAtClosingQuote() {
        let source = #"LABEL='C:\' DRAWING=on"# + "\n"

        let regions = SourceRegions.shellIgnoredRegions(in: source)

        // The quoted region covers 'C:\' (offsets 6..<11) and nothing after
        // it, so the DRAWING key that follows stays visible to the scanner.
        XCTAssertTrue(regions.contains { $0.start == 6 && $0.end == 11 })
        let drawingStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "DRAWING")!.lowerBound
        )
        XCTAssertFalse(regions.contains { $0.intersects(drawingStart, drawingStart + 1) })
    }

    func testLuaCodeRegionsCoverEscapedQuotesAndStopAtClosingQuote() {
        let source = #"label = "say \"hi\"", drawing = true"#

        let regions = SourceRegions.luaCodeRegions(in: source)

        let drawingStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "drawing")!.lowerBound
        )
        XCTAssertFalse(regions.contains { $0.intersects(drawingStart, drawingStart + 1) })
        // The quoted region runs from the opening quote through the
        // closing quote, past the escaped quotes inside it.
        let quoteStart = source.distance(
            from: source.startIndex,
            to: source.firstIndex(of: "\"")!
        )
        // Only the comma and the space sit between the closing quote
        // and the next key.
        XCTAssertTrue(regions.contains { $0.start == quoteStart && $0.end == drawingStart - 2 })
    }

    func testShellMultiLineDoubleQuotedRegionCoversContinuationLine() {
        let source = "LABEL=\"one\nDRAWING=inside\n\"\nDRAWING=on\n"

        let regions = SourceRegions.shellIgnoredRegions(in: source)

        let quoteStart = source.distance(
            from: source.startIndex,
            to: source.firstIndex(of: "\"")!
        )
        let insideStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "DRAWING=inside")!.lowerBound
        )
        let afterStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "DRAWING=on")!.lowerBound
        )
        // One region runs from the opening quote to the closing quote on
        // the third line, so the key on the continuation line is text.
        XCTAssertTrue(regions.contains { $0.start == quoteStart && insideStart > $0.start && insideStart < $0.end })
        XCTAssertTrue(regions.contains { $0.intersects(insideStart, insideStart + 1) })
        XCTAssertFalse(regions.contains { $0.intersects(afterStart, afterStart + 1) })
    }

    func testShellMultiLineSingleQuotedRegionCoversContinuationLine() {
        let source = "LABEL='one\nDRAWING=inside'\nDRAWING=on\n"

        let regions = SourceRegions.shellIgnoredRegions(in: source)

        let quoteStart = source.distance(
            from: source.startIndex,
            to: source.firstIndex(of: "'")!
        )
        let insideStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "DRAWING=inside")!.lowerBound
        )
        let afterStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "DRAWING=on")!.lowerBound
        )
        XCTAssertTrue(regions.contains { $0.start == quoteStart && insideStart > $0.start && insideStart < $0.end })
        XCTAssertTrue(regions.contains { $0.intersects(insideStart, insideStart + 1) })
        XCTAssertFalse(regions.contains { $0.intersects(afterStart, afterStart + 1) })
    }

    func testLuaLineCommentEndsAtCRLFAndLoneCR() {
        for source in ["-- comment\r\nrequire(\"items/x\")\r\n", "-- comment\rrequire(\"items/x\")\r"] {
            let regions = SourceRegions.luaCodeRegions(in: source)
            let requireStart = source.distance(
                from: source.startIndex,
                to: source.range(of: "require")!.lowerBound
            )

            // The comment region ends at the line ending (one Character
            // before `require`), so the call stays visible code.
            XCTAssertTrue(regions.contains { $0.start == 0 && $0.end == requireStart - 1 })
            XCTAssertFalse(regions.contains { $0.intersects(requireStart, requireStart + 1) })
        }
    }

    func testLuaCRLFDoesNotBreakLongBracketOrQuotedStringRegions() {
        let source = "-- c\r\nlocal a = [[one\r\ntwo]]\r\nlocal b = \"three\"\r\n"

        let regions = SourceRegions.luaCodeRegions(in: source)

        let insideStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "two")!.lowerBound
        )
        XCTAssertTrue(regions.contains { $0.intersects(insideStart, insideStart + 1) })
        let quotedStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "\"three\"")!.lowerBound
        )
        XCTAssertTrue(regions.contains { $0.start == quotedStart && $0.end == quotedStart + 7 })
    }

    func testLuaCodeRegionCoversContinuationLineOfMultiLineString() {
        // The Lua walk scans the whole text, so a quoted string keeps
        // its region across lines and a key inside it is text.
        let source = "label = \"one\ndrawing = inside\n\", drawing = true\n"

        let regions = SourceRegions.luaCodeRegions(in: source)

        let insideStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "drawing = inside")!.lowerBound
        )
        let afterStart = source.distance(
            from: source.startIndex,
            to: source.range(of: "drawing = true")!.lowerBound
        )
        XCTAssertTrue(regions.contains { $0.intersects(insideStart, insideStart + 1) })
        XCTAssertFalse(regions.contains { $0.intersects(afterStart, afterStart + 1) })
    }

    func testShellHeredocBodyIsIgnoredInCRLFAndLoneCRFiles() {
        for ending in ["\r\n", "\r"] {
            let source = "cat <<EOF\(ending)DRAWING=inside\(ending)EOF\(ending)DRAWING=on\(ending)"
            let regions = SourceRegions.shellIgnoredRegions(in: source)

            let insideStart = source.distance(
                from: source.startIndex,
                to: source.range(of: "DRAWING=inside")!.lowerBound
            )
            let afterStart = source.distance(
                from: source.startIndex,
                to: source.range(of: "DRAWING=on")!.lowerBound
            )
            XCTAssertTrue(regions.contains { $0.intersects(insideStart, insideStart + 1) },
                          "the heredoc body stays ignored")
            XCTAssertFalse(regions.contains { $0.intersects(afterStart, afterStart + 1) },
                           "the key after the terminator stays code")
        }
    }
}
