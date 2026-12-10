import Foundation

/// How the live bar of the user follows the edits of the app.
///
/// The mode is a setting, so the user can go back to `Never` at any time.
enum LiveUpdateMode: String, CaseIterable, Identifiable {
    /// The live bar changes only when the user saves and applies.
    case never
    /// The live bar is updated when the user clicks Apply or Save & Apply.
    case onApply
    /// The live bar is updated as the user edits, debounced.
    case whileEditing

    /// The mode a fresh install starts with.
    ///
    /// `Never` is the safe one: nothing of the app reaches the bar of the
    /// user until the user asks for it.
    static let defaultMode: LiveUpdateMode = .never

    /// The key of the setting in the defaults of the app.
    static let defaultsKey = "liveUpdateMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: return "Never"
        case .onApply: return "On Apply"
        case .whileEditing: return "While Editing"
        }
    }

    /// What the mode does, in the words of the setting.
    var explanation: String {
        switch self {
        case .never:
            return "The live bar only changes when you save and apply the config."
        case .onApply:
            return "The live bar updates when you click Apply or Save & Apply."
        case .whileEditing:
            return "The live bar updates as you edit, debounced."
        }
    }

    /// The saved mode.
    ///
    /// A fresh install has no saved mode, so it starts with `Never`.
    static func saved(in defaults: UserDefaults = .standard) -> LiveUpdateMode {
        guard let raw = defaults.string(forKey: defaultsKey),
              let mode = LiveUpdateMode(rawValue: raw) else {
            return defaultMode
        }
        return mode
    }

    /// Saves the mode in the defaults of the app.
    func save(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}
