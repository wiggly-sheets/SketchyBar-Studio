import Foundation

/// The path of a file relative to a config root, for the places that name
/// a file inside the config, such as a loader target or a sidebar path.
///
/// Policy: both paths are standardized, and neither is symlink-resolved.
/// The root is also tried resolved, the same way `ConfigBackupService`
/// matches a file under a symlinked root, so a file found through the
/// resolved root counts as inside a root that is a symlink (the usual
/// `~/.config/sketchybar` into a dotfiles repo). Returns nil when the
/// file is outside the root under both spellings, and for the root
/// itself. Callers keep their own fallback for nil, such as the file
/// name.
enum ConfigPath {
    static func relativePath(of url: URL, from root: URL) -> String? {
        for candidateRoot in [root, root.resolvingSymlinksInPath()] {
            let rootComponents = candidateRoot.standardizedFileURL.pathComponents
            let fileComponents = url.standardizedFileURL.pathComponents
            guard fileComponents.count > rootComponents.count,
                  fileComponents.starts(with: rootComponents) else { continue }
            return fileComponents.dropFirst(rootComponents.count).joined(separator: "/")
        }
        return nil
    }

    /// True when the url is a strict descendant of the root.
    ///
    /// The root itself is not inside itself. Both spellings of the root
    /// count, the same way the relative path decides.
    static func isInside(_ url: URL, root: URL) -> Bool {
        relativePath(of: url, from: root) != nil
    }

    /// True when the fully resolved url is a strict descendant of the
    /// fully resolved root.
    ///
    /// Unlike `isInside`, every symlink in the url is resolved first, so
    /// a symlinked folder inside the root that points outside the root
    /// does not count as inside. This is the policy for write guards.
    /// The root itself is not inside itself.
    static func isResolvedInside(_ url: URL, root: URL) -> Bool {
        resolvedRelativePath(of: url, from: root) != nil
    }

    /// The path of the url relative to the root, with every symlink in
    /// both paths resolved first.
    ///
    /// This backs `isResolvedInside`, the stronger policy: a symlinked
    /// folder inside the root cannot look like a folder of the root,
    /// because the file path and the root path are both resolved before
    /// they are compared. A path that does not exist yet is resolved as
    /// far as it exists, so the folders that lead to it are resolved too.
    /// A dangling symlink also counts as there for this walk: it resolves
    /// to where its link points, even when that target does not exist
    /// yet, so a path through a dangling link out of the root is outside
    /// the root. A path with no existing ancestor above the filesystem
    /// root keeps its standardized spelling, the same fallback the store
    /// resolver has. Returns nil when the resolved file is outside the
    /// resolved root, and for the root itself.
    private static func resolvedRelativePath(of url: URL, from root: URL) -> String? {
        let rootPath = resolvedPath(of: root)
        let path = resolvedPath(of: url)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let relative = String(path.dropFirst(prefix.count))
        return relative.isEmpty ? nil : relative
    }

    /// Canonical verdict for a relative path string. Every caller that
    /// accepts a path from a catalogue entry, an archive member, a
    /// manifest, or the user goes through here, so one input has one
    /// verdict everywhere:
    ///
    /// - Empty: unsafe, unless allowEmpty is true. Catalogue setup
    ///   entries use an empty path for the whole repository.
    /// - Absolute (a leading /): unsafe.
    /// - A backslash or a NUL anywhere: unsafe.
    /// - A slash-separated component that is exactly two dots: unsafe.
    ///   Dots inside a name are safe, so a..b is allowed.
    /// - Dot components and empty components (./a, a//b, and the
    ///   trailing slash of an archive directory entry): allowed. They
    ///   cannot escape a root, and filesystem and URL standardization
    ///   collapse them. Callers that join the path onto a root still
    ///   check strict containment with isInside, which rejects the
    ///   root itself and any escape.
    ///
    /// This is a string check only; it does not resolve symlinks.
    static func isSafeRelativePath(_ path: String, allowEmpty: Bool = false) -> Bool {
        guard !path.isEmpty else { return allowEmpty }
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !components.contains("..")
    }

    /// The url with every symlink in it resolved, dangling links included.
    ///
    /// A dangling symlink resolves to where its link points, even when
    /// that target does not exist yet, so a write through the link lands
    /// on the target instead of replacing the link. A path with no
    /// absolute prefix keeps its standardized spelling.
    static func resolvedURL(of url: URL) -> URL {
        let path = resolvedPath(of: url)
        guard path.hasPrefix("/") else { return url.standardizedFileURL }
        return URL(fileURLWithPath: path, isDirectory: url.hasDirectoryPath)
    }

    /// The path of a url with every symlink in it resolved.
    ///
    /// A path that does not exist yet is resolved as far as it exists, so
    /// the folders that lead to it are resolved too. Without that, a
    /// symlinked folder inside the config root would look like a folder of
    /// the root. A dangling symlink counts as a symlink that is there: it
    /// resolves to the target its link names, even when the target does
    /// not exist yet, so a path through it resolves to where a write
    /// through the link would land.
    private static func resolvedPath(of url: URL) -> String {
        let standardized = url.standardizedFileURL.path
        guard standardized.hasPrefix("/") else { return standardized }

        var remaining = standardized.split(separator: "/").map(String.init)
        var resolved: [String] = []
        var symlinkCount = 0
        while !remaining.isEmpty {
            let component = remaining.removeFirst()
            if component == "." { continue }
            if component == ".." {
                _ = resolved.popLast()
                continue
            }

            let candidate = "/" + (resolved + [component]).joined(separator: "/")
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: candidate) else {
                resolved.append(component)
                continue
            }

            // destinationOfSymbolicLink reads the link itself, so it also
            // succeeds for a dangling link, whose target does not exist.
            // resolvingSymlinksInPath would leave such a link unresolved.
            symlinkCount += 1
            // A symlink loop can never be traversed, so keep the spelling.
            guard symlinkCount <= 40 else { return standardized }
            if destination.hasPrefix("/") {
                resolved.removeAll()
            }
            remaining = destination.split(separator: "/").map(String.init) + remaining
        }
        return "/" + resolved.joined(separator: "/")
    }
}
