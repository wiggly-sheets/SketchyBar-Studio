import Foundation

struct ShellConfigScanner: ConfigSourceScanner {
    // Shell single quotes have no escapes, so the single-quoted branch
    // is `'[^']*'`: a backslash before the closing quote stays literal
    // and never hides the key that follows the string.
    private static let assignmentRegex = try? NSRegularExpression(
        pattern: #"(?:^|[ \t])([A-Za-z_][A-Za-z0-9_\.]*)=("(?:\\[\s\S]|[^"\\])*"|'[^']*'|(?:\\.|[^ \t\\])*)"#
    )

    /// Keywords that declare a variable inside a function instead of setting
    /// a SketchyBar option.
    private static let localKeywords: Set<String> = ["local", "declare", "readonly", "typeset"]
    /// Words the shell reads as keywords, so they are never written unquoted.
    private static let shellKeywords: Set<String> = [
        "if", "then", "else", "fi", "do", "done", "case", "esac",
        "function", "export", "local", "return"
    ]
    /// A value that can be written without quotes.
    private static let safeTokenRegex = try? NSRegularExpression(
        pattern: #"^[A-Za-z0-9_@%+=:,./-]+$"#
    )
    /// The first segment of a key path, such as `icon` in `icon.font.size`.
    private static let optionKeys: Set<String> = Set(
        SketchyBarOptionDocs.all.map { $0.key.lowercased() }
    )

    private let optionCatalog = SketchyBarOptionCatalog()

    func scan(fileURL: URL) -> [LuaEditableValue] {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return []
        }
        return scan(fileURL: fileURL, contents: contents)
    }

    /// Scans values from contents that were read elsewhere, so the file is
    /// not read twice.
    func scan(fileURL: URL, contents: String) -> [LuaEditableValue] {
        // A `sketchybarrc` can hold Lua code. The Lua scanner knows the Lua
        // syntax, so the shell quoting never touches it.
        // Check extension first to avoid misrouting .sh files with "require(".
        let luaFile = LuaSourceDetection.isLuaFile(at: fileURL, contents: contents)
        if luaFile {
            return LuaConfigScanner().scan(fileURL: fileURL, contents: contents)
        }

        guard let regex = Self.assignmentRegex else {
            return []
        }

        let ignoredRegions = SourceRegions.shellIgnoredRegions(in: contents)
        var results: [LuaEditableValue] = []

        var physicalLines: [(text: String, start: Int)] = []
        contents.enumerateSubstrings(in: contents.startIndex..<contents.endIndex, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            physicalLines.append((
                text: String(contents[lineRange]),
                start: contents.distance(from: contents.startIndex, to: lineRange.lowerBound)
            ))
        }

        // A quoted string can span physical lines. Scan the lines it
        // covers as one logical line, so a value that continues is read
        // whole instead of truncated at the newline, while a key after
        // the closing quote keeps the line it sits on.
        var logicalLines: [(text: String, start: Int, lineNumber: Int)] = []
        var physicalIndex = 0
        while physicalIndex < physicalLines.count {
            var text = physicalLines[physicalIndex].text
            var lastIndex = physicalIndex
            while lastIndex + 1 < physicalLines.count,
                  Self.continuesOnNextLine(
                      boundary: physicalLines[lastIndex].start + physicalLines[lastIndex].text.count,
                      ignoredRegions: ignoredRegions
                  ) {
                lastIndex += 1
                text += "\n" + physicalLines[lastIndex].text
            }
            logicalLines.append((text: text, start: physicalLines[physicalIndex].start, lineNumber: physicalIndex + 1))
            physicalIndex = lastIndex + 1
        }

        for logicalLine in logicalLines {
            let line = logicalLine.text
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("#") else {
                continue
            }

            let nsLine = NSRange(line.startIndex..<line.endIndex, in: line)
            let matches = regex.matches(in: line, range: nsLine)
            let lineStart = logicalLine.start
            let barFlag = Self.barFlagRange(in: line)
            var lineValues: [LuaEditableValue] = []

            for match in matches {
                guard let keyRange = Range(match.range(at: 1), in: line),
                      let valueRange = Range(match.range(at: 2), in: line) else {
                    continue
                }

                let rawValue = String(line[valueRange])
                // A command substitution or a backtick is built by the
                // shell. The scanner cannot read the whole expression, so
                // it does not offer the head of it as an editable value.
                guard !rawValue.hasPrefix("$("), !rawValue.contains("`") else {
                    continue
                }
                let keyStart = lineStart + line.distance(from: line.startIndex, to: keyRange.lowerBound)
                let valueStart = lineStart + line.distance(from: line.startIndex, to: valueRange.lowerBound)
                let valueEnd = lineStart + line.distance(from: line.startIndex, to: valueRange.upperBound)
                // The key must not sit inside a comment, a heredoc or a
                // quoted string. A quoted value after a real key stays
                // editable.
                guard !ignoredRegions.contains(where: { $0.intersects(keyStart, keyStart + 1) }) else {
                    continue
                }
                guard !rawValue.hasPrefix("("), !rawValue.hasPrefix("["), !rawValue.hasPrefix("{") else {
                    lineValues.removeAll()
                    break
                }

                // The properties after the `--bar` flag belong to the bar,
                // so they get the key paths of the bar level. A command
                // separator between the flag and the key ends that command.
                let isBarProperty = barFlag.map { flag in
                    keyRange.lowerBound > flag.upperBound
                        && !Self.hasCommandSeparator(in: line[flag.upperBound..<keyRange.lowerBound])
                } ?? false
                let keyPath = isBarProperty
                    ? SketchyBarOptionCatalog.barKeyPath(for: String(line[keyRange]))
                    : String(line[keyRange])
                // The word in front of the key says what the assignment is:
                // `local result=5` is a variable of a function, `export FOO=1`
                // exports a variable, and everything else sets an option.
                let word = Self.lastWord(in: String(line[line.startIndex..<keyRange.lowerBound]))
                if let word, Self.localKeywords.contains(word) {
                    continue
                }
                guard word == "export" || Self.isKnownOption(keyPath) else {
                    continue
                }

                let scannedRawValue = Self.scannedRawValue(rawValue)
                let newlinesBeforeKey = line[..<keyRange.lowerBound].reduce(0) { count, character in
                    count + (character == "\n" ? 1 : 0)
                }
                lineValues.append(
                    LuaEditableValue.scanned(
                        fileURL: fileURL,
                        lineNumber: logicalLine.lineNumber + newlinesBeforeKey,
                        keyPath: keyPath,
                        rawValue: scannedRawValue,
                        suggestedValues: optionCatalog.suggestedValues(
                            for: keyPath,
                            currentValue: LuaEditableValue.displayValue(for: scannedRawValue, keyPath: keyPath)
                        ),
                        valueStartOffset: valueStart,
                        valueEndOffset: valueEnd,
                        sourceSnapshot: contents
                    )
                )
            }

            results.append(contentsOf: lineValues)
        }

        return LuaEditableValue.assigningStableKeys(results)
    }

    /// A `sketchybarrc` can hold Lua code, so a file of Lua is written by
    /// the Lua scanner even when its extension says shell.
    func redirectedScanner(at fileURL: URL, contents: String) -> (any ConfigSourceScanner)? {
        LuaSourceDetection.isLuaFile(at: fileURL, contents: contents) ? LuaConfigScanner() : nil
    }

    func redirectedScanner(contents: String) -> (any ConfigSourceScanner)? {
        LuaSourceDetection.isLua(contents) ? LuaConfigScanner() : nil
    }

    func serializedValue(_ value: LuaEditableValue) -> String {
        let original = String(originalSerializedValue(for: value))

        switch value.kind {
        case .string:
            guard !SketchyBarValueRules.containsLineBreak(value.draftValue) else { return original }
            return Self.serializedShellString(value.draftValue, original: original)
        case .number:
            return SketchyBarValueRules.serializedNumber(value.draftValue, original: original)
        case .color:
            return SketchyBarValueRules.serializedColor(value.draftValue, original: original)
        case .boolean:
            return SketchyBarValueRules.serializedBoolean(value.draftValue, original: original)
        }
    }

    // MARK: - Shell quoting

    /// Writes the value with the quoting the file already uses, so the
    /// expansion of the original line is preserved.
    private static func serializedShellString(_ draft: String, original: String) -> String {
        if original.hasPrefix("'") {
            return "'" + escapeSingleQuoted(draft) + "'"
        }
        if original.hasPrefix("\"") {
            return "\"" + escapeDoubleQuoted(draft) + "\""
        }
        if isSafeUnquotedToken(draft) {
            return draft
        }
        return "\"" + escapeLiteral(draft) + "\""
    }

    /// Escapes a value for a single quoted string. Only the single quote
    /// itself needs escaping, everything else stays literal.
    static func escapeSingleQuoted(_ string: String) -> String {
        string.replacingOccurrences(of: "'", with: "'\\''")
    }

    /// Escapes a value for a double quoted string. `$` and the backtick stay
    /// live, so the expansion of the original line is preserved.
    ///
    /// A backslash that already escapes a special character is kept as it is:
    /// doubling it would turn an escaped `\$` into a live `$` and run a
    /// command the original file never ran.
    private static func escapeDoubleQuoted(_ string: String) -> String {
        var escaped = ""
        var index = string.startIndex

        while index < string.endIndex {
            let character = string[index]
            if character == "\"" {
                escaped.append("\\\"")
                index = string.index(after: index)
                continue
            }
            if character == "\\" {
                let next = string.index(after: index)
                if next < string.endIndex, QuotedStringScanner.isShellDoubleQuotedEscape(string[next]) {
                    escaped.append("\\")
                    escaped.append(string[next])
                    index = string.index(after: next)
                } else {
                    escaped.append("\\\\")
                    index = next
                }
                continue
            }
            escaped.append(character)
            index = string.index(after: index)
        }

        return escaped
    }

    /// Escapes a value so the shell reads it literally.
    static func escapeLiteral(_ string: String) -> String {
        var escaped = ""

        for character in string {
            if character == "\\" || character == "\"" || character == "$" || character == "`" {
                escaped.append("\\")
            }
            escaped.append(character)
        }

        return escaped
    }

    /// True when the value can be written without quotes.
    static func isSafeUnquotedToken(_ value: String) -> Bool {
        guard !value.isEmpty, let regex = safeTokenRegex else { return false }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard regex.firstMatch(in: value, range: range) != nil else { return false }
        return !shellKeywords.contains(value.lowercased())
    }

    // MARK: - Assignments

    /// True when `boundary`, the end of a physical line, sits inside a
    /// quoted string, so the string continues on the next line.
    private static func continuesOnNextLine(boundary: Int, ignoredRegions: [SourceRegions.Region]) -> Bool {
        ignoredRegions.contains { $0.start < boundary && boundary < $0.end }
    }

    /// The raw value a double-quoted value is scanned from. A backslash
    /// before a newline escapes the newline there, so the backslash is
    /// dropped and the newline stays in the value; every other escape
    /// keeps its backslash, as the editor shows the escapes the file holds.
    private static func scannedRawValue(_ rawValue: String) -> String {
        guard rawValue.count >= 2, rawValue.hasPrefix("\""), rawValue.hasSuffix("\"") else {
            return rawValue
        }
        let characters = Array(rawValue)
        var result = ""
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "\\", index + 1 < characters.count,
               QuotedStringScanner.isShellDoubleQuotedEscape(characters[index + 1]) {
                if !QuotedStringScanner.isShellLineEnding(characters[index + 1]) {
                    result.append(character)
                }
                result.append(characters[index + 1])
                index += 2
                continue
            }
            result.append(character)
            index += 1
        }
        return result
    }

    /// The last word in front of the key, such as `local` in `local result=5`.
    private static func lastWord(in prefix: String) -> String? {
        let trimmed = prefix.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).last.map(String.init)
    }

    /// The range of the `--bar` flag of the line, when the line has one.
    ///
    /// The flag sets the properties of the bar that follow it, such as
    /// `sketchybar --bar position=top margin=4`.
    private static func barFlagRange(in line: String) -> Range<String.Index>? {
        var search = line.startIndex..<line.endIndex

        while let range = line.range(of: "--bar", range: search) {
            let before = line[line.startIndex..<range.lowerBound]
            let after = line[range.upperBound...]
            let startsWord = before.isEmpty || before.last == " " || before.last == "\t"
            let endsWord = after.isEmpty || after.first == " " || after.first == "\t"
            if startsWord, endsWord { return range }
            search = range.upperBound..<line.endIndex
        }

        return nil
    }

    /// True when the text holds a command separator, outside quotes.
    ///
    /// The quoted strings are walked once by the canonical shell scanner,
    /// so a separator inside quotes never counts, a backslash inside
    /// single quotes stays literal (`'C:\'` closes at its final quote),
    /// and an escaped quote inside double quotes does not close it.
    private static func hasCommandSeparator(in text: Substring) -> Bool {
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "'" || character == "\"" {
                index = QuotedStringScanner.endOfShellQuotedString(characters, from: index, quote: character)
                continue
            }
            if character == ";" || character == "|" { return true }
            if character == "&", index + 1 < characters.count, characters[index + 1] == "&" {
                return true
            }
            index += 1
        }
        return false
    }

    /// True when the key is a SketchyBar option.
    private static func isKnownOption(_ keyPath: String) -> Bool {
        let key = keyPath.lowercased()
        guard !key.isEmpty else { return false }
        if let first = key.split(separator: ".").first.map(String.init), optionKeys.contains(first) {
            return true
        }
        return SketchyBarOptionDocs.doc(for: key) != nil
    }
}
