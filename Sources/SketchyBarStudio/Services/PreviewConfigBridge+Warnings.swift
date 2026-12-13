import Foundation

/// The wording of the warnings the bridge produces.
///
/// The wording lives here, so the Lua path and the shell path say the
/// same thing about the same problem.
enum PreviewWarning {
    /// An item type the parser path drops.
    ///
    /// The parsers of the app cannot read the type of an item, so the
    /// parser path drops the item and the preview never shows it. The Lua
    /// path reads the type and keeps the item. The wording of the type is
    /// the same on both paths, and the difference between the paths is in
    /// the sentence that follows it.
    static func unsupportedType(_ type: String, alias: String) -> String {
        let described = typeDescription(type, alias: alias, argument: nil)
            ?? "The preview cannot show the '\(type)' item '\(alias)'."
        return "\(described) \(pathSentence(type, parserPath: true))"
    }

    /// The warnings of the type of an item.
    ///
    /// The daemon has an item for every type but the event
    /// (`src/message.c:175-185`), and the preview shows what it can show
    /// of an item and says what it cannot.
    ///
    /// A type the daemon does not know is not a warning here: the daemon
    /// makes the item a plain item and says so (`src/message.c:196-200`),
    /// and so does the preview.
    static func itemType(_ type: String, alias: String, argument: String?) -> [String] {
        if type == "item" { return [] }
        guard let described = typeDescription(type, alias: alias, argument: argument) else { return [] }
        let sentence = pathSentence(type, parserPath: false)
        return sentence.isEmpty ? [described] : ["\(described) \(sentence)"]
    }

    /// What a type of item shows, in the words that both paths share.
    ///
    /// The wording does not say what the preview does with the item, so
    /// the same words are true on the path that keeps the item and on the
    /// path that drops it.
    private static func typeDescription(_ type: String, alias: String, argument: String?) -> String? {
        switch type {
        case "alias":
            return "The 'alias' item '\(alias)' shows the picture of a menu bar item, which the preview cannot capture."
        case "space":
            return "The 'space' item '\(alias)' shows the picture of a space, which the preview cannot capture."
        case "graph":
            return "The 'graph' item '\(alias)' shows no values yet, because the values come from the script that pushes them."
        case "slider":
            return "The 'slider' item '\(alias)' shows no value yet, because the value comes from the script that pushes it."
        case "bracket":
            return "The 'bracket' item '\(alias)' draws a background around \(members(of: argument))."
        case "event":
            return "The 'event' item '\(alias)' is not shown on the bar, because SketchyBar registers the event and draws nothing for it."
        default:
            return nil
        }
    }

    /// What the path does with an item of a type.
    ///
    /// The two paths differ: the parser path drops the item, and the Lua
    /// path keeps it and shows what it can show of it. The difference is
    /// in this sentence, so the wording of the type stays the same.
    private static func pathSentence(_ type: String, parserPath: Bool) -> String {
        // The daemon creates no item for an event, so nothing of it reaches
        // the preview on either path.
        if type == "event" { return "" }
        if parserPath {
            return "The parser of the app cannot read the type of this item, so the preview does not show it."
        }
        switch type {
        case "alias", "space":
            return "The preview shows it as a placeholder."
        case "graph", "slider":
            return "The preview lays it out with the width of the config."
        case "bracket":
            return "The preview groups the members and draws that background around them."
        default:
            return ""
        }
    }

    /// The members of a bracket, the way a warning names them.
    ///
    /// A bracket draws a background around the items it groups
    /// (`src/group.c:109-138`). The parser path does not read the members
    /// of a bracket, so it names them without the list.
    private static func members(of argument: String?) -> String {
        let names = (argument ?? "").split(separator: " ").map(String.init)
        guard !names.isEmpty else { return "the items it groups" }
        return "the items " + names.map { "'\($0)'" }.joined(separator: ", ")
    }

    /// A value the preview cannot read.
    ///
    /// A value that is built by an expression, such as `colors.red`, needs
    /// a Lua interpreter, so the preview keeps the value SketchyBar has by
    /// default and names the value in its warnings.
    static func skippedValue(_ keyPath: String, kind: LuaLiteralKind) -> String {
        let reason: String
        switch kind {
        case .expression:
            reason = "is built by an expression"
        case .longString:
            reason = "is a long string"
        case .nilLiteral:
            reason = "is nil"
        case .string, .number, .boolean:
            return ""
        }
        return "The value of '\(keyPath)' \(reason), so the preview shows the value SketchyBar has by default, not the value of the config."
    }

    /// The alias of an item that is built by an expression.
    static func expressionAlias() -> String {
        "The alias of an item is built by an expression, so the preview cannot show the item. SketchyBar shows it under the name of the expression."
    }

    /// An item without a name.
    ///
    /// SbarLua names an item without a name `item_<N>`, with a counter of
    /// the process (`src/sketchybar.c:405-407`).
    static func unnamedItem(generated: Bool) -> String {
        if generated {
            return "The item has no name. SketchyBar gives it a generated name (item_0, item_1, ...), so the preview cannot show it."
        }
        return "The item has no name, so SketchyBar does not keep it and the preview cannot show it."
    }

    /// An alias that is added twice.
    ///
    /// The daemon refuses the second add of an alias
    /// (`src/message.c:190-193`), so the item is the one of the first
    /// declaration. The properties of the later declarations are applied
    /// to it, and the last value of a property wins.
    ///
    /// The shell style carries the position in the add command, and the
    /// daemon refuses the whole second add, so the position of the second
    /// add is ignored.
    static func duplicateAlias(_ alias: String, ignoresSecondPosition: Bool = false) -> String {
        var warning = "The alias '\(alias)' is added twice. SketchyBar keeps the first item; the properties of the second declaration are applied, and the last value of a property wins."
        if ignoresSecondPosition {
            warning += " The position of the second add is ignored."
        }
        return warning
    }

    /// A property that the shell builds.
    static func dynamicValue(_ keyPath: String) -> String {
        "The value of '\(keyPath)' is built by the shell, so the preview shows the value SketchyBar has by default, not the value of the config."
    }

    /// An item that is set but never added.
    static func setWithoutAdd(_ alias: String) -> String {
        "The item '\(alias)' is set but never added, so the preview cannot show it."
    }

    /// An item that is added without a position.
    ///
    /// The daemon creates the item and removes it again
    /// (`src/message.c:202-208`).
    static func addWithoutPosition(_ alias: String) -> String {
        "The item '\(alias)' is added without a position, so SketchyBar removes it and the preview cannot show it."
    }

    /// A file that holds no call of the SketchyBar binary.
    static func noSketchyBarCommand() -> String {
        "The file holds no SketchyBar command, so it adds nothing to the preview."
    }

    /// The config was not resolved with Lua, so the parser path was used.
    static func luaFallback(_ reason: String) -> String {
        "The config was not resolved with Lua, so the preview shows the values the parser can read. \(reason)"
    }

    /// The config has no Lua file to run.
    ///
    /// The runner runs the `sketchybarrc` when that file is Lua and the
    /// `init.lua` of the config otherwise, so a config without either has
    /// no Lua entrypoint. Such a config is a shell config, and the parser
    /// path is the only path for it.
    static func noLuaEntrypoint() -> String {
        "The config has no Lua entrypoint: its 'sketchybarrc' is not a Lua file and it has no 'init.lua'."
    }

    /// The file the Lua path ran.
    ///
    /// The daemon runs the config file through the shell (`exec_config_file`,
    /// `src/hotload.c`), so the file the preview runs is a guess: the
    /// preview runs the `sketchybarrc` when that file is Lua, and the
    /// `init.lua` of the config otherwise. The user has to know which file
    /// the preview ran.
    static func luaEntrypoint(_ name: String) -> String {
        if name == "sketchybarrc" {
            return "The preview ran the 'sketchybarrc' of the config as its entrypoint, because that file is Lua."
        }
        return "The preview ran '\(name)' as the entrypoint of the config, because the 'sketchybarrc' of the config is not a Lua file. The daemon runs the 'sketchybarrc' through the shell, so the preview may have resolved a different config."
    }

    /// The items are in the order of the files and not in the order of the
    /// loader.
    ///
    /// A config that a Lua interpreter resolves is rendered in the order
    /// of the load, which is the order of the daemon. A config that the
    /// parser reads is rendered in the order of its files.
    static func fileOrder() -> String {
        "The items are rendered in file order and not in loader order."
    }

    /// A value of the draft that the app cannot read.
    ///
    /// A value that is built by an expression, such as `colors.red`, needs
    /// a Lua interpreter. The app cannot run the draft, so the preview
    /// keeps the value of the resolved config and the user is told that
    /// the edit is not shown.
    static func draftValueUnreadable(_ value: BarRenderUnreadableValue, alias: String) -> String {
        let reason: String
        switch value.kind {
        case .expression:
            reason = "is an expression"
        case .longString:
            reason = "is a long string"
        case .nilLiteral:
            reason = "is nil"
        case .string, .number, .boolean:
            return ""
        }
        return "The value of '\(value.keyPath)' of the item '\(alias)' \(reason), so the preview cannot show your edit."
    }

    /// An item of the draft that the resolved config does not have.
    ///
    /// The item was typed after the config was resolved, so the preview
    /// cannot show it. The user has to know that the item is missing.
    static func draftItemWithoutResolved(alias: String, file: String, isInTheConfig: Bool) -> String {
        if isInTheConfig {
            return "The preview cannot show your edit for the item '\(alias)' of the file '\(file)'."
        }
        return "The item '\(alias)' of the file '\(file)' is not in the config the preview resolved, so the preview cannot show your edit."
    }
}
