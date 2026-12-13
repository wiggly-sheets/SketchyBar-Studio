import Foundation

/// Turns a parsed config into the property assignments of the vendored
/// SketchyBar.
///
/// The bridge is the only place that knows how the spelling of a config
/// becomes the value of a SketchyBar property. It reads the config and
/// calls the C API of the preview, so it never writes to disk.
enum PreviewConfigBridge {
    /// The style a config is written in.
    enum Style {
        /// The SbarLua style, such as `sbar.add("item", "clock", {…})`.
        case lua
        /// The shell style, such as `sketchybar --add item clock right`.
        case shell
    }

    /// The reason of a failed run.
    static func reason(of error: Error) -> String {
        if let failure = error as? LuaConfigRunner.Failure {
            return failure.description
        }
        return error.localizedDescription
    }
}
