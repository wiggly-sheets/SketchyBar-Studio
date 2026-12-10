import Foundation

/// The reader of the reply of `sketchybar --query`.
///
/// The reply is close to JSON, but it is not JSON: the label and the icon
/// are written raw (`src/bar_item.c:1027-1041`) and only the quote and the
/// newline of the other values are escaped (`src/misc/helpers.h:83-103`),
/// and the refusal of the daemon is not JSON at all (`[!] …`,
/// `src/message.c:512`). The reader takes the values it can read and
/// leaves the rest alone. A reply that a raw quote broke is refused as a
/// whole, because the reader would read the rest of it wrong.
enum LiveBarQuery {
    /// The values of a reply, keyed by their path, such as `label.value`.
    static func values(in reply: String) -> [String: String] {
        var reader = Reader(text: reply)
        return reader.read()
    }

    /// The reader of a reply.
    private struct Reader {
        private let characters: [Character]
        private var index = 0
        private var path: [String] = []
        private var values: [String: String] = [:]
        /// True when the value that was read cannot be trusted.
        ///
        /// The daemon writes the label and the icon raw and escapes only
        /// the quote and the newline of the other values, so a value with
        /// a backslash in it cannot be read back with certainty. Such a
        /// value is left out, so the restore never writes back a value
        /// that was mis-read.
        private var valueIsReadable = true

        init(text: String) {
            characters = Array(text)
        }

        mutating func read() -> [String: String] {
            // The daemon writes the label and the icon raw, so a quote in
            // a value ends the string early and the rest of the reply is
            // read wrong. Such a reply has an odd count of quotes, and it
            // is refused: a value that was cut short is never stored, so
            // a Restore never writes back a value that was mis-read.
            guard quotesAreBalanced else { return [:] }
            skipSpaces()
            _ = readValue()
            return values
        }

        /// True when every quote of the reply is closed.
        ///
        /// The daemon escapes the quote of the values it escapes
        /// (`src/misc/helpers.h:83-103`), so a quote that follows a
        /// backslash does not count.
        private var quotesAreBalanced: Bool {
            var count = 0
            var escaped = false
            for character in characters {
                if escaped {
                    escaped = false
                    continue
                }
                if character == "\\" {
                    escaped = true
                    continue
                }
                if character == "\"" { count += 1 }
            }
            return count % 2 == 0
        }

        /// Reads a value: an object, an array, a string or a bare word.
        ///
        /// The result is the text of the value and whether it can be read
        /// back with certainty.
        private mutating func readValue() -> (text: String, readable: Bool)? {
            skipSpaces()
            guard index < characters.count else { return nil }
            switch characters[index] {
            case "{": readObject(); return nil
            case "[": readArray(); return nil
            case "\"":
                let text = readString()
                return (text, valueIsReadable)
            default:
                return (readBare(), true)
            }
        }

        /// Reads an object: the values of its members get the path of the
        /// member as their last part.
        private mutating func readObject() {
            index += 1
            while index < characters.count {
                skipSpaces()
                guard index < characters.count else { return }
                if characters[index] == "}" {
                    index += 1
                    return
                }
                guard characters[index] == "\"" else {
                    index += 1
                    continue
                }
                let key = readString()
                skipSpaces()
                guard index < characters.count, characters[index] == ":" else {
                    // The key has no value. The loop reads on, so a brace
                    // that ends the object is still seen.
                    continue
                }
                index += 1
                let previous = path
                path.append(key)
                let value = readValue()
                skipSpaces()
                // A member ends with a comma or with the end of the
                // object. A value that ends anywhere else was cut short by
                // a quote the daemon wrote raw, so it is not readable.
                let endsWell = index < characters.count
                    && (characters[index] == "," || characters[index] == "}")
                if let value, value.readable, endsWell {
                    store(value.text)
                }
                path = previous
                guard endsWell else {
                    index += 1
                    continue
                }
                if characters[index] == "," {
                    index += 1
                    continue
                }
                index += 1
                return
            }
        }

        /// Reads an array. The values of an array are of no use here, so
        /// they are read and thrown away.
        private mutating func readArray() {
            index += 1
            while index < characters.count {
                skipSpaces()
                guard index < characters.count else { return }
                if characters[index] == "]" {
                    index += 1
                    return
                }
                _ = readValue()
                skipSpaces()
                if index < characters.count, characters[index] == "," {
                    index += 1
                    continue
                }
                if index < characters.count, characters[index] == "]" {
                    index += 1
                    return
                }
            }
        }

        /// Reads a string.
        ///
        /// The daemon escapes the quote and the newline of a value and it
        /// leaves the backslash alone, so a backslash in a value means the
        /// value cannot be read back with certainty.
        private mutating func readString() -> String {
            index += 1
            var text = ""
            valueIsReadable = true
            while index < characters.count {
                let character = characters[index]
                if character == "\"" {
                    index += 1
                    return text
                }
                if character == "\\" {
                    index += 1
                    guard index < characters.count else { return text }
                    let next = characters[index]
                    index += 1
                    valueIsReadable = false
                    text.append("\\")
                    text.append(next)
                    continue
                }
                text.append(character)
                index += 1
            }
            return text
        }

        /// Reads a bare word, such as a number or `on`.
        private mutating func readBare() -> String {
            var text = ""
            while index < characters.count {
                let character = characters[index]
                if character == "," || character == "}" || character == "]" || character.isWhitespace {
                    break
                }
                text.append(character)
                index += 1
            }
            return text
        }

        /// Remembers a value under the path of the reader.
        private mutating func store(_ text: String) {
            guard !path.isEmpty else { return }
            values[path.joined(separator: ".")] = text
        }

        /// Skips the white space of the reply.
        private mutating func skipSpaces() {
            while index < characters.count, characters[index].isWhitespace {
                index += 1
            }
        }
    }
}
