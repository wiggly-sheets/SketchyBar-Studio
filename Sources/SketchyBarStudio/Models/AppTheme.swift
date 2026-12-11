import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case nord = "Nord"
    case dracula = "Dracula"
    case monokai = "Monokai"
    case tokyoNight = "Tokyo Night"
    case catppuccin = "Catppuccin"

    var id: String { rawValue }

    var background: Color { Self.resolved[self]?.background ?? .clear }

    var surface: Color { Self.resolved[self]?.surface ?? .clear }

    var accent: Color { Self.resolved[self]?.accent ?? .clear }

    var muted: Color { Self.resolved[self]?.muted ?? .clear }

    var syntaxString: Color { Self.resolved[self]?.string ?? .clear }

    var syntaxNumber: Color { Self.resolved[self]?.number ?? .clear }

    var syntaxVariable: Color { Self.resolved[self]?.variable ?? .clear }

    /// The colors of a theme, parsed once.
    ///
    /// A body pass reads several of them, and the simulation reads them on
    /// every item, so parsing the hex strings again and again would allocate
    /// a new color for every read.
    private struct ResolvedColors {
        let background: Color
        let surface: Color
        let accent: Color
        let muted: Color
        let string: Color
        let number: Color
        let variable: Color
    }

    private static let resolved: [AppTheme: ResolvedColors] = {
        var colors: [AppTheme: ResolvedColors] = [:]
        for theme in AppTheme.allCases {
            let palette = theme.palette
            colors[theme] = ResolvedColors(
                background: SketchyBarColor.parse(palette.background)?.color ?? .clear,
                surface: SketchyBarColor.parse(palette.surface)?.color ?? .clear,
                accent: SketchyBarColor.parse(palette.accent)?.color ?? .clear,
                muted: Self.readableTextColor(palette.muted, on: palette.surface),
                string: SketchyBarColor.parse(palette.string)?.color ?? .clear,
                number: SketchyBarColor.parse(palette.number)?.color ?? .clear,
                variable: SketchyBarColor.parse(palette.variable)?.color ?? .clear
            )
        }
        return colors
    }()

    /// The muted color, lifted until caption text is readable on the
    /// surface of the theme.
    ///
    /// Several palettes use a muted tone that is only decoration; a caption
    /// in it can fall below the WCAG AA contrast. The hue is kept and the
    /// color is mixed toward white or black until it reaches 4.5:1.
    private static func readableTextColor(_ hex: String, on surface: String) -> Color {
        let targetRatio = 4.5
        if BarPalette.contrastRatio(between: hex, and: surface) >= targetRatio {
            return SketchyBarColor.parse(hex)?.color ?? .secondary
        }
        let surfaceColor = SketchyBarColor.parse(surface)?.color ?? .black
        let surfaceParsed = SketchyBarColor.parse(surface)
        let backgroundIsDark = ((surfaceParsed?.red ?? 0) + (surfaceParsed?.green ?? 0) + (surfaceParsed?.blue ?? 0)) / 3 < 128.0 / 255.0
        let target = backgroundIsDark ? "ffffff" : "000000"
        var candidate = hex
        for step in 1...10 {
            candidate = mix(hex, target, amount: Double(step) / 10)
            if BarPalette.contrastRatio(between: candidate, and: surface) >= targetRatio {
                return SketchyBarColor.parse(candidate)?.color ?? surfaceColor
            }
        }
        return backgroundIsDark ? .white : .black
    }

    private static func mix(_ first: String, _ second: String, amount: Double) -> String {
        let fallback = SketchyBarColor(red: 0, green: 0, blue: 0, alpha: 1)
        let a = SketchyBarColor.parse(first) ?? fallback
        let b = SketchyBarColor.parse(second) ?? fallback
        let mix = { (lhs: Double, rhs: Double) -> Int in
            Int(((lhs * (1 - amount) + rhs * amount) * 255).rounded())
        }
        return String(format: "#%02x%02x%02x", mix(a.red, b.red), mix(a.green, b.green), mix(a.blue, b.blue))
    }

    private var palette: (background: String, surface: String, accent: String, muted: String, string: String, number: String, variable: String) {
        switch self {
        case .nord:
            return ("#2e3440", "#3b4252", "#88c0d0", "#81a1c1", "#a3be8c", "#b48ead", "#ebcb8b")
        case .dracula:
            return ("#282a36", "#343746", "#bd93f9", "#6272a4", "#f1fa8c", "#ffb86c", "#8be9fd")
        case .monokai:
            return ("#272822", "#3e3d32", "#a6e22e", "#75715e", "#e6db74", "#ae81ff", "#66d9ef")
        case .tokyoNight:
            return ("#1a1b26", "#24283b", "#7aa2f7", "#565f89", "#9ece6a", "#ff9e64", "#7dcfff")
        case .catppuccin:
            return ("#1e1e2e", "#313244", "#cba6f7", "#6c7086", "#a6e3a1", "#fab387", "#89dceb")
        }
    }
}

