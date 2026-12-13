import Foundation
import SwiftUI

/// The detected theme pattern, the selected palette, and the apply and
/// restore actions of the Bar Theme settings tab.
final class BarThemeSettingsModel: ObservableObject {
    struct Status {
        let message: String
        let isError: Bool
    }

    @Published private(set) var pattern: BarThemePattern = .noThemesFolder
    @Published private(set) var activeThemeName: String?
    @Published var selectedPaletteID: String? = BarPalette.all.first?.id
    @Published private(set) var status: Status?
    @Published private(set) var canRestore = false

    var selectedPalette: BarPalette? {
        BarPalette.all.first { $0.id == selectedPaletteID }
    }

    var hasSupportedPattern: Bool {
        switch pattern {
        case .themedPointer, .luaVariable, .literalRequire:
            return true
        case .themedPointerMissing, .noThemesFolder, .ambiguous, .shellConfigUnsupported:
            return false
        }
    }

    func clearStatus() {
        status = nil
    }

    func refresh(configRoot: URL) {
        let service = BarThemeService(configRoot: configRoot)
        pattern = service.detect()
        activeThemeName = service.activeTheme()?.name
        canRestore = service.previousThemeName() != nil

        if selectedPaletteID == nil || selectedPalette == nil {
            selectedPaletteID = BarPalette.all.first?.id
        }
        if let activeThemeName,
           let matching = BarPalette.all.first(where: { $0.displayName == activeThemeName }) {
            selectedPaletteID = matching.id
        }
    }

    func apply(configRoot: URL) {
        guard let palette = selectedPalette else { return }
        let service = BarThemeService(configRoot: configRoot)
        do {
            let result = try service.apply(palette)
            if result.wroteThemeFile || result.wrotePointer || result.wroteSelection {
                status = Status(message: "Applied \(palette.displayName). Reload SketchyBar to see it.", isError: false)
            } else {
                status = Status(message: "\(palette.displayName) is already active.", isError: false)
            }
        } catch {
            status = Status(message: error.localizedDescription, isError: true)
        }
        refresh(configRoot: configRoot)
    }

    func restore(configRoot: URL) {
        let service = BarThemeService(configRoot: configRoot)
        do {
            let name = try service.restorePreviousTheme()
            status = Status(message: "Restored \(name). Reload SketchyBar to see it.", isError: false)
        } catch {
            status = Status(message: error.localizedDescription, isError: true)
        }
        refresh(configRoot: configRoot)
    }
}
