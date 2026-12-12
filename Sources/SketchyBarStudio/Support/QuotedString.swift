import Foundation

/// Whether a raw config value is wrapped in matching quotes, and the
/// value without those quotes.
///
/// This lives in Support so the color and icon readers can strip quotes
/// without depending on Models. `SketchyBarValueRules` delegates here.
enum QuotedString {
    static func isQuoted(_ rawValue: String) -> Bool {
        guard rawValue.count >= 2, let first = rawValue.first, let last = rawValue.last,
              first == last else { return false }
        return first == "\"" || first == "'"
    }

    static func unquoted(_ rawValue: String) -> String {
        isQuoted(rawValue) ? String(rawValue.dropFirst().dropLast()) : rawValue
    }
}
