import Foundation

/// What the detail pane shows.
///
/// The pane is either the editor of the file or the rendered bar of a
/// config or a profile. Switching between them never touches a draft: the
/// drafts live in the store.
enum DetailPaneMode: String, CaseIterable, Identifiable {
    /// The editor of the file.
    case edit
    /// The rendered bar.
    case preview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .edit: return "Edit"
        case .preview: return "Simulation"
        }
    }

    /// The mode the detail pane opens in.
    static let defaultMode: DetailPaneMode = .edit
}
