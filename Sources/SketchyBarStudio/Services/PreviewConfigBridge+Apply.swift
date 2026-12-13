import Foundation

extension PreviewConfigBridge {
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
    static func apply(_ plan: BarRenderPlan, to preview: OpaquePointer?, excludingBar: Bool = false) -> [String] {
        var warnings = plan.warnings

        for property in plan.defaults {
            let code = SketchyBarPreviewC.setDefault(preview, key: property.key, value: property.value)
            warnings.append(contentsOf: messages(of: preview, code: code, property: property, owner: "the default item"))
        }

        if !excludingBar {
            warnings.append(contentsOf: applyBarProperties(plan.bar, to: preview))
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

    /// Applies one bar declaration's properties to the preview.
    ///
    /// A config that calls `sbar.bar` more than once declares several
    /// bars; the render applies each declaration in turn and reads the
    /// bar back between declarations (see `BarRendererService.render`).
    @discardableResult
    static func applyBarProperties(_ properties: [BarRenderProperty], to preview: OpaquePointer?) -> [String] {
        var warnings: [String] = []
        for property in properties {
            let code = SketchyBarPreviewC.setBar(preview, key: property.key, value: property.value)
            warnings.append(contentsOf: messages(of: preview, code: code, property: property, owner: "the bar"))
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
