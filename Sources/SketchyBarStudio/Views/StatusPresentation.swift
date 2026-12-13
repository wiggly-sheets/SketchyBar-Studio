import SwiftUI

extension Color {
    /// Orange deepened in a light appearance so warning text stays at
    /// 4.5:1 or better on a pale surface; the system orange is 2.2:1.
    static let warningOrange = Color.dynamicColor(light: "#9a4a00", dark: "#ff9500")

    /// Green deepened in a light appearance for the same reason; the
    /// system green falls just under 4.5:1 on white.
    static let successGreen = Color.dynamicColor(light: "#1a7a2e", dark: "#34c759")

    /// Red deepened in a light appearance; the system red is under
    /// 4.5:1 as text on white as well.
    static let errorRed = Color.dynamicColor(light: "#c81e1e", dark: "#ff3b30")
}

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
        case .success: return .successGreen
        case .warning: return .warningOrange
        case .error: return .errorRed
        }
    }
}

/// A warning line of a form: an orange caption with a triangle.
func warning(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle")
        .font(.caption)
        .foregroundStyle(Color.warningOrange)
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
