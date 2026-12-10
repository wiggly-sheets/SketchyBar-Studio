import SwiftUI

/// How a status message should be shown.
enum StatusKind {
    case info
    case success
    case warning
    case error

    /// Guesses the kind from the message, so every place that sets a
    /// message stays consistent.
    init(message: String) {
        let lowered = message.lowercased()
        if lowered.contains("failed") || lowered.contains("could not") || lowered.contains("stopped") || lowered.contains("error") {
            self = .error
        } else if lowered.contains("staged") || lowered.contains("save or") || lowered.contains("unsaved") ||
            lowered.contains("kept as") || lowered.contains("cannot") || lowered.contains("not saved") {
            self = .warning
        } else if lowered.hasPrefix("saved") || lowered.hasPrefix("loaded") || lowered.hasPrefix("added") ||
            lowered.hasPrefix("restored") || lowered.hasPrefix("activated") || lowered.hasPrefix("deactivated") ||
            lowered.hasPrefix("reverted") || lowered.hasPrefix("discarded") {
            self = .success
        } else {
            self = .info
        }
    }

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
