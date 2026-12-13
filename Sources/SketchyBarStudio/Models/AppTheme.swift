import AppKit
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
            let light = theme.lightPalette
            colors[theme] = ResolvedColors(
                background: dynamicColor(light: light.background, dark: palette.background),
                surface: dynamicColor(light: light.surface, dark: palette.surface),
                accent: dynamicColor(light: light.accent, dark: palette.accent),
                muted: dynamicColor(light: readableTextHex(light.muted, on: light.surface),
                                     dark: readableTextHex(palette.muted, on: palette.surface)),
                string: dynamicColor(light: light.string, dark: palette.string),
                number: dynamicColor(light: light.number, dark: palette.number),
                variable: dynamicColor(light: light.variable, dark: palette.variable)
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
    private static func readableTextHex(_ hex: String, on surface: String) -> String {
        let targetRatio = 4.5
        if BarPalette.contrastRatio(between: hex, and: surface) >= targetRatio {
            return hex
        }
        let surfaceParsed = SketchyBarColor.parse(surface)
        let backgroundIsDark = ((surfaceParsed?.red ?? 0) + (surfaceParsed?.green ?? 0) + (surfaceParsed?.blue ?? 0)) / 3 < 128.0 / 255.0
        let target = backgroundIsDark ? "ffffff" : "000000"
        for step in 1...10 {
            let candidate = mix(hex, target, amount: Double(step) / 10)
            if BarPalette.contrastRatio(between: candidate, and: surface) >= targetRatio {
                return candidate
            }
        }
        return backgroundIsDark ? "#ffffff" : "#000000"
    }

    /// A color that resolves to the light palette in a light appearance
    /// and to the dark palette in a dark one, so the theme follows the
    /// system (or the appearance the user pinned) with no call-site work.
    private static func dynamicColor(light lightHex: String, dark darkHex: String) -> Color {
        Color(NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            guard let parsed = SketchyBarColor.parse(isDark ? darkHex : lightHex) else { return .clear }
            return NSColor(srgbRed: CGFloat(parsed.red),
                           green: CGFloat(parsed.green),
                           blue: CGFloat(parsed.blue),
                           alpha: CGFloat(parsed.alpha))
        })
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

    /// The light twin of palette: a pale tinted background, a white
    /// surface, and the theme hues darkened until they read on white.
    private var lightPalette: (background: String, surface: String, accent: String, muted: String, string: String, number: String, variable: String) {
        switch self {
        case .nord:
            return ("#eceff4", "#ffffff", "#47678c", "#4c566a", "#587539", "#85527f", "#866000")
        case .dracula:
            return ("#f8f8f2", "#ffffff", "#8250df", "#565670", "#6d6d00", "#ad4e00", "#00707a")
        case .monokai:
            return ("#faf8f0", "#ffffff", "#4c7200", "#63604c", "#776800", "#7a3fd1", "#00707a")
        case .tokyoNight:
            return ("#eef1f8", "#ffffff", "#345fbd", "#4a5470", "#3a721c", "#a04e00", "#00707a")
        case .catppuccin:
            return ("#eff1f5", "#ffffff", "#8839ef", "#5c5f77", "#2f7d32", "#a04e00", "#00707a")
        }
    }
}

/// Whether the app follows the system appearance or pins light or dark.
/// The pin is the user's; System leaves the choice to macOS.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    /// The scheme to force on the window hierarchy, or nil to follow
    /// the system when the user did not pin an appearance.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

