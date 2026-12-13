import Foundation

extension PreviewConfigBridge {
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
            bars: resolved.bars.map { $0.map { property(of: $0) } },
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
            bars: bar.map { $0.values.map { property(of: $0, key: Self.barKey) } },
            items: aliases.map { alias in
                BarRenderItemModel(alias: alias,
                                   properties: properties[alias] ?? [],
                                   addPosition: positions[alias])
            },
            warnings: allWarnings
        )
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
        let leaf = KeyPathLeaf.leaf(of: keyPath)
        return leaf == "color" || leaf == "border_color"
    }
}
