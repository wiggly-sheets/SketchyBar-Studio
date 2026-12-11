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

        return filesOnDisk(for: source)
    }

    /// The tree of the source, for the push.
    ///
    /// The plan of every file is combined in the order of the loader, so a
    /// run of shell files is read at its place and a duplicate alias ends at
    /// the value of the file the loader reads last, which is the value the
    /// daemon keeps.
    ///
    /// A `--set` of a shell run resolves against the items the files before
    /// it declared, shell or Lua, so a `--set` in one file reaches the
    /// `--add` of an earlier file. It never reaches the `--add` of a later
    /// file: the daemon reads the config in order too, and an item that does
    /// not exist yet is not set.
    ///
    /// The push reads the plan by the name of its items, so the plan has no
    /// origin per item and no warning about the source.
    func liveBarPlan(structuredOnly: Bool) -> BarRenderPlan {
        BarRendererService.parserPlan(for: liveBarFiles(structuredOnly: structuredOnly),
                                      root: liveBarSource.flatMap { barRenderRoot(for: $0) },
                                      purpose: .livePush)
    }
}
