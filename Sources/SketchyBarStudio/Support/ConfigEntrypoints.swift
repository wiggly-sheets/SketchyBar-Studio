import Foundation

/// The entrypoint file names of a SketchyBar config root.
///
/// This list is the one canonical answer to which files can start a
/// config, in priority order. It lives in Support so the Lua runner can
/// use it without depending on Services, and Services reference it
/// instead of keeping a copy.
enum ConfigEntrypoints {
    /// The files SketchyBar loads on its own. Same list the activation
    /// service uses, so both agree on what an entrypoint is.
    static let names = [
        "init.lua",
        "sketchybarrc",
        ".sketchybarrc",
        "init.sh",
        "loader.sh"
    ]

    /// The init file of a folder, in Lua or in shell.
    static let folderInitNames = ["init.lua", "init.sh"]

    /// The Lua-capable entrypoints in the Lua runner's priority: a Lua
    /// sketchybarrc or .sketchybarrc first, then init.lua. The canonical
    /// order tries init.lua first, so the runner's priority differs
    /// from names and is spelled out here.
    static let luaPriorityNames = ["sketchybarrc", ".sketchybarrc", "init.lua"]

    /// The Lua entrypoint names in the runner's priority order, limited
    /// to names the canonical list still holds.
    static var luaNamesInPriorityOrder: [String] {
        luaPriorityNames.filter { names.contains($0) }
    }

    /// The entrypoint files of a config root that exist, in the priority
    /// order of names.
    static func existing(in root: URL) -> [URL] {
        names
            .map { root.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}