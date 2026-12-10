import Foundation

/// The target text of a loader line, reduced to the path it names inside
/// the config root.
///
/// A loader line is user-written, so it can name the config root in many
/// spellings: as an absolute path (under the root as given or as its
/// symlinks resolve), through `$CONFIG_DIR`, `$SKETCHYBAR_CONFIG_DIR`,
/// `$HOME/.config/sketchybar` or `~/.config/sketchybar`. Those parts are
/// stripped, so what remains is relative to the root.
///
/// Policy: the root and the variables match without regard to case,
/// because macOS treats file names that way by default and the loader text
/// is written by hand. The remaining path keeps its case: the graph
/// resolves it on disk, where a name's case can matter, while the
/// activation service folds case itself when it matches names.
enum LoaderTarget {
    /// The target with its quotes, the config root, and the config-location
    /// variables removed.
    static func relativeTarget(_ rawTarget: String, rootURL: URL) -> String {
        var target = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)

        if (target.hasPrefix("\"") && target.hasSuffix("\"")) ||
            (target.hasPrefix("'") && target.hasSuffix("'")) {
            target = String(target.dropFirst().dropLast())
        }

        let roots = [rootURL, rootURL.resolvingSymlinksInPath()]
            .map { $0.standardizedFileURL.path }
            .map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        let configPrefixes = [
            "$config_dir/",
            "${config_dir}/",
            "$sketchybar_config_dir/",
            "${sketchybar_config_dir}/",
            "$home/.config/sketchybar/",
            "${home}/.config/sketchybar/",
            "~/.config/sketchybar/"
        ]

        let stripped = matchingPrefixLength(of: roots, in: target, ignoringCase: false)
            ?? matchingPrefixLength(of: roots, in: target, ignoringCase: true)
            ?? matchingPrefixLength(of: configPrefixes, in: target, ignoringCase: true)
        if let stripped {
            target.removeFirst(stripped)
        }

        while target.hasPrefix("./") {
            target.removeFirst(2)
        }

        return target
    }

    /// The length of the longest prefix the text starts with. Longest wins,
    /// so an entry that contains a shorter one is not cut short.
    private static func matchingPrefixLength(
        of prefixes: [String],
        in text: String,
        ignoringCase: Bool
    ) -> Int? {
        prefixes
            .filter { prefix in
                ignoringCase
                    ? text.range(of: prefix, options: [.anchored, .caseInsensitive]) != nil
                    : text.hasPrefix(prefix)
            }
            .map(\.count)
            .max()
    }
}
