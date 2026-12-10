/// Walks the long brackets of a Lua source, such as `[[ text ]]` or
/// `[==[ text ]==]`.
enum LuaLexing {
    /// The index after a long bracket, such as `]]` or `]==]`. The bracket
    /// must open a long bracket, otherwise nil is returned. A long bracket
    /// that is never closed covers the rest of the text.
    static func endOfLongBracket(_ characters: [Character], from start: Int) -> Int? {
        var index = start + 1
        var level = 0
        while index < characters.count, characters[index] == "=" {
            level += 1
            index += 1
        }
        guard index < characters.count, characters[index] == "[" else { return nil }
        index += 1

        while index < characters.count {
            guard characters[index] == "]" else {
                index += 1
                continue
            }
            var close = index + 1
            var count = 0
            while close < characters.count, characters[close] == "=" {
                count += 1
                close += 1
            }
            if count == level, close < characters.count, characters[close] == "]" {
                return close + 1
            }
            index += 1
        }
        return characters.count
    }
}
