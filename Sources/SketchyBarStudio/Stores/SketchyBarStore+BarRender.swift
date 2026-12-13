import Foundation

extension SketchyBarStore {
    /// The files the preview renders for a source, in the order of the bar.
    ///
    /// The files of the config the app has open carry the drafts of the
    /// app, so the preview shows the unsaved edits. Every other config and
    /// every profile is read from disk.
    ///
    /// Only the files with a draft carry their text: a file without a
    /// draft is already in the resolved config, and the app has nothing to
    /// put on top of it.
    func barRenderFiles(for source: BarRenderSource) -> [BarRenderFile] {
        if case .config(let id) = source, id == selectedConfig?.id {
            return openConfigRenderFiles { file in
                hasUnsavedChanges(fileID: file.id) ? effectiveContents(for: file) : nil
            }
        }

        return filesOnDisk(for: source)
    }

    /// The active files of the open config, with the text each file
    /// carries. The one mapping the preview and the live-bar push both
    /// use; only the contents closure differs.
    func openConfigRenderFiles(contents: (ConfigFile) -> String?) -> [BarRenderFile] {
        filesInPreviewOrder
            .filter(\.isActive)
            .map { file in
                BarRenderFile(url: file.url, kind: file.kind, contents: contents(file))
            }
    }

    /// The files of a source on disk, in the order of their names.
    ///
    /// A config or a profile that is not open is read from disk. A file
    /// whose loader lines are all commented out is off, and a file without
    /// a loader line (a core file or one no loader names) stays on.
    func filesOnDisk(for source: BarRenderSource) -> [BarRenderFile] {
        guard let root = barRenderRoot(for: source) else { return [] }
        // The shared scan: same locator, kind and activation pipeline as
        // the open config. `ConfigFile.isActive` is the rule the old
        // inline mapping used: a file whose loader lines are all
        // commented out is off, and a file without a loader line (a core
        // file or one no loader names) stays on.
        return configScanner.scanConfig(rootURL: root, configURLs: locator.configFiles(in: root))
            .filter { $0.file.isActive }
            .map { BarRenderFile(url: $0.file.url, kind: $0.file.kind, contents: nil) }
    }

    /// The folder a source renders: the folder of the config or of the
    /// profile.
    func barRenderRoot(for source: BarRenderSource) -> URL? {
        switch source {
        case .config(let id):
            return configs.first { $0.id == id }?.url
        case .profile(let profilePath):
            return libraryProfiles.first { $0.profile.id == profilePath }?.profile.url
        }
    }

    /// The files of a source in the order of the loader, when the source is
    /// the config the app has open.
    ///
    /// A staged reorder is not on disk, so the render needs the order the
    /// sidebar shows. A config or profile that is not open has no staged
    /// order, and its Lua tree already comes in the order of its files.
    func barRenderFileOrder(for source: BarRenderSource) -> [String]? {
        guard case .config(let id) = source, id == selectedConfig?.id else { return nil }
        // Without a staged order the Lua tree is already in the order of the
        // load, which is the order of the daemon. Reordering it by the app's
        // approximation of the loader would move items that the loader does
        // not name.
        guard hasStagedLoaderOrder else { return nil }
        return filesInPreviewOrder.map {
            ConfigPath.relativePath(of: $0.url, from: configRoot) ?? $0.url.lastPathComponent
        }
    }

    /// The file of the open config that declared an item of the rendered
    /// bar, when the render knows the declaration.
    ///
    /// The simulation maps an item of the rendered bar back to the file the
    /// user edits through this lookup. A file is matched by its path relative
    /// to the root of the config; a render without a root falls back to the
    /// file name, and only when that name is unique.
    func configFile(for origin: BarRenderOrigin?) -> ConfigFile? {
        guard let origin else { return nil }
        let byPath = files.filter {
            (ConfigPath.relativePath(of: $0.url, from: configRoot) ?? $0.url.lastPathComponent) == origin.file
        }
        if byPath.count == 1 { return byPath[0] }
        let byName = files.filter { $0.url.lastPathComponent == origin.file }
        return byName.count == 1 ? byName[0] : nil
    }

    /// The value of a setting of the bar, such as `bar.height`.
    ///
    /// The bar values carry the `bar.` prefix, so a plain `height` of an item
    /// is never mistaken for the height of the bar. SketchyBar applies the
    /// last assignment of a key, so the last value wins here too.
    func barValue(_ key: String) -> LuaEditableValue? {
        let wanted = "bar.\(key)".lowercased()
        var value: LuaEditableValue?
        for file in filesInPreviewOrder where file.isActive {
            for candidate in file.values where candidate.keyPath.lowercased() == wanted {
                value = candidate
            }
        }
        return value
    }
}
