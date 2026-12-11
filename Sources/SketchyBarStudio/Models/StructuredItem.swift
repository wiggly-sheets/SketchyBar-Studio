import Foundation

/// A character range inside a Lua source file.
///
/// The offsets count characters, the same way the rest of the app counts
/// them, so a range can be used to cut the text out of the file.
struct LuaSourceRange: Hashable {
    let start: Int
    let end: Int

    var length: Int { end - start }

    func intersects(_ other: LuaSourceRange) -> Bool {
        start < other.end && other.start < end
    }
}

/// The kind of the value of a table field.
enum LuaLiteralKind: Equatable, Hashable {
    /// A quoted string, such as `"left"`.
    case string
    /// A number, such as `12` or `0xff0000`.
    case number
    /// `true` or `false`.
    case boolean
    /// `nil`.
    case nilLiteral
    /// A long string, such as `[[ text ]]`.
    case longString
    /// Anything that is not a literal, such as `colors.red`.
    case expression
}

/// One value of a parsed SbarLua item.
struct StructuredItemValue: Hashable {
    /// The key path inside the item table, such as `icon.font.size`.
    let keyPath: String
    /// The raw text of the value in the file. A string keeps its quotes.
    let rawValue: String
    /// The value of the literal. A string does not keep its quotes and
    /// its escapes are resolved, so the value is the text the user wrote.
    let value: String
    /// The character range of the value in the file.
    let valueStartOffset: Int
    let valueEndOffset: Int
}

/// The domain a parsed declaration belongs to.
enum StructuredItemKind: Hashable {
    /// An item of the bar, such as `sbar.add("item", "clock", {…})`.
    case item
    /// The bar itself, such as `sbar.bar({…})`.
    case bar
    /// The default item, the item every new item inherits from. It is the
    /// domain of `sbar.default({…})` and of `sketchybar --default`.
    case defaultItem
}

/// One item declaration of a Lua file.
struct StructuredItem: Hashable {
    /// The domain the declaration belongs to.
    let kind: StructuredItemKind
    /// The alias of the item, such as `network.status`.
    let alias: String
    /// The editable values of the item.
    let values: [StructuredItemValue]
    /// The ranges of the values that are not a single literal, such as
    /// `"popup." .. name`. They are not editable, and the plain scan must
    /// not match a literal inside them.
    let excludedRanges: [LuaSourceRange]
    /// The position that the add command carries, when it has one.
    ///
    /// The shell style carries the position in the add command and not in
    /// the properties of the item. The daemon takes the position of the
    /// first add of an alias (`src/message.c:190-193`), so the position of
    /// a later add is ignored.
    let addPosition: String?

    init(kind: StructuredItemKind,
         alias: String,
         values: [StructuredItemValue],
         excludedRanges: [LuaSourceRange],
         addPosition: String? = nil) {
        self.kind = kind
        self.alias = alias
        self.values = values
        self.excludedRanges = excludedRanges
        self.addPosition = addPosition
    }
}
