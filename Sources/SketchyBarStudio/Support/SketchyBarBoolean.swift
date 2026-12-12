import Foundation

enum SketchyBarBoolean {
    /// The words SketchyBar reads as a boolean, in lower case, with the
    /// value each one means. `normalized` accepts these words after the
    /// trimming and case-folding it does, and `booleanWords` is their set.
    private static let wordValues: [String: String] = [
        "true": "true",
        "yes": "true",
        "on": "true",
        "1": "true",
        "false": "false",
        "no": "false",
        "off": "false",
        "0": "false"
    ]

    static func normalized(_ value: String) -> String? {
        wordValues[value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    /// The words that SketchyBar reads as true or as false, in lower
    /// case.
    static let booleanWords: Set<String> = Set(wordValues.keys)

    /// The properties that SketchyBar reads with `evaluate_boolean_state`.
    ///
    /// The list follows the SketchyBar sources. `topmost` is not in it,
    /// because the bar level of that property also takes the value
    /// `window`. `clip` is not in it either, because it is a number.
    static let booleanLeaves: Set<String> = [
        "clockwise",
        "drawing",
        "fill_row",
        "font_smoothing",
        "font_typographical_width",
        "highlight",
        "horizontal",
        "ignore_association",
        "line_break",
        "scroll_texts",
        "shadow",
        "show_in_fullscreen",
        "sticky"
    ]

    static func isBooleanKey(_ keyPath: String) -> Bool {
        let key = keyPath.lowercased()
        return booleanLeaves.contains(KeyPathLeaf.leaf(of: keyPath)) || key.hasSuffix(".drawing")
    }
}

/// The last component of a dotted key path, folded to lower case, or the
/// whole key when the path has no dot. This lives in Support so the
/// Support readers (boolean keys, font keys) do not depend on Models.
/// SketchyBarValueRules delegates here.
enum KeyPathLeaf {
    static func leaf(of keyPath: String) -> String {
        let key = keyPath.lowercased()
        return key.split(separator: ".").last.map(String.init) ?? key
    }
}
