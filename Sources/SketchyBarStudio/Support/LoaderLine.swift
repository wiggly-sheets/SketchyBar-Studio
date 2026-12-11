import Foundation

/// The loader-line patterns and the first capture of a loader line.
///
/// Both the activation service and the graph service read the same loader
/// lines, so the patterns and the capture walk live here once.
enum LoaderLine {
    static let luaPatterns = [
        #"^\s*require\s*\(\s*["']([^"']+)["']\s*\)\s*;?\s*(?:--.*)?$"#,
        #"^\s*require\s+["']([^"']+)["']\s*;?\s*(?:--.*)?$"#,
        #"^\s*(?:dofile|loadfile)\s*\(\s*["']([^"']+)["']\s*\)\s*(?:\(\s*\))?\s*;?\s*(?:--.*)?$"#,
        #"^\s*sbar\.exec\s*\(\s*["']([^"']+)["']\s*\)\s*;?\s*(?:--.*)?$"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static let shellPatterns = [
        #"^\s*(?:source|\.)\s+(?:\"([^\"]+)\"|'([^']+)'|([^\s;#]+))\s*;?\s*(?:#.*)?$"#,
        #"^\s*(?:bash|zsh|sh)\s+(?:\"([^\"]+)\"|'([^']+)'|([^\s;#]+))\s*;?\s*(?:#.*)?$"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// The first captured group of a pattern that matches the line.
    static func firstCapture(in pattern: NSRegularExpression, text: String, range: NSRange) -> String? {
        guard let match = pattern.firstMatch(in: text, range: range) else { return nil }
        for captureIndex in 1..<match.numberOfRanges where match.range(at: captureIndex).location != NSNotFound {
            if let captureRange = Range(match.range(at: captureIndex), in: text) {
                return String(text[captureRange])
            }
        }
        return nil
    }

    /// The first captured group of the first pattern that matches the line.
    static func firstCapture(in patterns: [NSRegularExpression], text: String, range: NSRange) -> String? {
        for pattern in patterns {
            if let capture = firstCapture(in: pattern, text: text, range: range) {
                return capture
            }
        }
        return nil
    }

    /// The target a shell loader line names, if the line is one.
    static func shellTarget(in text: String) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return firstCapture(in: shellPatterns, text: text, range: range)
    }
}
