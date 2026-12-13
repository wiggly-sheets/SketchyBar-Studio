import Foundation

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

        return BarRenderPlan(defaults: defaults, bar: bar, bars: bars, items: items, warnings: warnings)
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