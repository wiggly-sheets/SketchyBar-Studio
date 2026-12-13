import Foundation

extension BarRendererService {
    /// The tree of the files of a config.
    ///
    /// A config that a Lua interpreter can resolve is resolved with it:
    /// the values are the values of the config, the types are the types of
    /// the config and the order is the order of the load, which is the
    /// order of the daemon. The draft of the app is then applied on top of
    /// the resolved tree.
    ///
    /// The run of the Lua is the expensive half of a render, and the pane
    /// renders again on every keystroke of a draft. The run is therefore
    /// kept between renders until a file of the config changes on disk: a
    /// draft changes the text the app holds and not the text on disk, so
    /// the draft never runs the Lua again.
    ///
    /// A config that cannot be resolved with Lua is read by the parser.
    /// The plan of the parser is built only then, and a warning says why
    /// the config was not resolved.
    static func plan(for request: BarRenderRequest) -> BarRenderPlan {
        let plan: BarRenderPlan
        if let root = request.root, let entrypoint = LuaConfigRunner.entrypoint(in: root) {
            do {
                let resolved = try resolvedPlan(of: root,
                                                entrypoint: entrypoint,
                                                signature: diskSignature(of: request.files))
                let draft = PreviewConfigBridge.draft(of: request.files, root: root)
                plan = resolved.overlaying(draft: draft)
            } catch {
                plan = parserFallback(
                    for: request,
                    reason: "The config could not be resolved with Lua: \(PreviewConfigBridge.reason(of: error))",
                    addsFileOrder: true
                )
            }
        } else {
            plan = parserFallback(
                for: request,
                reason: PreviewWarning.noLuaEntrypoint()
            )
        }

        guard let fileOrder = request.fileOrder, !fileOrder.isEmpty else { return plan }
        return plan.reordered(byFileOrder: fileOrder)
    }

    /// The plan of the resolved config, reused while the files on disk are
    /// the same.
    private static func resolvedPlan(of root: URL,
                                     entrypoint: URL,
                                     signature: Int) throws -> BarRenderPlan {
        try resolvedPlans.plan(for: root.standardizedFileURL.path,
                               signature: signature) {
            try PreviewConfigBridge.plan(fromResolved: LuaConfigRunner.resolve(configRoot: root,
                                                                              entrypoint: entrypoint))
        }
    }

    /// The plan of the parser, with a warning that says why it is used.
    ///
    /// The parser reads the text of the files, so the plan holds the drafts
    /// of the app. The parser cannot read the type of an item and it cannot
    /// read a value an expression builds, and the warning names the reason
    /// the parser is used at all.
    ///
    /// The order of the items follows the order of the files, so the pane
    /// says that too when the files come in the order of their names.
    private static func parserFallback(for request: BarRenderRequest,
                                       reason: String,
                                       addsFileOrder: Bool = false) -> BarRenderPlan {
        let parsed = parserPlan(for: request.files, root: request.root)
        var warnings = parsed.warnings
        warnings.append(PreviewWarning.luaFallback(reason))
        if addsFileOrder, request.filesAreInFileOrder {
            warnings.append(PreviewWarning.fileOrder())
        }
        return parsed.withWarnings(warnings)
    }

    /// The file that added each alias of a shell config.
    ///
    /// The whole shell config is parsed as one text, so the parse no longer
    /// knows which file declared an item. The add commands of each file
    /// name the alias and the declaration number, which is the origin the
    /// simulation and the draft need.
    private static func shellOrigins(for files: [(file: BarRenderFile, contents: String)],
                                     root: URL?) -> [String: BarRenderOrigin] {
        var origins: [String: BarRenderOrigin] = [:]
        for entry in files {
            let relative = root.map { ConfigPath.relativePath(of: entry.file.url, from: $0) ?? entry.file.url.lastPathComponent }
                ?? entry.file.url.lastPathComponent
            let adds = ShellConfigCommandParser.addCommands(in: entry.contents)
            for (index, add) in adds.enumerated() where origins[add.alias] == nil {
                origins[add.alias] = BarRenderOrigin(file: relative, index: index)
            }
        }
        return origins
    }

    /// A signature of the files of a config on disk.
    ///
    /// The signature names the text of the files the resolution was built
    /// from, so a plan is reused while the files are the same and is built
    /// again as soon as one of them changes. The draft of a request is not
    /// part of the signature: a draft never changes a file on disk.
    ///
    /// shortcut: a file the config opens itself, such as a JSON table, is
    /// not in the list of the config files, so a change to it is not seen
    /// until another file changes. Upgrade when a config that reads such a
    /// file is common.
    private static func diskSignature(of files: [BarRenderFile]) -> Int {
        FileSignature.of(files.map(\.url))
    }

    /// What a plan of the parser is built for.
    enum ParserPlanPurpose {
        /// The preview: every item names the file that declared it, and a
        /// source without a readable file says so.
        case preview
        /// The live push: the bar is pushed by the name of its items, so
        /// the origin of an item and the warning about the source are not
        /// read.
        case livePush
    }

    /// The tree of the parser: the plan of every file is combined, so the
    /// defaults of the whole config reach every item, and the items keep
    /// the order of the files.
    ///
    /// Every item of a preview file carries the file that declared it and
    /// the number of the declaration, so the simulation can map the item
    /// back to the file the user edits. The parser path has no origin from
    /// the resolver, so the origin is built here; the two paths count the
    /// declarations the same way. A plan for the live push carries no
    /// origin, because the push reads the items by name only.
    static func parserPlan(for files: [BarRenderFile],
                           root: URL?,
                           purpose: ParserPlanPurpose = .preview) -> BarRenderPlan {
        var combined = BarRenderPlan(defaults: [], bar: [], items: [], warnings: [])
        var readable = 0
        var shellFiles: [(file: BarRenderFile, contents: String)] = []

        for file in files {
            guard let contents = contents(of: file) else { continue }
            readable += 1
            // A `.lua` file is Lua, a shell file is not. A file without
            // an extension, such as the `sketchybarrc` of the
            // sketchybar-package, is decided by its text, the same way the
            // bridge decides it.
            let isLua = LuaSourceDetection.isLuaFile(at: file.url, contents: contents)
            if !isLua {
                shellFiles.append((file, contents))
                continue
            }
            // The live push follows the order of the files: a run of shell
            // files is read at its place, so an item of a Lua file is not
            // pushed before an item of a shell file that the loader reads
            // first. The run resolves its `--set` commands against the
            // items the files before it declared, so a value of a later run
            // still reaches the item of an earlier one.
            if case .livePush = purpose, !shellFiles.isEmpty {
                combined = combined.combined(with: shellPlan(for: shellFiles,
                                                             root: root,
                                                             resolvingAgainst: combined.items.map(\.alias)))
                shellFiles.removeAll()
            }
            let filePlan = PreviewConfigBridge.plan(forLua: contents)
            switch purpose {
            case .livePush:
                combined = combined.combined(with: filePlan)
            case .preview:
                let relative = root.map { ConfigPath.relativePath(of: file.url, from: $0) ?? file.url.lastPathComponent }
                    ?? file.url.lastPathComponent
                let withOrigins = BarRenderPlan(
                    defaults: filePlan.defaults,
                    bar: filePlan.bar,
                    bars: filePlan.bars,
                    items: filePlan.items.enumerated().map { index, item in
                        item.withOrigin(BarRenderOrigin(file: relative, index: index))
                    },
                    warnings: filePlan.warnings
                )
                combined = combined.combined(with: withOrigins)
            }
        }

        if !shellFiles.isEmpty {
            // The preview reads the whole shell config as one text, so the
            // declarations of every shell file are in the text itself. The
            // live push reads a run at its place and hands it the items the
            // files before it declared.
            let priorAliases: [String]
            switch purpose {
            case .livePush: priorAliases = combined.items.map(\.alias)
            case .preview: priorAliases = []
            }
            combined = combined.combined(with: shellPlan(for: shellFiles,
                                                         root: root,
                                                         resolvingAgainst: priorAliases))
        }

        switch purpose {
        case .livePush:
            return combined
        case .preview:
            // A source without a readable file paints an empty bar, so the
            // pane has to say that there was nothing to render.
            guard readable > 0 else {
                return combined.withWarnings(combined.warnings + [BarRenderWarning.noReadableFile()])
            }
            return combined
        }
    }

    /// The plan of the whole shell config, read as one text.
    ///
    /// A shell config can add an item in one file and set it in
    /// another. The parser resolves a `--set` against the adds of the
    /// text it reads, so the whole shell config is read as one text.
    /// Every item carries the origin of the file that added it.
    ///
    /// The live push reads a run of shell files at its place in the order
    /// of the loader. `priorAliases` names the items the files before the
    /// run declared, and they are declared in front of the run, so a
    /// `--set` of the run reaches the item of an earlier file too. The
    /// values of the run stay at the place of the run, so a later file
    /// still wins over an earlier one.
    static func shellPlan(for shellFiles: [(file: BarRenderFile, contents: String)],
                          root: URL?,
                          resolvingAgainst priorAliases: [String] = []) -> BarRenderPlan {
        let text = shellFiles.map(\.contents).joined(separator: "\n")
        let parsed = PreviewConfigBridge.plan(forShell: text)
        let resolved: (items: [BarRenderItemModel], droppedAliases: Set<String>) = priorAliases.isEmpty
            ? (parsed.items, [])
            : items(of: text, resolvingAgainst: priorAliases)
        let items = resolved.items
        let origins = shellOrigins(for: shellFiles, root: root)
        return BarRenderPlan(
            defaults: parsed.defaults,
            bar: parsed.bar,
            bars: parsed.bars,
            items: items.enumerated().map { index, item in
                item.withOrigin(origins[item.alias] ?? BarRenderOrigin(
                    file: root.map { ConfigPath.relativePath(of: shellFiles[0].file.url, from: $0) ?? shellFiles[0].file.url.lastPathComponent }
                        ?? shellFiles[0].file.url.lastPathComponent,
                    index: index
                ))
            },
            // An alias whose resolved item was dropped keeps its warning:
            // the run set it, but every value of the set is built by the
            // shell, so no item reaches the preview. An alias that did
            // produce an item stays filtered.
            warnings: parsed.warnings.filter { warning in
                !priorAliases.contains { alias in
                    warning == PreviewWarning.setWithoutAdd(alias)
                        && !resolved.droppedAliases.contains(alias)
                }
            }
        )
    }

    /// The items of a shell text, with the items of the files before it
    /// declared in front of the text.
    ///
    /// The parser resolves a `--set` against the declarations of the text
    /// it reads, so an alias that an earlier file declared is declared
    /// again in front of this text. The declaration carries no values, and
    /// an item that only holds it is dropped: it is the item of the earlier
    /// file, and it was pushed there. The dropped aliases come back with
    /// the items, so the caller can keep the warning of a set that only
    /// held values the shell builds.
    private static func items(of text: String,
                              resolvingAgainst priorAliases: [String]) -> (items: [BarRenderItemModel], droppedAliases: Set<String>) {
        // A plan can hold an alias more than once, so the aliases are
        // declared once.
        var declared: Set<String> = []
        var aliases: [String] = []
        for alias in priorAliases {
            guard declared.insert(alias).inserted else { continue }
            aliases.append(alias)
        }
        let preamble = aliases
            .map { "sketchybar --add item \(shellWord($0)) left" }
            .joined(separator: "\n")
        let plan = PreviewConfigBridge.plan(forShell: preamble + "\n" + text)
        let droppedAliases = Set(plan.items.filter { item in
            declared.contains(item.alias) && item.properties.isEmpty
        }.map(\.alias))
        let items = plan.items.filter { item in
            !(declared.contains(item.alias) && item.properties.isEmpty)
        }
        return (items, droppedAliases)
    }

    /// A word of a shell config, quoted so the shell reads it as one word.
    private static func shellWord(_ word: String) -> String {
        "'" + ShellConfigScanner.escapeSingleQuoted(word) + "'"
    }

    /// The text of a file: the draft of the app, or the file on disk.
    private static func contents(of file: BarRenderFile) -> String? {
        if let contents = file.contents { return contents }
        return try? String(contentsOf: file.url, encoding: .utf8)
    }
}
