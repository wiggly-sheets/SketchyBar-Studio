import Foundation

/// The line starts of a source text, in the two offset units the app
/// counts with. `lineStarts` counts UTF-16 code units, the unit
/// `NSTextView` offsets use. `characterLineStarts` counts characters,
/// the unit the Lua and shell parsers produce, and treats a CRLF pair
/// as one line break. Each caller asks for the unit its offsets are in.
struct SourceLineMap {
    /// The UTF-16 offset of the start of every line.
    let lineStarts: [Int]
    /// The character offset of the start of every line.
    let characterLineStarts: [Int]

    init(_ text: String) {
        var utf16Starts = [0]
        for (offset, codeUnit) in text.utf16.enumerated() where codeUnit == 0x0A {
            utf16Starts.append(offset + 1)
        }
        lineStarts = utf16Starts

        var starts = [0]
        var offset = 0
        var previousWasCarriageReturn = false
        for character in text {
            offset += 1
            if character == "\n", previousWasCarriageReturn {
                previousWasCarriageReturn = false
                continue
            }
            if character.isNewline {
                starts.append(offset)
            }
            previousWasCarriageReturn = character == "\r"
        }
        characterLineStarts = starts
    }

    /// The 1-based line that holds the given UTF-16 offset.
    func lineNumber(atUTF16Offset offset: Int) -> Int {
        Self.lineIndex(for: offset, in: lineStarts) + 1
    }

    /// The 1-based line that holds the given character offset.
    func lineNumber(atCharacterOffset offset: Int) -> Int {
        Self.lineIndex(for: offset, in: characterLineStarts) + 1
    }

    /// The 0-based index of the line that holds the given UTF-16 offset.
    func lineIndex(atUTF16Offset offset: Int) -> Int {
        Self.lineIndex(for: offset, in: lineStarts)
    }

    private static func lineIndex(for offset: Int, in starts: [Int]) -> Int {
        var low = 0
        var high = starts.count - 1
        var line = 0
        while low <= high {
            let middle = (low + high) / 2
            if starts[middle] <= offset {
                line = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return line
    }
}
