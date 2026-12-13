import Foundation
@testable import SketchyBarStudio
import XCTest

final class QuotedStringScannerTests: XCTestCase {
    func testShellSingleQuotedBackslashDoesNotEscapeClosingQuote() {
        // In shell single quotes a backslash is literal, so 'C:\' closes
        // at its final quote and the text after it stays outside the string.
        let characters = Array(#"'C:\' DRAWING=on"#)

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "'")

        XCTAssertEqual(end, 5)
        XCTAssertEqual(String(characters[end..<characters.count]), " DRAWING=on")
    }

    func testShellSingleQuotedStringEndsAtNextSingleQuote() {
        let characters = Array(#"'a\'b'"#)

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "'")

        XCTAssertEqual(end, 4)
    }

    func testShellSingleQuotedStringWithoutClosingQuoteCoversRest() {
        let characters = Array(#"'C:\"#)

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "'")

        XCTAssertEqual(end, characters.count)
    }

    func testShellDoubleQuotedEscapedQuoteDoesNotEndString() {
        let characters = Array(#""say \"hi\" there" DRAWING=on"#)

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "\"")

        XCTAssertEqual(end, 18)
        XCTAssertEqual(String(characters[end..<characters.count]), " DRAWING=on")
    }

    func testShellDoubleQuotedBackslashBeforeOrdinaryCharacterIsLiteral() {
        // \t is not a shell escape inside double quotes, so the backslash
        // is literal text and the quote after p closes the string.
        let characters = Array(#""C:\tmp" DRAWING=on"#)

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "\"")

        XCTAssertEqual(end, 8)
        XCTAssertEqual(String(characters[end..<characters.count]), " DRAWING=on")
    }

    func testShellDoubleQuotedEscapedBackslashLetsQuoteClose() {
        let characters = Array(#""C:\\" DRAWING=on"#)

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "\"")

        XCTAssertEqual(end, 6)
        XCTAssertEqual(String(characters[end..<characters.count]), " DRAWING=on")
    }

    func testLuaEscapedQuoteDoesNotEndDoubleQuotedString() {
        let characters = Array(#""say \"hello\" at C:\\tmp" drawing = true"#)

        let end = QuotedStringScanner.endOfQuotedString(characters, from: 0, quote: "\"")

        XCTAssertEqual(String(characters[end..<characters.count]), " drawing = true")
    }

    func testLuaEscapedQuoteDoesNotEndSingleQuotedString() {
        // The generic walk keeps the Lua rule: \' does not end the string.
        let characters = Array(#"'a\'b' rest"#)

        let end = QuotedStringScanner.endOfQuotedString(characters, from: 0, quote: "'")

        XCTAssertEqual(String(characters[end..<characters.count]), " rest")
    }

    func testShellDoubleQuotedBackslashNewlineDoesNotEndString() {
        let characters = Array("\"one\\\ntwo\" DRAWING=on")

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "\"")

        XCTAssertEqual(String(characters[end..<characters.count]), " DRAWING=on")
    }

    func testShellDoubleQuotedEscapeSet() {
        let escapes: [Character] = ["$", "`", "\"", "\\", "\n", "\r", "\r\n"]
        for character in escapes {
            XCTAssertTrue(QuotedStringScanner.isShellDoubleQuotedEscape(character), "\(character)")
        }
        let literals: [Character] = ["t", "'", "a", " ", "\u{85}", "\u{2028}", "\u{2029}"]
        for character in literals {
            XCTAssertFalse(QuotedStringScanner.isShellDoubleQuotedEscape(character), "\(character)")
        }
    }

    func testShellLineEndingSet() {
        for character: Character in ["\n", "\r", "\r\n"] {
            XCTAssertTrue(QuotedStringScanner.isShellLineEnding(character))
        }
        for character: Character in ["\u{85}", "\u{2028}", "\u{2029}", " ", "a"] {
            XCTAssertFalse(QuotedStringScanner.isShellLineEnding(character))
        }
    }

    func testShellDoubleQuotedBackslashCRLFDoesNotEndString() {
        let characters = Array("\"one\\\r\ntwo\" DRAWING=on")

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "\"")

        XCTAssertEqual(String(characters[end..<characters.count]), " DRAWING=on")
    }

    func testShellDoubleQuotedBackslashBeforeUnicodeLineSeparatorIsLiteral() {
        // U+2028 is not a shell line ending, so the backslash before it
        // is literal text and the quote after b closes the string.
        let characters = Array("\"a\\\u{2028}b\" DRAWING=on")

        let end = QuotedStringScanner.endOfShellQuotedString(characters, from: 0, quote: "\"")

        XCTAssertEqual(String(characters[end..<characters.count]), " DRAWING=on")
    }
}
