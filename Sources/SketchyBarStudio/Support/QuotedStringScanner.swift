import Foundation

/// Walks a quoted string of a config source.
///
/// The walk is escape-aware: a backslash skips the character after it, so an
/// escaped quote or an escaped backslash never ends the string. A string
/// that is never closed covers the rest of the text.
enum QuotedStringScanner {
    /// The index after the quoted string that starts at `start`, whose
    /// opening quote is `quote`.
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
}
