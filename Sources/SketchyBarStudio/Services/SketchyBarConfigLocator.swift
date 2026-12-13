import Foundation

struct SketchyBarConfigLocator {
    var defaultConfigRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config")
            .appendingPathComponent("sketchybar")
    }

    func configFiles(in rootURL: URL) -> [URL] {
        let enumeratedRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL
        guard let enumerator = FileManager.default.enumerator(
            at: enumeratedRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var urls: [URL] = []
        for case let url as URL in enumerator {
            if isBackupDirectory(url, rootURL: enumeratedRoot) {
                enumerator.skipDescendants()
                continue
            }

            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  kind(for: url) != nil else {
                continue
            }

            guard let relativePath = ConfigPath.relativePath(of: url, from: enumeratedRoot) else {
                continue
            }
            urls.append(rootURL.appendingPathComponent(relativePath))
        }

        let physicalHiddenEntrypoint = enumeratedRoot.appendingPathComponent(".sketchybarrc")
        var hiddenEntrypointIsDirectory: ObjCBool = false
        if FileManager.default.fileExists(
            atPath: physicalHiddenEntrypoint.path,
            isDirectory: &hiddenEntrypointIsDirectory
        ), !hiddenEntrypointIsDirectory.boolValue {
            urls.append(rootURL.appendingPathComponent(".sketchybarrc"))
        }

        return urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// True when the path holds a `backups` folder.
    ///
    /// The folder is skipped at every depth, so a file in
    /// `items/backups` is skipped as well. The graph of the config holds
    /// the same rule, so a backup never shows up in the sidebar.
    private func isBackupDirectory(_ url: URL, rootURL: URL) -> Bool {
        guard let relativePath = ConfigPath.relativePath(of: url, from: rootURL) else { return false }
        return relativePath.split(separator: "/").contains("backups")
    }


    func kind(for url: URL) -> ConfigFileKind? {
        let name = url.lastPathComponent.lowercased()

        if LuaSourceDetection.isLuaExtension(at: url) {
            return .lua
        }
        if LuaSourceDetection.isShellExtension(at: url) {
            return .shell
        }
        // A sketchybarrc keeps its own kind whatever its contents hold;
        // whether it is Lua or shell is decided from its contents by
        // the scanners, not here.
        if name == "sketchybarrc" || name == ".sketchybarrc" {
            return .sketchybarRC
        }
        return nil
    }
}
