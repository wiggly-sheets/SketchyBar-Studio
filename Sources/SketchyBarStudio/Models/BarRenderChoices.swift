import Foundation

/// One choice of the preview picker: a config of the library or a saved
/// profile of a config.
struct BarRenderChoice: Identifiable, Hashable {
    let source: BarRenderSource
    /// The name of the config or of the profile.
    let title: String
    /// The name in the menu of the picker.
    ///
    /// Two configs can have a profile of the same name, so the menu of a
    /// profile carries the config it belongs to.
    let menuTitle: String
    /// Where it lives, for the user.
    let detail: String
    /// True when the choice is the config the app has open, so the render
    /// shows the unsaved drafts.
    let isOpen: Bool

    var id: String { source.id }
}

/// The choices of the preview picker.
///
/// Lives in Models so the store can resolve the effective preview source
/// without depending on a view file.
enum BarRenderChoices {
    /// Every config of the library and every saved profile of every config.
    static func make(configs: [ConfigWorkspace],
                     profiles: [BarRenderProfile],
                     openConfigID: ConfigWorkspace.ID?) -> [BarRenderChoice] {
        var choices = configs.map { config in
            BarRenderChoice(source: .config(config.id),
                            title: config.name,
                            menuTitle: config.name,
                            detail: config.path,
                            isOpen: config.id == openConfigID)
        }

        choices += profiles.map { entry in
            BarRenderChoice(source: .profile(profilePath: entry.profile.id),
                            title: entry.profile.name,
                            menuTitle: "\(entry.profile.name) — \(entry.config.name)",
                            detail: "Saved profile of \(entry.config.name)",
                            isOpen: false)
        }

        return choices
    }

    /// The choice the picker starts with: the config the app has open.
    ///
    /// A config that is not the open one has no drafts in the store, so the
    /// picker starts with the config the user is editing.
    static func defaultSource(configs: [ConfigWorkspace],
                              openConfigID: ConfigWorkspace.ID?) -> BarRenderSource? {
        if let openConfigID, configs.contains(where: { $0.id == openConfigID }) {
            return .config(openConfigID)
        }
        return configs.first.map { .config($0.id) }
    }
}
