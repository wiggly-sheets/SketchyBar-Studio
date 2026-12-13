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

    /// The contents with every CRLF pair and lone CR folded to LF, so a
    /// Character walk sees one LF per line break. A CRLF pair is one
    /// Character in Swift, so a walk that only looks for LF runs past it
    /// (and past a comment that ends with it).
    static func normalizedLineEndings(in contents: String) -> String {
        contents
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// The lines of a file. A CRLF pair and a lone CR each count as one
    /// line break, so line numbers agree with SourceLineMap and do not
    /// drift on CRLF files.
    static func lines(in contents: String) -> [String] {
        normalizedLineEndings(in: contents)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
    }

    /// The lines of a file with the exact separator that ends each one,
    /// so a rewrite can change a line without normalizing the endings of
    /// the file. Separators[i] ends lines[i]; the last line has no
    /// separator. A CRLF pair and a lone CR are one separator each, the
    /// same split lines(in:) counts.
    struct PreservedLines {
        var lines: [String]
        var separators: [String]

        var contents: String {
            var result = ""
            for (index, line) in lines.enumerated() {
                result += line
                if separators.indices.contains(index) {
                    result += separators[index]
                }
            }
            return result
        }

        /// Inserts a line, giving it the separator style of the line
        /// before the insertion point (or the file last separator).
        mutating func insertLine(_ line: String, at index: Int) {
            let index = min(max(index, 0), lines.count)
            guard !lines.isEmpty else {
                lines = [line]
                separators = []
                return
            }
            if index < lines.count {
                let separator = index > 0 ? separators[index - 1] : (separators.first ?? "\n")
                separators.insert(separator, at: index)
            } else {
                separators.append(separators.last ?? "\n")
            }
            lines.insert(line, at: index)
        }
    }

    /// Splits a file into lines and their exact separators. Reassembling
    /// the result reproduces the input.
    static func splitPreservingNewlines(in contents: String) -> PreservedLines {
        // Scalars, not Characters: a CRLF pair is one Character in Swift,
        // so a Character walk would never see the CR in it.
        let scalars = Array(contents.unicodeScalars)
        var lines: [String] = []
        var separators: [String] = []
        var current: [UnicodeScalar] = []

        func flushLine() {
            var line = ""
            for scalar in current {
                line.unicodeScalars.append(scalar)
            }
            lines.append(line)
            current = []
        }

        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "\r", index + 1 < scalars.count, scalars[index + 1] == "\n" {
                flushLine()
                separators.append("\r\n")
                index += 2
            } else if scalar == "\r" || scalar == "\n" {
                flushLine()
                separators.append(String(scalar))
                index += 1
            } else {
                current.append(scalar)
                index += 1
            }
        }
        if !lines.isEmpty || !current.isEmpty {
            flushLine()
        }
        return PreservedLines(lines: lines, separators: separators)
    }

    /// Where a loader target points, after it is resolved against the
    /// config root.
    enum Resolution {
        case file(URL)
        /// The target is inside the config but no file sits there.
        case missing
        /// The target points outside the config, or is built by the shell
        /// in a way the config root cannot resolve, so it is not checked.
        case external
    }

    /// Modules SketchyBar and SbarLua bring themselves. A loader line that
    /// names one of them does not point at a file in the config.
    private static let runtimeModules: Set<String> = [
        "sketchybar",
        "sbar",
        "socket",
        "cairo",
        "alerts"
    ]

    static let knownExtensions = ["lua", "sh", "bash", "zsh"]

    /// Resolves a loader target the way SketchyBar does: `items/left/clock`
    /// and `items.left.clock` both mean `items/left/clock.lua`, while a bare
    /// `clock` only means a file in the config root. A module name can also
    /// be a folder with an `init.lua` in it, the way Lua loads modules.
    /// Shell targets resolve from the config root too, with the shell
    /// extensions as candidates.
    static func resolve(_ rawTarget: String, rootURL: URL, isLua: Bool) -> Resolution {
        let target = LoaderTarget.relativeTarget(rawTarget, rootURL: rootURL)
        guard !target.isEmpty else { return .external }
        if runtimeModules.contains(target.lowercased()) { return .external }
        guard !target.hasPrefix("/"), !target.hasPrefix("~") else { return .external }
        // A module name starts with a letter, a digit, or an underscore.
        // Everything else is not a name at all.
        guard let first = target.first, first.isLetter || first.isNumber || first == "_" else { return .external }

        for relative in candidatePaths(for: target, isLua: isLua) {
            let url = rootURL.appendingPathComponent(relative)
            // A target with .. can leave the root (for example
            // items/../../outside.sh). Such a target is external per
            // the Resolution contract, whether or not a file sits there,
            // so it is neither followed nor reported missing.
            guard isInsideRoot(url, rootURL: rootURL) else { return .external }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                continue
            }
            return .file(url)
        }

        return .missing
    }

    /// True when the url stays inside the config root after any .. is
    /// folded and symlinks are resolved. Both spellings of the root are
    /// accepted, so a root reached through a symlink still contains its
    /// own files, while a symlink inside the root that points outside
    /// does not. The root itself counts, which the strict ConfigPath
    /// checks leave out.
    private static func isInsideRoot(_ url: URL, rootURL: URL) -> Bool {
        let standardizedInside = ConfigPath.isInside(url, root: rootURL)
            || url.standardizedFileURL.path == rootURL.standardizedFileURL.path
            || url.standardizedFileURL.path == rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard standardizedInside else { return false }
        return ConfigPath.isResolvedInside(url, root: rootURL)
            || ConfigPath.resolvedURL(of: url).path == ConfigPath.resolvedURL(of: rootURL).path
    }

    /// The paths a target can point at, most likely first.
    private static func candidatePaths(for target: String, isLua: Bool) -> [String] {
        let targetExtension = (target as NSString).pathExtension.lowercased()

        var bases: [String]
        if knownExtensions.contains(targetExtension) {
            bases = [target]
        } else if isLua, target.contains("."), !target.contains("/") {
            bases = [target.replacingOccurrences(of: ".", with: "/"), target]
        } else {
            bases = [target]
        }

        var candidates: [String] = []
        for base in bases {
            if !knownExtensions.contains((base as NSString).pathExtension.lowercased()) {
                if isLua {
                    // Lua loads a module from `name.lua` or from `name/init.lua`.
                    candidates.append(base + ".lua")
                    candidates.append(base + "/init.lua")
                } else {
                    candidates.append(contentsOf: [base + ".sh", base + ".bash", base + ".zsh"])
                }
            }
            candidates.append(base)
        }

        return candidates
    }
}
