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

    /// The path of the url relative to the root, with every symlink in
    /// both paths resolved first.
    ///
    /// This is the stronger check the store kept for itself: a symlinked
    /// folder inside the root cannot look like a folder of the root,
    /// because the file path and the root path are both resolved before
    /// they are compared. A path that does not exist yet is resolved as
    /// far as it exists, so the folders that lead to it are resolved too;
    /// a path with no existing ancestor above the filesystem root keeps
    /// its standardized spelling, the same fallback the store resolver
    /// has. Returns nil when the resolved file is outside the resolved
    /// root, and for the root itself.
    static func resolvedRelativePath(of url: URL, from root: URL) -> String? {
        let rootPath = resolvedPath(of: root)
        let path = resolvedPath(of: url)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let relative = String(path.dropFirst(prefix.count))
        return relative.isEmpty ? nil : relative
    }

    /// The path of a url with every symlink in it resolved.
    ///
    /// A path that does not exist yet is resolved as far as it exists, so
    /// the folders that lead to it are resolved too. Without that, a
    /// symlinked folder inside the config root would look like a folder of
    /// the root.
    private static func resolvedPath(of url: URL) -> String {
        var path = url.standardizedFileURL.path
        var rest: [String] = []
        while path != "/", !path.isEmpty {
            if FileManager.default.fileExists(atPath: path) {
                let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
                return ([resolved] + rest).joined(separator: "/")
            }
            rest.insert((path as NSString).lastPathComponent, at: 0)
            path = (path as NSString).deletingLastPathComponent
        }
        return url.standardizedFileURL.path
    }
}
