import Foundation

extension SketchyBarStore {
    /// The source the preview pane renders.
    ///
    /// The source of the pane is the one the user picked, or the config
    /// the app has open.
    var liveBarSource: BarRenderSource? {
        if let source = barRenderSource { return source }
        if let id = selectedConfig?.id { return .config(id) }
        return configs.first.map { .config($0.id) }
    }

    /// The name of the source of the preview, for the user.
    var liveBarSourceName: String {
        switch liveBarSource {
        case .config(let id):
            return "the config '\(configs.first { $0.id == id }?.name ?? id)'"
        case .profile(let profilePath):
            return "the profile '\(libraryProfiles.first { $0.profile.id == profilePath }?.profile.name ?? profilePath)'"
        case nil:
            return "no config"
        }
    }

    /// True when the source of the preview is the config the live bar runs.
    ///
    /// The values of another config would change the bar of the user
    /// without the config of the user saying so, so the push is allowed
    /// for the live config only.
    var isLiveBarSourceLive: Bool {
        guard case .config(let id) = liveBarSource else { return false }
        guard let config = configs.first(where: { $0.id == id }) else { return false }
        return configSwitchService.isLive(config: config)
    }

    /// Why the push is not allowed, when it is not.
    var liveBarBlockedReason: String? {
        guard !isLiveBarSourceLive else { return nil }
        return "Only the live config of SketchyBar can be pushed to the live bar, and the preview shows \(liveBarSourceName), so the push is off."
    }

    /// The files of the source, with the drafts of the app.
    ///
    /// The files of the config the app has open carry the drafts of the
    /// app, so the push carries the values the user sees. Every other
    /// config and every profile is read from disk.
    ///
    /// The files of a source that is not the live config are never
    /// returned: the push may only carry the values of the live config.
    func liveBarFiles(structuredOnly: Bool) -> [BarRenderFile] {
        guard isLiveBarSourceLive else { return [] }
        guard let source = liveBarSource else { return [] }
        if case .config(let id) = source, id == selectedConfig?.id {
            return filesInPreviewOrder
                .filter(\.isActive)
                .map { file in
                    BarRenderFile(url: file.url,
                                  kind: file.kind,
                                  contents: structuredOnly ? structuredContents(for: file) : effectiveContents(for: file))
                }
        }

        guard let root = barRenderRoot(for: source) else { return [] }
        let locator = SketchyBarConfigLocator()
        let fileURLs = locator.configFiles(in: root)
        // Same rule as `ConfigFile.isActive`: a file whose loader lines are
        // all commented out is off, and a file without a loader line (a core
        // file or one no loader names) stays on.
        let references = ConfigActivationService().references(for: fileURLs, rootURL: root)
        return fileURLs.compactMap { url in
            guard let kind = locator.kind(for: url) else { return nil }
            guard references[url.path]?.isActive ?? true else { return nil }
            return BarRenderFile(url: url, kind: kind, contents: nil)
        }
    }

    /// The tree of the source, for the push.
    ///
    /// The tree is the tree of the preview: the plan of every file is
    /// combined, so the items keep the order of the files.
    func liveBarPlan(structuredOnly: Bool) -> BarRenderPlan {
        var combined = BarRenderPlan(defaults: [], bar: [], items: [], warnings: [])
        var shellFiles: [(file: BarRenderFile, contents: String)] = []

        for file in liveBarFiles(structuredOnly: structuredOnly) {
            guard let contents = file.contents ?? (try? String(contentsOf: file.url, encoding: .utf8)) else { continue }
            // A `.lua` file is Lua, a shell file is not. A file without
            // an extension is decided by its text, the same way the bridge
            // decides it.
            if LuaSourceDetection.isLuaFile(at: file.url, contents: contents) {
                combined = combined.combined(with: PreviewConfigBridge.plan(forLua: contents))
                continue
            }
            shellFiles.append((file, contents))
        }

        // The shell files are read as one text, the way the preview reads
        // them: a `--set` in one file must resolve against the `--add`
        // in another file here too.
        if !shellFiles.isEmpty {
            let root = liveBarSource.flatMap { barRenderRoot(for: $0) }
            combined = combined.combined(with: BarRendererService.shellPlan(for: shellFiles, root: root))
        }

        return combined
    }
}
