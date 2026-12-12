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
}
