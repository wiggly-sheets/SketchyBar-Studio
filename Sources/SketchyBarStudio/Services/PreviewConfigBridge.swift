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

    /// The tree of a Lua config.
    static func plan(forLua source: String) -> BarRenderPlan {
        let file = SbarLuaItemParser.declarations(in: source)
        return plan(style: .lua,
                    items: file.items,
                    bar: file.bars,
                    defaults: file.defaults,
                    warnings: file.warnings)
    }

    /// The tree of a shell config.
    static func plan(forShell source: String) -> BarRenderPlan {
        let parsed = ShellConfigCommandParser.parse(in: source)
        return plan(style: .shell,
                    items: parsed.items,
                    bar: parsed.bar,
                    defaults: parsed.defaults,
                    warnings: parsed.warnings)
    }

    /// The reason of a failed run.
    static func reason(of error: Error) -> String {
        if let failure = error as? LuaConfigRunner.Failure {
            return failure.description
        }
        return error.localizedDescription
    }

    /// The tree of a config a Lua interpreter resolved.
    ///
    /// The items follow the order of the load, and the properties of an
    /// item follow the table of the item. The daemon refuses the second
    /// add of an alias (`src/message.c:190-193`), so the item is the one
    /// of the first declaration and the properties of the later
    /// declarations follow it. The type and the trailing argument of the
    /// add command are the ones of the first declaration too, because the
    /// daemon keeps the item of the first add.
    static func plan(fromResolved resolved: LuaConfigRunner.ResolvedConfig) -> BarRenderPlan {
        var aliases: [String] = []
        var properties: [String: [BarRenderProperty]] = [:]
        var kinds: [String: (type: String, argument: String?)] = [:]
        var origins: [String: BarRenderOrigin] = [:]
        var warnings = [PreviewWarning.luaEntrypoint(resolved.entrypoint)]
        warnings += resolved.warnings

        for item in resolved.items {
            if properties[item.alias] == nil {
                aliases.append(item.alias)
                kinds[item.alias] = (item.type, item.argument)
                origins[item.alias] = BarRenderOrigin(file: item.file, index: item.index)
                warnings.append(contentsOf: PreviewWarning.itemType(item.type,
                                                                     alias: item.alias,
                                                                     argument: item.argument))
            } else {
                warnings.append(PreviewWarning.duplicateAlias(item.alias))
            }
            properties[item.alias, default: []] += item.properties.map { property(of: $0) }
        }

        return BarRenderPlan(
            defaults: resolved.defaults.map { property(of: $0) },
            bar: resolved.bar.map { property(of: $0) },
            items: aliases.map { alias in
                BarRenderItemModel(alias: alias,
                                   properties: properties[alias] ?? [],
                                   type: kinds[alias]?.type ?? "item",
                                   argument: kinds[alias]?.argument ?? nil,
                                   origin: origins[alias])
            },
            warnings: warnings
        )
    }

    /// The draft of the app: the items the parser reads from the text of
    /// the files of a config.
    ///
    /// The files carry the drafts of the app. Every item knows the file
    /// that declared it and the number of the declaration inside that file,
    /// so the draft of a file can be put on the item of the resolved
    /// config that the file declared.
    ///
    /// A file without a draft is left out: the resolved config already
    /// holds its values.
    static func draft(of files: [BarRenderFile], root: URL) -> BarRenderDraft {
        var items: [BarRenderDraftItem] = []

        for file in files {
            guard let contents = file.contents else { continue }
            // A `.lua` file is Lua, a shell file is not. A file without
            // an extension, such as the `sketchybarrc` of the
            // sketchybar-package, is decided by its text.
            guard LuaSourceDetection.isLuaFile(at: file.url, contents: contents) else { continue }

            let relative = ConfigPath.relativePath(of: file.url, from: root) ?? file.url.lastPathComponent
            let disk = SbarLuaItemParser.draftItems(in: diskText(of: file) ?? "")
            let entries = Self.entriesByDeclaration(in: contents)

            for declaration in SbarLuaItemParser.draftItems(in: contents) {
                // Lua keeps the last value of a duplicate key, so the
                // draft of a declaration keeps only the last occurrence
                // of every key, readable or not.
                let collapsed = Self.collapsed(properties: declaration.properties,
                                               unreadable: declaration.unreadable,
                                               entries: entries[declaration.index])
                // A value the parser cannot read is only a problem when the
                // file on disk had a value there: the resolver read the
                // value of the file on disk, and the draft cannot be run.
                let diskItem = disk.first { $0.alias == declaration.alias }
                let unreadable = collapsed.unreadable.filter { value in
                    !(diskItem?.unreadable.contains { $0.keyPath == value.keyPath } ?? false)
                }
                items.append(BarRenderDraftItem(origin: BarRenderOrigin(file: relative, index: declaration.index),
                                                 alias: declaration.alias,
                                                 properties: collapsed.properties,
                                                 unreadable: unreadable))
            }
        }

        return BarRenderDraft(items: items)
    }

    /// The text of a file on disk.
    private static func diskText(of file: BarRenderFile) -> String? {
        try? String(contentsOf: file.url, encoding: .utf8)
    }

    /// The table entries of every `sbar.add` call of a source, by the number of the call.
    ///
    /// The number counts every call of `sbar.add` of the file, the same way
    /// `SbarLuaItemParser.draftItems(in:)` counts them, so the number names
    /// the same declaration on both sides. The entries of a call are in the
    /// order of the source, duplicates included.
    private static func entriesByDeclaration(in source: String) -> [Int: [LuaTableEntry]] {
        var result: [Int: [LuaTableEntry]] = [:]
        var index = 0

        for call in LuaTableParser.parse(source: source).calls where call.path == ["sbar", "add"] {
            let number = index
            index += 1
            guard let table = call.arguments.compactMap({ argument -> LuaTable? in
                if case .table(let table) = argument { return table }
                return nil
            }).first else { continue }
            result[number] = table.entries
        }

        return result
    }

    /// The values of a draft declaration with duplicate keys collapsed.
    ///
    /// Lua keeps the last value of a duplicate key, so the last occurrence
    /// in the source wins: its value, and whether the parser can read it.
    /// A key whose last occurrence the parser cannot read keeps only that
    /// unreadable value, and a key whose last occurrence it can read keeps
    /// only that value. Without the entries of the call the order of the
    /// readable and unreadable values cannot be told apart, so an
    /// unreadable value wins over a readable one, as the overlay did.
    private static func collapsed(properties: [BarRenderProperty],
                                  unreadable: [BarRenderUnreadableValue],
                                  entries: [LuaTableEntry]?) -> (properties: [BarRenderProperty],
                                                                  unreadable: [BarRenderUnreadableValue]) {
        var lastIsReadable: [String: Bool] = [:]

        if let entries {
            for entry in entries where !entry.path.isEmpty {
                switch entry.kind {
                case .string, .number, .boolean:
                    lastIsReadable[entry.path.joined(separator: ".")] = true
                case .expression, .longString, .nilLiteral:
                    lastIsReadable[entry.path.joined(separator: ".")] = false
                }
            }
        } else {
            for property in properties {
                lastIsReadable[property.key] = true
            }
            for value in unreadable {
                lastIsReadable[value.keyPath] = false
            }
        }

        let collapsedProperties = keepingLast(properties.filter { lastIsReadable[$0.key] == true },
                                              key: { $0.key })
        let collapsedUnreadable = keepingLast(unreadable.filter { lastIsReadable[$0.keyPath] == false },
                                              key: { $0.keyPath })
        return (collapsedProperties, collapsedUnreadable)
    }

    /// The last value for every key, in the order of those values.
    private static func keepingLast<T>(_ values: [T], key: (T) -> String) -> [T] {
        var seen: Set<String> = []
        var kept: [T] = []

        for value in values.reversed() where seen.insert(key(value)).inserted {
            kept.append(value)
        }

        return kept.reversed()
    }

    /// The tree of a parsed config.
    ///
    /// The declarations of an alias are merged into one item, so an alias
    /// is unique in the tree. The daemon refuses the second add of an
    /// alias (`src/message.c:190-193`), so the item is the one of the
    /// first declaration. The properties of the later declarations follow
    /// the properties of the first one, so the last value of a property
    /// wins.
    private static func plan(style: Style,
                              items: [StructuredItem],
                              bar: [StructuredItem],
                              defaults: [StructuredItem],
                              warnings: [String]) -> BarRenderPlan {
        var aliases: [String] = []
        var properties: [String: [BarRenderProperty]] = [:]
        var positions: [String: String] = [:]
        var allWarnings = warnings

        for item in items {
            guard !item.alias.isEmpty else { continue }
            if properties[item.alias] == nil {
                aliases.append(item.alias)
                positions[item.alias] = item.addPosition
            } else {
                allWarnings.append(PreviewWarning.duplicateAlias(item.alias, ignoresSecondPosition: style == .shell))
            }
            properties[item.alias, default: []] += item.values.map { property(of: $0) }
        }

        return BarRenderPlan(
            defaults: defaults.flatMap { $0.values.map { property(of: $0) } },
            bar: bar.flatMap { $0.values.map { property(of: $0, key: Self.barKey) } },
            items: aliases.map { alias in
                BarRenderItemModel(alias: alias,
                                   properties: properties[alias] ?? [],
                                   addPosition: positions[alias])
            },
            warnings: allWarnings
        )
    }

    /// Applies the tree to a preview.
    ///
    /// The default item comes first, because it is a snapshot that every
    /// item inherits when it is created (`src/bar_manager.c:463`,
    /// `src/bar_item.c:68`). A default that comes after an item never
    /// reaches that item, so the defaults are set before the first item is
    /// added. The defaults of a plan that holds several files all come
    /// before the first item of every file.
    ///
    /// The answer of the vendored code is not swallowed: a property that
    /// the vendored parser refuses answers with a message, and the app has
    /// to show the user why the property was refused.
    @discardableResult
    static func apply(_ plan: BarRenderPlan, to preview: OpaquePointer?) -> [String] {
        var warnings = plan.warnings

        for property in plan.defaults {
            let code = SketchyBarPreviewC.setDefault(preview, key: property.key, value: property.value)
            warnings.append(contentsOf: messages(of: preview, code: code, property: property, owner: "the default item"))
        }

        for property in plan.bar {
            let code = SketchyBarPreviewC.setBar(preview, key: property.key, value: property.value)
            warnings.append(contentsOf: messages(of: preview, code: code, property: property, owner: "the bar"))
        }

        for item in plan.items {
            if item.type == "event" {
                // The daemon registers a custom event and creates no item
                // for it (`src/message.c:175-185`).
                continue
            }

            let position = Self.addPosition(of: item)
            let code = SketchyBarPreviewC.addItem(preview,
                                                  alias: item.alias,
                                                  type: item.type,
                                                  position: position,
                                                  argument: item.argument)
            if code == SketchyBarPreviewC.Code.itemExists {
                // The daemon refuses the second add of an alias
                // (`src/message.c:190-193`). The properties that follow
                // still apply to the item, so they are sent.
                warnings.append(PreviewWarning.duplicateAlias(item.alias))
            } else if code != SketchyBarPreviewC.Code.ok {
                // The daemon creates the item and removes it again when the
                // position of the add command is illegal
                // (`src/message.c:202-208`), and so does the preview.
                warnings.append("The item '\(item.alias)' was not added. \(Self.message(of: preview))")
                continue
            } else {
                // The daemon says so when the type of the add command is
                // unknown, and the item becomes a plain item
                // (`src/message.c:196-200`).
                let message = Self.message(of: preview)
                if !message.isEmpty {
                    warnings.append(message)
                }
            }

            if code == SketchyBarPreviewC.Code.ok, let position = item.addPosition {
                let property = BarRenderProperty(key: "position", value: position)
                let code = SketchyBarPreviewC.setItem(preview, alias: item.alias, key: property.key, value: property.value)
                warnings.append(contentsOf: messages(of: preview, code: code, property: property, owner: "the item '\(item.alias)'"))
            }

            for property in item.properties {
                let code = SketchyBarPreviewC.setItem(preview, alias: item.alias, key: property.key, value: property.value)
                warnings.append(contentsOf: messages(of: preview, code: code, property: property, owner: "the item '\(item.alias)'"))
            }
        }

        return warnings
    }

    /// The position of the add command of an item.
    ///
    /// The shell style carries the position in the add command
    /// (`sketchybar --add item x right`), and the SbarLua style carries it
    /// in the table of the item (`sbar.add("item", "x", { position = "right" })`).
    /// The daemon removes an item whose add position is missing or illegal
    /// (`src/message.c:202-208`), so the position of the add command is
    /// always sent. The last value of the position wins, like every other
    /// property of an item.
    ///
    /// A config of the SbarLua style can leave the position out. The daemon
    /// removes such an item, but the preview shows it at the position of the
    /// default item, which is the position the preview has always given it.
    private static func addPosition(of item: BarRenderItemModel) -> String {
        if let position = item.addPosition { return position }
        if let position = item.properties.last(where: { $0.key == "position" })?.value { return position }
        return "left"
    }

    /// One property of a parsed value.
    private static func property(of value: StructuredItemValue, key: (String) -> String = { $0 }) -> BarRenderProperty {
        BarRenderProperty(
            key: key(value.keyPath),
            value: PreviewValue.value(for: value.value, keyPath: value.keyPath)
        )
    }

    /// One property of a value a Lua interpreter resolved.
    private static func property(of value: LuaConfigRunner.ResolvedProperty) -> BarRenderProperty {
        BarRenderProperty(
            key: value.key,
            value: PreviewValue.value(for: value.text, keyPath: value.key)
        )
    }

    /// The key of a bar property.
    ///
    /// The app prefixes the key path of a bar value with `bar.`, so the
    /// editor can tell the bar level from the item level. The C API wants
    /// the plain name of the property.
    private static func barKey(_ keyPath: String) -> String {
        keyPath.hasPrefix("bar.") ? String(keyPath.dropFirst(4)) : keyPath
    }

    /// The warnings of one property: the answer of the vendored code and
    /// the message it wrote.
    private static func messages(of preview: OpaquePointer?,
                                 code: Int32,
                                 property: BarRenderProperty,
                                 owner: String) -> [String] {
        let text = Self.message(of: preview)
        guard code != SketchyBarPreviewC.Code.ok || !text.isEmpty else { return [] }
        let reason = text.isEmpty ? "the property was refused" : text
        return ["The property '\(property.key)' of \(owner) was refused: \(reason)"]
    }

    /// The message the vendored code wrote, without the empty lines.
    private static func message(of preview: OpaquePointer?) -> String {
        SketchyBarPreviewC.messages(preview).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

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

/// The value that is sent to the vendored core.
///
/// The vendored parsers read the value as a token and compare it
/// literally, so the value must not keep the spelling of the file: a
/// string that keeps its quotes is not the value the user wrote, and
/// `label = "10:00"` would show the quotes. The parser of the config hands
/// the value of the literal, so the quotes are already gone and they are
/// not removed a second time: `label = { string = "\"10:00\"" }` holds the
/// text `"10:00"`, and that is the text the bar shows. What is left is the
/// spelling of SketchyBar: a boolean is `true` or `false`, and the
/// `updates` property is `on`, `off` or `when_shown`.
enum PreviewValue {
    /// The value of a parsed value.
    static func value(for text: String, keyPath: String) -> String {
        let normalized = SketchyBarBoolean.isBooleanKey(keyPath)
            ? (SketchyBarBoolean.normalized(text) ?? text)
            : text
        return SketchyBarValueRules.normalizedDisplayValue(normalized, keyPath: keyPath)
    }

    /// The value of a draft, in the spelling the daemon receives.
    ///
    /// A colour that is written as a number becomes the hex word of the
    /// number, the way SbarLua writes it (`parse_kv_table`,
    /// `src/parsing.c` of SbarLua). The resolver writes it the same way,
    /// so the value of the draft and the value of the resolver name the
    /// same colour and the draft does not overwrite it by accident.
    static func drafted(_ text: String, keyPath: String) -> String {
        guard writesColourAsHex(keyPath),
              !text.hasPrefix("0x"), !text.hasPrefix("#"),
              let number = UInt64(text) else { return text }
        return String(format: "0x%x", number % 4_294_967_296)
    }

    /// True when the key holds a colour that SbarLua writes as a hex word.
    ///
    /// SbarLua writes a number under `color` and under `border_color` as a
    /// hex word, and the shim of the preview does the same.
    private static func writesColourAsHex(_ keyPath: String) -> Bool {
        let leaf = keyPath.lowercased().split(separator: ".").last.map(String.init) ?? keyPath.lowercased()
        return leaf == "color" || leaf == "border_color"
    }
}

extension BarRenderPlan {
    /// The plan with the draft of the app on top.
    ///
    /// The draft wins for every value it changes: the value of the draft
    /// is the value the user wrote, and the preview shows it. A value the
    /// draft cannot read, such as an expression, keeps the value of the
    /// resolved config, and the warning says so.
    ///
    /// A draft of an item that the resolved config does not have is
    /// reported: the item was typed after the config was resolved, so the
    /// preview cannot show it.
    ///
    /// The plan of the parser has no origin on its items, so the draft
    /// changes nothing there: the path of the parser reads the text of the
    /// files itself.
    func overlaying(draft: BarRenderDraft) -> BarRenderPlan {
        guard !draft.items.isEmpty else { return self }

        var warnings = warnings
        var items = items
        var matched: Set<BarRenderOrigin> = []

        for index in items.indices {
            guard let origin = items[index].origin else { continue }
            guard let drafted = draft.item(at: origin, alias: items[index].alias) else { continue }
            matched.insert(drafted.origin)
            items[index] = items[index].overlaying(draft: drafted, warnings: &warnings)
        }

        for drafted in draft.items where !matched.contains(drafted.origin) {
            // An item whose name the parser cannot read has no match, and
            // the app does not invent one.
            guard !drafted.alias.isEmpty else { continue }
            warnings.append(PreviewWarning.draftItemWithoutResolved(alias: drafted.alias,
                                                                     file: drafted.origin.file,
                                                                     isInTheConfig: items.contains { $0.alias == drafted.alias }))
        }

        return BarRenderPlan(defaults: defaults, bar: bar, items: items, warnings: warnings)
    }
}

extension BarRenderItemModel {
    /// The item with the draft of the app on top.
    ///
    /// A value the draft changes wins: it is the value the user wrote. A
    /// value the draft cannot read, such as an expression, keeps the value
    /// of the resolved config, and the warning says so. A duplicate key
    /// keeps its last value, as Lua does.
    func overlaying(draft: BarRenderDraftItem, warnings: inout [String]) -> BarRenderItemModel {
        var properties = properties

        for index in properties.indices {
            // A value the draft cannot read keeps the value of the
            // resolved config, and the pane says so.
            if let unreadable = draft.unreadable.last(where: { $0.keyPath == properties[index].key }) {
                warnings.append(PreviewWarning.draftValueUnreadable(unreadable, alias: alias))
                continue
            }
            guard let drafted = draft.properties.last(where: { $0.key == properties[index].key }) else { continue }
            let value = PreviewValue.drafted(drafted.value, keyPath: properties[index].key)
            if value != properties[index].value {
                properties[index] = BarRenderProperty(key: properties[index].key, value: value)
            }
        }

        // The values the draft adds: the user typed them, so the preview
        // shows them.
        for (offset, drafted) in draft.properties.enumerated()
            where draft.properties.lastIndex(where: { $0.key == drafted.key }) == offset
                  && !properties.contains(where: { $0.key == drafted.key }) {
            properties.append(BarRenderProperty(key: drafted.key,
                                                value: PreviewValue.drafted(drafted.value, keyPath: drafted.key)))
        }

        // A value the draft adds that the app cannot read is not shown
        // either, so the pane says so as well.
        for (offset, unreadable) in draft.unreadable.enumerated()
            where draft.unreadable.lastIndex(where: { $0.keyPath == unreadable.keyPath }) == offset
                  && !properties.contains(where: { $0.key == unreadable.keyPath }) {
            warnings.append(PreviewWarning.draftValueUnreadable(unreadable, alias: alias))
        }

        return BarRenderItemModel(alias: alias,
                                   properties: properties,
                                   addPosition: addPosition,
                                   type: type,
                                   argument: argument,
                                   origin: origin)
    }
}
