import Foundation

/// One property of a parsed config.
///
/// The key is the key path of the property, such as `label.string`, and the
/// value is the value the vendored core receives, such as `10:00`. The
/// value is the semantic value of the config, not its spelling: a string
/// does not keep its quotes.
struct BarRenderProperty: Hashable {
    /// The key path of the property, such as `label.string`.
    let key: String
    /// The value of the property, such as `10:00`.
    let value: String
}

/// The tree of a parsed config.
///
/// The tree holds the properties of the default item, the properties of the
/// bar and the items of the bar. The default item comes first, because
/// every item inherits it when it is created
/// (`src/bar_manager.c:463`, `src/bar_item.c:68`).
struct BarRenderPlan: Hashable {
    /// The properties of the default item.
    let defaults: [BarRenderProperty]
    /// The properties of the bar.
    let bar: [BarRenderProperty]
    /// The properties of every bar declaration, in the order the config
    /// calls `sbar.bar`. A config that calls `sbar.bar` twice declares
    /// two bars; `bar` above is their merged, last-wins view. Empty when
    /// the source gave no declaration, in which case `bar` is the bar.
    let bars: [[BarRenderProperty]]
    /// The items of the bar, in the order of the config.
    let items: [BarRenderItemModel]
    /// The problems of the config that the bridge found while it read it.
    let warnings: [String]

    init(defaults: [BarRenderProperty],
         bar: [BarRenderProperty],
         bars: [[BarRenderProperty]] = [],
         items: [BarRenderItemModel],
         warnings: [String]) {
        self.defaults = defaults
        self.bar = bar
        self.bars = bars
        self.items = items
        self.warnings = warnings
    }

    /// The plan of several files of one config.
    ///
    /// The defaults of every file are concatenated, so they all come
    /// before the first item of every file and an item inherits the
    /// defaults of the whole config, not only the defaults of its own
    /// file. The bar values are merged, the items are concatenated and
    /// the warnings are concatenated.
    func combined(with other: BarRenderPlan) -> BarRenderPlan {
        BarRenderPlan(
            defaults: defaults + other.defaults,
            bar: bar + other.bar,
            bars: bars + other.bars,
            items: items + other.items,
            warnings: warnings + other.warnings
        )
    }

    /// The plan with other warnings, keeping everything else.
    func withWarnings(_ warnings: [String]) -> BarRenderPlan {
        BarRenderPlan(defaults: defaults, bar: bar, bars: bars, items: items, warnings: warnings)
    }
}

/// The draft of the app: the items the parser reads from the text of the
/// files of a config.
///
/// Every item knows the file that declared it and the number of the
/// declaration inside that file, so the draft of a file can be put on the
/// item of the resolved config that the file declared.
struct BarRenderDraft: Hashable {
    /// The items of the draft, in the order of the files.
    let items: [BarRenderDraftItem]

    /// The item of a place, when the draft has one.
    ///
    /// The file and the number name the declaration: the parser counts the
    /// calls of `sbar.add` of the file and the resolver counts them the
    /// same way. The name of the item confirms it, so a draft never lands
    /// on the item of another declaration.
    ///
    /// A file that declares its items in a loop or behind a condition does
    /// not line up, because the calls of the file run more than once or
    /// not at all. The name of the item names the declaration then.
    ///
    /// An item whose name the parser cannot read, such as a name that an
    /// expression builds, has no match: the app does not invent one.
    func item(at origin: BarRenderOrigin, alias: String) -> BarRenderDraftItem? {
        guard !alias.isEmpty else { return nil }
        if let item = items.first(where: { $0.origin == origin && $0.alias == alias }) {
            return item
        }
        // Fallback: match by file + alias only, but only if unambiguous.
        // If multiple draft items share the same alias in the same file,
        // we cannot know which one corresponds to the resolved item.
        let candidates = items.filter { $0.origin.file == origin.file && $0.alias == alias }
        guard candidates.count == 1 else { return nil }
        return candidates.first
    }
}

/// One item of a draft.
struct BarRenderDraftItem: Hashable {
    /// The place the item was declared.
    let origin: BarRenderOrigin
    /// The alias of the item, empty when the item has no name.
    let alias: String
    /// The values the parser can read.
    let properties: [BarRenderProperty]
    /// The values the parser cannot read, such as an expression.
    let unreadable: [BarRenderUnreadableValue]
}

/// A value of a draft that the app cannot read.
///
/// A value that is built by an expression, such as `colors.red`, needs a
/// Lua interpreter to be read. The app cannot run the draft, so it keeps
/// the value of the resolved config and says so.
struct BarRenderUnreadableValue: Hashable {
    /// The key path of the value, such as `icon.color`.
    let keyPath: String
    /// How the value was written.
    let kind: LuaLiteralKind
}

extension BarRenderItemModel {
    /// The item with another origin, keeping everything else.
    func withOrigin(_ origin: BarRenderOrigin) -> BarRenderItemModel {
        BarRenderItemModel(alias: alias,
                           properties: properties,
                           addPosition: addPosition,
                           type: type,
                           argument: argument,
                           origin: origin)
    }
}

extension BarRenderPlan {
    /// The plan with the items in the order of the loader.
    ///
    /// A resolved config keeps the order of the files on disk. The staged
    /// reorder of the app is not on disk, so the items of a file are moved
    /// to the rank of the file. Items without an origin keep their place
    /// after the files the order names, and the declaration index keeps the
    /// items of one file in their own order.
    func reordered(byFileOrder order: [String]) -> BarRenderPlan {
        guard !order.isEmpty else { return self }
        var rank: [String: Int] = [:]
        for (index, file) in order.enumerated() where rank[file] == nil {
            rank[file] = index
        }

        // The ranked items are put back in the slots that items of a ranked
        // file already occupy. An item whose file is not in the order (a
        // file added directly in `init.lua`, or loaded through another
        // module) keeps its place, so the app's approximation of the loader
        // never moves an item the loader does not name.
        let ranked = items.enumerated()
            .filter { $0.element.origin.flatMap { rank[$0.file] } != nil }
            .sorted { lhs, rhs in
                let lhsRank = lhs.element.origin.flatMap { rank[$0.file] } ?? Int.max
                let rhsRank = rhs.element.origin.flatMap { rank[$0.file] } ?? Int.max
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                let lhsIndex = lhs.element.origin?.index ?? lhs.offset
                let rhsIndex = rhs.element.origin?.index ?? rhs.offset
                if lhsIndex != rhsIndex { return lhsIndex < rhsIndex }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        var next = 0
        var reorderedItems: [BarRenderItemModel] = []
        reorderedItems.reserveCapacity(items.count)
        for item in items {
            if item.origin.flatMap({ rank[$0.file] }) != nil, next < ranked.count {
                reorderedItems.append(ranked[next])
                next += 1
            } else {
                reorderedItems.append(item)
            }
        }
        return BarRenderPlan(defaults: defaults,
                             bar: bar,
                             bars: bars,
                             items: reorderedItems,
                             warnings: warnings)
    }
}
