import Foundation

/// Walks a quoted string of a config source.
///
/// Two dialects exist. The generic walk (`endOfQuotedString` on
/// `[Character]`) is escape-aware for every quote: a backslash skips
/// the character after it, so an escaped quote or an escaped backslash
/// never ends the string. That is the rule of Lua and Swift strings,
/// and the Lua callers keep it.
///
/// The shell walk (`endOfShellQuotedString`) follows the shell rules.
/// Inside single quotes a backslash is literal, so the next single
/// quote always ends the string and `'C:\'` closes at its final
/// quote. Inside double quotes a backslash escapes only `$`, the
/// backtick, `"`, `\` and a newline; before any other character the
/// backslash is literal and the next character is ordinary text.
///
/// A string that is never closed covers the rest of the text.
enum QuotedStringScanner {
    /// The index after the quoted string that starts at `start`, whose
    /// opening quote is `quote`. A backslash skips the character after
    /// it (the Lua and Swift rule).
    static func endOfQuotedString(_ characters: [Character], from start: Int, quote: Character) -> Int {
        var index = start + 1
        while index < characters.count {
            let character = characters[index]
            if character == "\\" {
                index += 2
                continue
            }
            if character == quote {
                return index + 1
            }
            index += 1
        }
        return characters.count
    }

    /// The index after the shell quoted string that starts at `start`,
    /// whose opening quote is `quote` (`'` or `"`). See the type doc
    /// for the shell escape rules.
    static func endOfShellQuotedString(_ characters: [Character], from start: Int, quote: Character) -> Int {
        var index = start + 1
        while index < characters.count {
            let character = characters[index]
            if character == quote {
                return index + 1
            }
            if quote == "\"", character == "\\", index + 1 < characters.count,
               isShellDoubleQuotedEscape(characters[index + 1]) {
                index += 2
                continue
            }
            index += 1
        }
        return characters.count
    }

    /// True when the character is a shell line ending: LF, a lone CR, or
    /// the CRLF pair, which is one Character here. The shell does not
    /// treat U+0085, U+2028 or U+2029 as line endings, so those stay
    /// ordinary characters even though `Character.isNewline` counts them.
    static func isShellLineEnding(_ character: Character) -> Bool {
        character == "\n" || character == "\r" || character == "\r\n"
    }

    /// True when a backslash escapes the character inside a shell
    /// double-quoted string: only `$`, a backtick, `"`, `\` and a
    /// newline are escaped there. A newline is LF, a lone CR, or the
    /// CRLF pair, which is one Character here.
    static func isShellDoubleQuotedEscape(_ character: Character) -> Bool {
        character == "$" || character == "`" || character == "\"" || character == "\\" || isShellLineEnding(character)
    }

    /// The index after the quoted string that starts at `start` in the
    /// UTF-16 text, whose opening quote is `quote`.
    ///
    /// `allowsEscapes` is false for a shell single-quoted string, where a
    /// backslash is literal and never escapes the closing quote.
    static func endOfQuotedString(_ text: NSString, from start: Int, quote: unichar, allowsEscapes: Bool) -> Int {
        var index = start + 1
        var escaped = false
        while index < text.length {
            let character = text.character(at: index)
            if character == quote && !escaped {
                return index + 1
            }
            if allowsEscapes {
                escaped = character == 92 && !escaped
                if character != 92 { escaped = false }
            }
            index += 1
        }
        return text.length
    }
}
