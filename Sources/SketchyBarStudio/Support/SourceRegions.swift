import Foundation

/// Character ranges inside a config file that must not be treated as editable values.
enum SourceRegions {
    struct Region {
        let start: Int
        let end: Int

        func intersects(_ start: Int, _ end: Int) -> Bool {
            self.start < end && start < self.end
        }
    }

    struct Heredoc {
        let delimiter: String
        let stripTabs: Bool
        let endIndex: Int
    }

    /// Lua comments (`--`) and long strings (`[[ ]]`).
    static func luaIgnoredRegions(in source: String) -> [Region] {
        luaRegions(in: source, includesQuotedStrings: false)
    }

    /// The comments, long strings and quoted strings of a Lua file.
    ///
    /// The scanners use this set: a key inside a quoted string is text, not
    /// an assignment. The theme and bracket readers keep
    /// `luaIgnoredRegions`: a match that starts at a real `require` may
    /// still contain the quoted theme name.
    static func luaCodeRegions(in source: String) -> [Region] {
        luaRegions(in: source, includesQuotedStrings: true)
    }

    private static func luaRegions(in source: String, includesQuotedStrings: Bool) -> [Region] {
        let characters = Array(source)
        var regions: [Region] = []
        var index = 0

        while index < characters.count {
            let character = characters[index]
            if character == "\"" {
                let end = QuotedStringScanner.endOfQuotedString(characters, from: index, quote: "\"")
                if includesQuotedStrings {
                    regions.append(Region(start: index, end: end))
                }
                index = end
            } else if character == "'" {
                let end = QuotedStringScanner.endOfQuotedString(characters, from: index, quote: "'")
                if includesQuotedStrings {
                    regions.append(Region(start: index, end: end))
                }
                index = end
            } else if character == "-", index + 1 < characters.count, characters[index + 1] == "-" {
                // A block comment covers every line until its end.
                if index + 2 < characters.count, characters[index + 2] == "[",
                   let end = LuaLexing.endOfLongBracket(characters, from: index + 2) {
                    regions.append(Region(start: index, end: end))
                    index = end
                    continue
                }
                let end = indexOfLineEnd(characters, from: index)
                regions.append(Region(start: index, end: end))
                index = end
            } else if character == "[", let end = LuaLexing.endOfLongBracket(characters, from: index) {
                regions.append(Region(start: index, end: end))
                index = end
            } else {
                index += 1
            }
        }

        return regions
    }

    /// Shell comments (`#`), quoted strings and heredoc bodies.
    ///
    /// The walk runs over the whole text, not one line at a time, so a
    /// quoted string that spans lines keeps its quote state: every
    /// continuation line stays inside the quoted region and a
    /// `key=value` there is text, not an assignment. A quoted string is
    /// not code, and the scanner checks the start of the key, so
    /// `key="value"` stays editable while a `key=value` that is only
    /// text inside a string does not. The shell walk applies, so a
    /// backslash inside single quotes stays literal and the string
    /// ends at the next single quote.
    static func shellIgnoredRegions(in source: String) -> [Region] {
        let characters = Array(source)
        var regions: [Region] = []
        var index = 0
        // The heredoc queued on the current line. Its body starts at
        // the newline, so the rest of the line is walked as code first.
        var pendingHeredoc: Heredoc?
        var pendingBodyStart = 0

        while index < characters.count {
            let character = characters[index]

            if character.isNewline {
                if let heredoc = pendingHeredoc {
                    pendingHeredoc = nil
                    if let terminatorEnd = indexOfHeredocTerminator(
                        characters,
                        from: pendingBodyStart,
                        delimiter: heredoc.delimiter,
                        stripTabs: heredoc.stripTabs
                    ) {
                        regions.append(Region(start: pendingBodyStart, end: terminatorEnd))
                        index = terminatorEnd
                    } else {
                        // The terminator is missing, so the body is unknown.
                        // The region stays empty instead of hiding the rest of
                        // the file.
                        regions.append(Region(start: pendingBodyStart, end: pendingBodyStart))
                        index = pendingBodyStart
                    }
                    continue
                }
                index += 1
                continue
            }

            if character == "\"" || character == "'" {
                let end = QuotedStringScanner.endOfShellQuotedString(characters, from: index, quote: character)
                regions.append(Region(start: index, end: end))
                index = end
                continue
            }

            // A `#` outside quotes starts a comment when it begins a
            // new word.
            if character == "#" {
                let previous: Character? = index > 0 ? characters[index - 1] : nil
                if previous == nil || previous!.isWhitespace || previous == "\"" || previous == "'" {
                    let end = indexOfLineEnd(characters, from: index)
                    regions.append(Region(start: index, end: end))
                    index = end
                    continue
                }
            }

            if character == "<", index + 1 < characters.count, characters[index + 1] == "<" {
                if index + 2 < characters.count, characters[index + 2] == "<" {
                    index += 3
                    continue
                }
                // A heredoc starts a word: the `<<` is preceded by
                // whitespace or it begins the line. One heredoc per
                // line.
                let previous: Character? = index > 0 ? characters[index - 1] : nil
                guard pendingHeredoc == nil, previous == nil || previous!.isWhitespace else {
                    index += 2
                    continue
                }
                let lineEnd = indexOfLineEnd(characters, from: index)
                if let heredoc = parseHeredoc(characters, from: index + 2, lineEnd: lineEnd) {
                    pendingHeredoc = heredoc
                    pendingBodyStart = lineEnd + 1
                    index = heredoc.endIndex
                    continue
                }
                index += 2
                continue
            }

            index += 1
        }

        if pendingHeredoc != nil {
            // The file ends on the heredoc line, so there is no body.
            regions.append(Region(start: pendingBodyStart, end: pendingBodyStart))
        }

        return regions
    }

    // MARK: - Helpers

    private static func indexOfLineEnd(_ characters: [Character], from start: Int) -> Int {
        var index = start
        // CRLF is one Character and a lone CR is not LF, so all three
        // spellings end a line.
        while index < characters.count, characters[index] != "\n",
              characters[index] != "\r\n", characters[index] != "\r" {
            index += 1
        }
        return index
    }

    private static func parseHeredoc(_ characters: [Character], from start: Int, lineEnd: Int) -> Heredoc? {
        var index = start
        var stripTabs = false
        if index < lineEnd, characters[index] == "-" {
            stripTabs = true
            index += 1
        }
        while index < lineEnd, characters[index].isWhitespace {
            index += 1
        }

        var delimiter = ""
        var isQuoted = false
        if index < lineEnd, characters[index] == "\"" || characters[index] == "'" {
            isQuoted = true
            let quote = characters[index]
            index += 1
            while index < lineEnd, characters[index] != quote {
                delimiter.append(characters[index])
                index += 1
            }
            if index < lineEnd {
                index += 1
            }
        } else {
            while index < lineEnd, !characters[index].isWhitespace {
                delimiter.append(characters[index])
                index += 1
            }
        }

        guard !delimiter.isEmpty else { return nil }
        // An unquoted delimiter must be a plain word. A `<<` inside an
        // expression, such as `count=$((a<<b))`, is not a heredoc.
        if !isQuoted, !delimiter.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
            return nil
        }
        return Heredoc(delimiter: delimiter, stripTabs: stripTabs, endIndex: index)
    }

    /// The end of the heredoc body, or nil when the terminator is missing.
    private static func indexOfHeredocTerminator(
        _ characters: [Character],
        from start: Int,
        delimiter: String,
        stripTabs: Bool
    ) -> Int? {
        var index = start
        while index < characters.count {
            let lineEnd = indexOfLineEnd(characters, from: index)
            var content = Array(characters[index..<lineEnd])
            if stripTabs {
                while content.first == "\t" {
                    content.removeFirst()
                }
            }
            // A CRLF file keeps the carriage return in the line, so the
            // terminator of the heredoc is compared without it.
            if content.last == "\r" {
                content.removeLast()
            }
            if String(content) == delimiter {
                return lineEnd
            }
            index = lineEnd + 1
        }
        return nil
    }
}
