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
        let leaf = key.split(separator: ".").last.map(String.init) ?? key

        return booleanLeaves.contains(leaf) || key.hasSuffix(".drawing")
    }
}
