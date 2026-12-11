import CSketchyBar
import CSketchyBarTestSupport
import Foundation

/// The test-only accessors of the preview core.
///
/// The C API exports them for the tests of the preview core. The app never
/// calls them, so the Swift wrappers live in the test target and the app
/// target does not mention them.
enum BarPreviewTestAccessors {
    /// The fixed width of an item, or nil when the item has none.
    static func itemWidth(_ handle: OpaquePointer?, alias: String) -> Int? {
        alias.withCString { aliasPointer in
            let width = sb_preview_test_item_width(handle, aliasPointer)
            return width < 0 ? nil : Int(width)
        }
    }

    /// The left padding of the background of an item.
    static func itemPaddingLeft(_ handle: OpaquePointer?, alias: String) -> Int? {
        alias.withCString { aliasPointer in
            let padding = sb_preview_test_item_padding_left(handle, aliasPointer)
            return padding < 0 ? nil : Int(padding)
        }
    }

    /// The serialized form of an item, the same text `sketchybar --query
    /// <item>` answers with.
    static func itemSerialization(_ handle: OpaquePointer?, alias: String) -> String? {
        alias.withCString { aliasPointer in
            guard let pointer = sb_preview_test_item_serialize(handle, aliasPointer) else { return nil }
            defer { free(pointer) }
            return String(cString: pointer)
        }
    }

    /// The environment the child of the script runner receives, one
    /// "KEY=VALUE" per line.
    static func childEnvironment() -> String {
        guard let pointer = sb_preview_test_child_environment() else { return "" }
        defer { free(pointer) }
        return String(cString: pointer)
    }

    /// Sets the height of the menu bar above the bar, in points. Zero means
    /// there is no menu bar and the bar starts at the top of the display.
    /// The call comes after `setDisplay` and before the render: the menu
    /// bar moves the bar down. The app itself never
    /// sets it (the preview defaults to a plain display); it models the
    /// machine and the tests pin the bar geometry with it.
    @discardableResult
    static func setMenuBar(_ handle: OpaquePointer?, heightPoints: Double) -> Int32 {
        sb_preview_set_menu_bar(handle, heightPoints)
    }

    /// Sets whether the virtual display is the built-in display of the
    /// machine, and so has the notch of a notched Mac.
    ///
    /// The daemon asks CoreGraphics, and the answer decides whether the
    /// notch of the bar applies (`src/bar.c:201`, `src/bar.c:438`). The
    /// preview has no window server, so the answer is a parameter of the
    /// virtual display. The width, the offset and the height of the notch
    /// are the bar properties `notch_width`, `notch_offset` and
    /// `notch_display_height`, exactly as in the daemon. The app itself
    /// never sets it; the tests pin the notch geometry with it.
    @discardableResult
    static func setNotch(_ handle: OpaquePointer?, hasNotch: Bool) -> Int32 {
        sb_preview_set_notch(handle, hasNotch ? 1 : 0)
    }

    /// The bitmap of an item, at the scale of the backing bitmap.
    static func itemImage(_ handle: OpaquePointer?, alias: String) -> CGImage? {
        guard let handle else { return nil }
        return alias.withCString { aliasPointer in
            sb_preview_test_item_image(handle, aliasPointer)?.takeRetainedValue()
        }
    }
}
