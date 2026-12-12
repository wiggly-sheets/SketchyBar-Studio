import Foundation
@testable import SketchyBarStudio
import XCTest

final class QuotedStringTests: XCTestCase {
    func testIsQuoted() {
        XCTAssertTrue(QuotedString.isQuoted("\"abc\""))
        XCTAssertTrue(QuotedString.isQuoted("'abc'"))
        XCTAssertFalse(QuotedString.isQuoted("abc"))
        XCTAssertFalse(QuotedString.isQuoted("\"abc'"))
        XCTAssertFalse(QuotedString.isQuoted(""))
    }

    func testUnquoted() {
        XCTAssertEqual(QuotedString.unquoted("\"abc\""), "abc")
        XCTAssertEqual(QuotedString.unquoted("'abc'"), "abc")
        XCTAssertEqual(QuotedString.unquoted("abc"), "abc")
        XCTAssertEqual(QuotedString.unquoted("\"abc'"), "\"abc'")
        XCTAssertEqual(QuotedString.unquoted(""), "")
        // A lone quote character is not a quoted string.
        XCTAssertEqual(QuotedString.unquoted("\""), "\"")
        XCTAssertFalse(QuotedString.isQuoted("\""))
        XCTAssertTrue(QuotedString.isQuoted("\"\""))
        XCTAssertEqual(QuotedString.unquoted("\"\""), "")
    }

    func testValueRulesDelegatesToQuotedString() {
        for value in ["\"abc\"", "'a b'", "plain", "\"abc'", "", "\""] {
            XCTAssertEqual(SketchyBarValueRules.unquoted(value), QuotedString.unquoted(value), value)
            XCTAssertEqual(SketchyBarValueRules.isQuoted(value), QuotedString.isQuoted(value), value)
        }
    }

    func testIconParseStillStripsQuotes() {
        XCTAssertEqual(SketchyBarIcon.parse("\"sf.clock\"").symbolName, "clock")
        XCTAssertEqual(SketchyBarIcon.parse("'sf.clock'").symbolName, "clock")
    }

    func testLanguageFallbackForUnknownExtension() {
        let lua = "#!/usr/bin/env lua\nrequire(\"items\")"
        let shell = "#!/bin/bash\nsketchybar --set foo label=hi"
        XCTAssertEqual(SourceSyntaxHighlighter.language(for: URL(fileURLWithPath: "/tmp/config.txt"), contents: lua), .lua)
        XCTAssertEqual(SourceSyntaxHighlighter.language(for: URL(fileURLWithPath: "/tmp/config.txt"), contents: shell), .shell)
        XCTAssertEqual(SourceSyntaxHighlighter.language(for: URL(fileURLWithPath: "/tmp/.sketchybarrc"), contents: lua), .lua)
    }
}
