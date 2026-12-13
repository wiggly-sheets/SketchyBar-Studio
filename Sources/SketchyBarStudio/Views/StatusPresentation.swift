import AppKit
import SwiftUI

extension Color {
    /// Orange deepened in a light appearance so warning text stays at
    /// 4.5:1 or better on a pale surface; the system orange is 2.2:1.
    static let warningOrange = Color(NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark ? NSColor(srgbRed: 1.0, green: 0.584, blue: 0, alpha: 1) : NSColor(srgbRed: 0.604, green: 0.290, blue: 0, alpha: 1)
    })

    /// Green deepened in a light appearance for the same reason; the
    /// system green falls just under 4.5:1 on white.
    static let successGreen = Color(NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark ? NSColor(srgbRed: 0.204, green: 0.780, blue: 0.349, alpha: 1) : NSColor(srgbRed: 0.102, green: 0.478, blue: 0.180, alpha: 1)
    })

    /// Red deepened in a light appearance; the system red is under
    /// 4.5:1 as text on white as well.
    static let errorRed = Color(NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark ? NSColor(srgbRed: 1.0, green: 0.231, blue: 0.188, alpha: 1) : NSColor(srgbRed: 0.784, green: 0.118, blue: 0.118, alpha: 1)
    })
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
