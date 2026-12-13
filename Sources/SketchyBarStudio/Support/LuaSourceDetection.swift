import Foundation

/// Detects whether a config file holds Lua code.
///
/// The file extension is not enough: the `sketchybarrc` of the
/// sketchybar-package is a Lua script without a `.lua` extension.
enum LuaSourceDetection {
    private static let luaShebangRegex = try? NSRegularExpression(
        pattern: #"^#!.*\b(lua|lua\d+(?:\.\d+)*|luajit)\b"#
    )
    private static let shellShebangRegex = try? NSRegularExpression(
        pattern: #"^#!.*\b(bash|sh|zsh|dash|ksh)\b"#
    )
    /// A call that only a Lua config makes: `require("items")` or
    /// `require "items"`.
    private static let luaCallRegex = try? NSRegularExpression(
        pattern: #"\b(require|dofile|loadfile)\s*(\(|["'])"#
    )
    /// The file extensions that name a shell script. A shell file is
    /// never Lua, whatever its contents hold.
    private static let shellExtensions: Set<String> = ["sh", "bash", "zsh"]

    /// True when the contents are a Lua script.
    ///
    /// A Lua shebang decides it. Without a shebang the file is only Lua when
    /// it calls a Lua module and does not claim to be a shell script.
    static func isLua(_ contents: String) -> Bool {
        // Fold CRLF and lone CR here, so no caller has to: a CRLF pair is
        // one Character, and a walk that only sees LF would let a `--`
        // comment swallow the line that follows it.
        let text = LoaderLine.normalizedLineEndings(in: ByteOrderMark.stripping(from: contents))
        let firstLine = text.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""

        if matches(luaShebangRegex, firstLine) { return true }
        if matches(shellShebangRegex, firstLine) { return false }
        let regions = SourceRegions.luaCodeRegions(in: text)

        var lines: [(start: String.Index, text: String)] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            lines.append((lineRange.lowerBound, String(text[lineRange])))
        }
        // A shell shebang on the first significant line decides the file,
        // even when blank lines come before it.
        if let firstSignificant = lines.first(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
           matches(shellShebangRegex, firstSignificant.text) {
            return false
        }

        // Character ranges of lines whose first significant character is
        // `#`. In Lua `#` is the length operator, so such a line is only a
        // shell comment when it is not a continuation of Lua code and the
        // file does not already look Lua outside those lines. A `require(`
        // on a `#` line itself does not make the file look Lua.
        var hashLineRanges: [Range<Int>] = []
        for line in lines {
            guard let first = line.text.firstIndex(where: { !$0.isWhitespace }), line.text[first] == "#" else { continue }
            let start = text.distance(from: text.startIndex, to: line.start)
            hashLineRanges.append(start..<(start + line.text.count))
        }
        let luaCallOffsets = luaCallOffsets(in: text, regions: regions)
        let hasLuaCallOutsideHashLines = luaCallOffsets.contains { offset in
            !hashLineRanges.contains { $0.contains(offset) }
        }

        var hasShellCommentLine = false
        var previousLine = ""
        for line in lines {
            if let first = line.text.firstIndex(where: { !$0.isWhitespace }), line.text[first] == "#" {
                let start = text.distance(from: text.startIndex, to: line.start)
                let offset = start + line.text[..<first].count
                if !regions.contains(where: { $0.intersects(offset, offset + 1) }),
                   !isLuaContinuation(of: previousLine), !hasLuaCallOutsideHashLines {
                    hasShellCommentLine = true
                }
            }
            if !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                previousLine = line.text
            }
        }
        if hasShellCommentLine { return false }
        // A `require(` inside a comment or a string does not make a shell
        // file Lua, so the call is only read where it is code.
        return !luaCallOffsets.isEmpty
    }

    /// True when `previousLine` leaves a Lua expression open, so a line
    /// starting with `#` continues it (the length operator) instead of
    /// starting a shell comment.
    private static func isLuaContinuation(of previousLine: String) -> Bool {
        let trimmed = previousLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let operators = ["==", "~=", "<=", ">=", "..", "=", "+", "-", "*", "/", "%", "^", ",", "(", "{", "[", "<", ">"]
        if operators.contains(where: { trimmed.hasSuffix($0) }) { return true }
        let lastWord = trimmed.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
        return ["and", "or", "not", "return", "then", "do", "else", "elseif"].contains(lastWord)
    }

    /// True when the URL has a Lua file extension.
    static func isLuaExtension(at url: URL) -> Bool {
        url.pathExtension.lowercased() == "lua"
    }

    /// True when the URL has a shell file extension.
    static func isShellExtension(at url: URL) -> Bool {
        shellExtensions.contains(url.pathExtension.lowercased())
    }

    /// True when the file at the given URL holds Lua code.
    ///
    /// A `.lua` file is Lua and a shell file is not; anything else,
    /// including `sketchybarrc`, is decided by its contents.
    static func isLuaFile(at url: URL, contents: String) -> Bool {
        if isLuaExtension(at: url) { return true }
        if isShellExtension(at: url) { return false }
        return isLua(contents)
    }

    /// True when the file at the given URL is a shell script.
    ///
    /// A shell extension decides it. An extensionless file that is not
    /// Lua is shell, which covers a shell `sketchybarrc`; any other
    /// extension that is not Lua is neither Lua nor shell.
    static func isShellFile(at url: URL, contents: String) -> Bool {
        isShellExtension(at: url)
            || (!isLuaFile(at: url, contents: contents) && url.pathExtension.lowercased().isEmpty)
    }

    private static func matches(_ regex: NSRegularExpression?, _ text: String) -> Bool {
        guard let regex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    /// Character offsets of Lua calls that sit in code, not in an
    /// ignored region (comment, long string or quoted string).
    private static func luaCallOffsets(in text: String,
                                       regions: [SourceRegions.Region]) -> [Int] {
        guard let luaCallRegex else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return luaCallRegex.matches(in: text, range: range).compactMap { match in
            guard let matchRange = Range(match.range, in: text) else { return nil }
            let start = text.distance(from: text.startIndex, to: matchRange.lowerBound)
            return regions.contains(where: { $0.intersects(start, start + 1) }) ? nil : start
        }
    }
}
