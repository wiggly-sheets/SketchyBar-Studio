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

    func testShellScannerRoutesExtensionlessCRLFLuaFileToTheLuaScanner() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("sketchybarrc")
        let contents = "-- clock\r\nlocal helpers = require(\"helpers\")\r\nlocal t = { label = \"a\" }\r\n"
        try writeTestFile(contents, to: fileURL)
        let scanner = ShellConfigScanner()

        XCTAssertNotNil(scanner.redirectedScanner(at: fileURL, contents: contents))
        XCTAssertNotNil(scanner.redirectedScanner(contents: contents))
        XCTAssertEqual(scanner.scan(fileURL: fileURL).map(\.keyPath), ["label"])
    }

    func testBarPropertyAfterSingleQuotedBackslashValueKeepsItsBarKeyAndEndsAtSeparator() {
        let scanner = ShellConfigScanner()
        let fileURL = URL(fileURLWithPath: "/tmp/bar.sh")

        // The backslash stays literal in single quotes, so the string
        // `'C:\'` closes at its final quote and no separator follows it
        // before `margin`.
        let withoutSeparator = scanner.scan(
            fileURL: fileURL,
            contents: "sketchybar --bar label='C:\\' margin=4\n"
        )
        XCTAssertEqual(withoutSeparator.first { $0.keyPath.hasSuffix("margin") }?.keyPath, "bar.margin")
        XCTAssertEqual(withoutSeparator.first { $0.keyPath.hasSuffix("label") }?.draftValue, "C:\\")

        // A separator after the closing quote ends the bar command, so
        // the key after it is a plain item key again.
        let withSeparator = scanner.scan(
            fileURL: fileURL,
            contents: "sketchybar --bar label='C:\\'; margin=4\n"
        )
        XCTAssertEqual(withSeparator.first { $0.keyPath.hasSuffix("margin") }?.keyPath, "margin")
    }

    func testBarPropertyAfterDoubleQuotedEscapedQuoteStaysABarKey() {
        // An escaped quote does not close the string, so the semicolon
        // inside it is no command separator and `margin` stays a bar key.
        let values = ShellConfigScanner().scan(
            fileURL: URL(fileURLWithPath: "/tmp/bar.sh"),
            contents: "sketchybar --bar label=\"a\\\";b\" margin=4\n"
        )

        XCTAssertEqual(values.first { $0.keyPath.hasSuffix("margin") }?.keyPath, "bar.margin")
    }

    func testShellScannerTreatsBackslashCRLFInDoubleQuotesAsEscape() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("continuation-crlf.sh")
        try writeTestFile("LABEL=\"one\\\r\ntwo\" DRAWING=on\r\n", to: fileURL)

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["LABEL", "DRAWING"])
        // The logical line joins physical lines with LF, so compare the
        // draft with CRLF folded; the point is the backslash is gone.
        XCTAssertEqual(values.first?.draftValue.replacingOccurrences(of: "\r\n", with: "\n"), "one\ntwo")
        XCTAssertEqual(values.first?.draftValue.contains("\\"), false)
        XCTAssertEqual(values.last?.lineNumber, 2)
    }

    func testShellParserTreatsBackslashLineEndingsInDoubleQuotesAsEscapes() {
        for ending in ["\r\n", "\r"] {
            let source = "sketchybar --add item clock right\(ending)sketchybar --set clock label=\"a\\\(ending)b\"\(ending)"
            let result = ShellConfigCommandParser.parse(in: source)

            let clock = result.items.first { $0.alias == "clock" }
            XCTAssertEqual(clock?.values.map(\.keyPath), ["label"])
            XCTAssertEqual(clock?.values.first?.value, "a\(ending)b")
        }
    }

    func testShellParserDoesNotTreatUnicodeLineSeparatorAsContinuation() {
        // U+2028 is not a shell line ending, so the backslash before it
        // is an ordinary escape inside the word and the separator stays
        // in the value instead of continuing the line.
        let source = "sketchybar --add item clock right\nsketchybar --set clock label=a\\\u{2028}b\nheight=99\n"
        let result = ShellConfigCommandParser.parse(in: source)

        let clock = result.items.first { $0.alias == "clock" }
        XCTAssertEqual(clock?.values.map(\.keyPath), ["label"])
        XCTAssertEqual(clock?.values.first?.value, "a\u{2028}b")
    }
}
