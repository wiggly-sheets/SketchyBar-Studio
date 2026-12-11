import SwiftUI

// The presentation of the enums of the stores.

/// How a status message is drawn.
extension StatusKind {
    var symbolName: String {
        switch self {
        case .info: return "info.circle"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "exclamationmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}

/// A warning line of a form: an orange caption with a triangle.
func warning(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle")
        .font(.caption)
        .foregroundStyle(.orange)
}

/// The name of a mode of the detail pane.
extension DetailPaneMode {
    var title: String {
        switch self {
        case .edit: return "Edit"
        case .preview: return "Simulation"
        }
    }
}
