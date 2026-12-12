import AppKit
import SwiftUI

/// The colours of the syntax tokens.
///
/// One mapping serves both views: the editor reads it as NSColor and the
/// preview reads it as Color, so both views read the palette of the theme.
enum SourceSyntaxAttributes {
    static let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    static func base(theme: AppTheme) -> [NSAttributedString.Key: Any] {
        [
            .font: font,
            .foregroundColor: NSColor(theme.syntaxVariable)
        ]
    }

    static func attributes(for kind: SourceTokenKind, theme: AppTheme) -> [NSAttributedString.Key: Any] {
        [.foregroundColor: nsColor(for: kind, theme: theme)]
    }

    static func nsColor(for kind: SourceTokenKind, theme: AppTheme) -> NSColor {
        NSColor(color(for: kind, theme: theme))
    }

    static func color(for kind: SourceTokenKind, theme: AppTheme) -> Color {
        switch kind {
        case .keyword, .flag:
            return theme.accent
        case .type, .string:
            return theme.syntaxString
        case .comment, .operator:
            return theme.muted
        case .number:
            return theme.syntaxNumber
        case .variable, .plain:
            return theme.syntaxVariable
        }
    }
}

extension SourceTokenKind {
    /// The colour of the token in the SwiftUI preview.
    func color(in theme: AppTheme) -> Color {
        SourceSyntaxAttributes.color(for: self, theme: theme)
    }
}
