import AppKit
import Foundation

/// A display the bar can be rendered for.
struct BarRenderDisplay: Identifiable, Hashable {
    /// The id of the display, so the choice of the user survives a reload.
    let id: String
    /// The name of the display, for the user.
    let name: String
    /// The width of the display, in points.
    let widthPoints: Double
    /// The height of the display, in points.
    let heightPoints: Double
}

/// The displays of the machine.
///
/// The screens are read on the main thread only, because `NSScreen`
/// belongs to the main thread.
@MainActor
enum BarRenderDisplays {
    /// Every display of the machine.
    static func all() -> [BarRenderDisplay] {
        NSScreen.screens.map(display)
    }

    /// The display the app is on.
    static func main() -> BarRenderDisplay? {
        guard let screen = NSScreen.main else { return nil }
        return display(screen)
    }

    /// The display of a screen.
    private static func display(_ screen: NSScreen) -> BarRenderDisplay {
        BarRenderDisplay(id: id(of: screen),
                         name: screen.localizedName,
                         widthPoints: Double(screen.frame.width),
                         heightPoints: Double(screen.frame.height))
    }

    /// The id of a display.
    ///
    /// The number of the screen in the device description is the number
    /// the window server knows, so it is the same on every read.
    static func id(of screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number.map { String($0.intValue) } ?? screen.localizedName
    }
}
