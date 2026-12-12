import Foundation
@testable import SketchyBarStudio
import XCTest

final class ShellConfigScannerTests: XCTestCase {
    func testShellScannerSeesKeyAfterSingleQuotedBackslashValue() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("label.sh")
        try writeTestFile(#"LABEL='C:\' DRAWING=on"# + "\n", to: fileURL)

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["LABEL", "DRAWING"])
        XCTAssertEqual(values.first?.draftValue, "C:\\")
        // A boolean option is shown in its canonical form, as the Lua scanner does.
        XCTAssertEqual(values.last?.draftValue, "true")
    }

    func testShellScannerIgnoresKeyInsideMultiLineDoubleQuotedString() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("multiline-double-quoted.sh")
        try writeTestFile("LABEL=\"one\nDRAWING=inside\n\"\nDRAWING=on\n", to: fileURL)

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        // The DRAWING on the continuation line is text inside the
        // string, so only the real key after the closing quote is
        // offered.
        let drawings = values.filter { $0.keyPath == "DRAWING" }
        XCTAssertEqual(values.map(\.keyPath), ["LABEL", "DRAWING"])
        XCTAssertEqual(drawings.count, 1)
        XCTAssertEqual(drawings.first?.draftValue, "true")
    }

    func testShellScannerIgnoresKeyInsideMultiLineSingleQuotedString() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("multiline-single-quoted.sh")
        try writeTestFile("LABEL='one\nDRAWING=inside'\nDRAWING=on\n", to: fileURL)

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        let drawings = values.filter { $0.keyPath == "DRAWING" }
        XCTAssertEqual(values.map(\.keyPath), ["LABEL", "DRAWING"])
        XCTAssertEqual(drawings.count, 1)
        XCTAssertEqual(drawings.first?.draftValue, "true")
    }

    func testShellScannerSeesKeyAfterClosingQuoteOnSameLine() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("after-closing-quote.sh")
        try writeTestFile("LABEL=\"one\ninside\" DRAWING=on\n", to: fileURL)

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["LABEL", "DRAWING"])
    }

    func testShellScannerTreatsBackslashNewlineInDoubleQuotesAsEscape() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("continuation.sh")
        try writeTestFile("LABEL=\"one\\\ntwo\" DRAWING=on\n", to: fileURL)

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["LABEL", "DRAWING"])
        XCTAssertEqual(values.first?.draftValue, "one\ntwo")
        XCTAssertEqual(values.last?.lineNumber, 2)
    }

    func testShellScannerIgnoresKeyInsideHeredocInCRLFFile() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("heredoc-crlf.sh")
        try writeTestFile("sketchybar --add item clock right <<EOF\r\nDRAWING=inside\r\nEOF\r\nDRAWING=on\r\n", to: fileURL)

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["DRAWING"])
        XCTAssertEqual(values.first?.draftValue, "true")
    }

    func testShellParserCountsCRLFAndLoneCRAsLineEnds() {
        for ending in ["\r\n", "\r"] {
            let source = "sketchybar --add item clock right\(ending)sketchybar --set clock label=a\\\(ending)b\(ending)height=99\(ending)"
            let result = ShellConfigCommandParser.parse(in: source)

            let clock = result.items.first { $0.alias == "clock" }
            XCTAssertEqual(clock?.values.map(\.keyPath), ["label"])
            XCTAssertEqual(clock?.values.first?.value, "ab")
        }
    }
}
