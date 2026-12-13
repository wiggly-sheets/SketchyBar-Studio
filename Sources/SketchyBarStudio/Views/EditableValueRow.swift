import SwiftUI

struct EditableValueRow: View {
    let value: LuaEditableValue
    let file: ConfigFile
    let theme: AppTheme
    let isSelected: Bool
    let isEditable: Bool
    let onSelect: () -> Void
    let onChange: (String) -> Void

    @State private var isShowingDoc = false

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(value.keyPath)
                            .font(.body)
                            .fontWeight(.medium)
                            .onTapGesture { onSelect() }

                        if let doc {
                            Button {
                                isShowingDoc = true
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.caption)
                                    .hitArea()
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Option reference for \(value.keyPath)")
                            .accessibilityLabel("Option reference for \(value.keyPath)")
                            .popover(isPresented: $isShowingDoc) {
                                OptionDocPopover(keyPath: value.keyPath, doc: doc)
                            }
                        }
                    }

                    Text(value.isMissingFromFile ? "Not in file any more - draft kept" : "\(value.displayLine) - \(value.kind.rawValue)")
                        .font(.caption)
                        .foregroundStyle(value.isMissingFromFile ? Color.errorRed : Color.secondary)
                        .onTapGesture { onSelect() }
                }
                .frame(width: 240, alignment: .leading)

                editor
                    .disabled(!isEditable)
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            onSelect()
                        }
                    )

                if value.draftValue != value.originalValue {
                    Image(systemName: "circle.fill")
                        .foregroundStyle(Color.warningOrange)
                        .help(value.isMissingFromFile ? "Unsaved change - the key is no longer in the file" : "Unsaved change")
                } else {
                    Color.clear.frame(width: 12, height: 12)
                }
            }
        }
        .padding(12)
        .background(theme.surface.opacity(isSelected ? 0.52 : 0.28), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(theme.accent.opacity(isSelected ? 0.72 : 0.18), lineWidth: isSelected ? 1.5 : 1)
        )
    }

    @ViewBuilder
    private var editor: some View {
        if value.isFontValue {
            fontEditor
        } else if value.isWidthValue {
            widthEditor
        } else if value.hasSuggestedValues {
            Picker("Value", selection: Binding(get: { value.draftValue }, set: onChange)) {
                ForEach(value.suggestedValues, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 260, alignment: .leading)
            .help(helpText(value.keyPath))
        } else {
            manualEditor
        }
    }

    /// The reference entry of the row, when the option has one.
    private var doc: SketchyBarOptionDoc? {
        SketchyBarOptionDocs.doc(for: value.keyPath)
    }

    /// Adds the summary of the reference entry to a tooltip, so the text is
    /// also readable without opening the popover.
    private func helpText(_ text: String) -> String {
        guard let summary = doc?.summary else { return text }
        return "\(text)\n\(summary)"
    }

    private var widthEditor: some View {
        HStack {
            Picker(
                "Width mode",
                selection: Binding(
                    get: { value.draftValue == "dynamic" ? "dynamic" : "custom" },
                    set: { onChange($0 == "dynamic" ? "dynamic" : numericFallback) }
                )
            ) {
                Text("dynamic").tag("dynamic")
                Text("number").tag("custom")
            }
            .labelsHidden()
            .frame(maxWidth: 140)
            .help(helpText("\(value.keyPath): switch between a dynamic width and a fixed number of points"))

            ValidatedNumberField(
                title: "Width",
                value: value.draftValue == "dynamic" ? "" : value.draftValue,
                onCommit: onChange
            )
            .frame(maxWidth: 110)
            .disabled(value.draftValue == "dynamic")
        }
    }

    /// The width to use when the mode switches back to a number. The draft
    /// wins, then the value in the file, then the last numeric width of the
    /// same file. It never writes a zero width.
    private var numericFallback: String {
        let siblings = file.values
            .filter { $0.isWidthValue && $0.id != value.id }
            .map(\.draftValue)
        return SketchyBarValueRules.numericWidthFallback(
            draft: value.draftValue,
            original: value.originalValue,
            siblingWidths: siblings
        )
    }

    private var fontEditor: some View {
        HStack {
            Button {
                FontPanelController.shared.showFontPanel(
                    keyPath: value.keyPath,
                    currentValue: value.draftValue,
                    onChange: onChange
                )
            } label: {
                Label("Choose Font...", systemImage: "textformat")
            }
            .help(helpText("\(value.keyPath): pick a font family, style and size"))

            TextField("Value", text: Binding(get: { value.draftValue }, set: onChange))
                .textFieldStyle(.roundedBorder)
                .help(helpText(value.keyPath))
        }
    }

    @ViewBuilder
    private var manualEditor: some View {
        switch value.kind {
        case .boolean:
            Toggle(
                value.keyPath,
                isOn: Binding(
                    get: { SketchyBarBoolean.normalized(value.draftValue) == "true" },
                    set: { onChange($0 ? "true" : "false") }
                )
            )
            .labelsHidden()
            .accessibilityLabel(value.keyPath)
            .help(helpText("\(value.keyPath): turn this option on or off"))
        case .color:
            colorEditor
        case .number:
            ValidatedNumberField(title: "Value", value: value.draftValue, onCommit: onChange)
                .frame(maxWidth: 240)
                .help(helpText(value.keyPath))
        case .string:
            TextField("Value", text: Binding(get: { value.draftValue }, set: onChange))
                .textFieldStyle(.roundedBorder)
                .help(helpText(value.keyPath))
        }
    }

    private var colorEditor: some View {
        HStack(spacing: 6) {
            ColorPicker(
                "Color",
                selection: Binding(
                    get: { Color(hexLike: value.draftValue) },
                    set: { onChange(SketchyBarColor.hexString(from: $0, preservingFormatOf: colorFormatReference)) }
                ),
                supportsOpacity: true
            )
            .labelsHidden()
            .help(helpText("\(value.keyPath): pick a color. The format of the current value is kept"))

            TextField("Value", text: Binding(get: { value.draftValue }, set: onChange))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 150)
                .help(helpText(value.keyPath))

            if colorIsUnreadable {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.warningOrange)
                    .help("This color cannot be read. Use a hex value such as #ff8800 or 0xffff8800.")
                    .accessibilityLabel("Warning: this color cannot be read")
            }
        }
    }

    /// The value the color format is taken from: the value in the file, or
    /// the draft when the file value cannot be read.
    private var colorFormatReference: String {
        SketchyBarColor.parse(value.originalValue) != nil ? value.originalValue : value.draftValue
    }

    private var colorIsUnreadable: Bool {
        SketchyBarColor.parse(value.draftValue) == nil
    }
}
