import AppKit
import CoreGraphics
import SwiftUI

/// The coordinate space the simulation gestures use.
enum SimulationCoordinateSpace {
    /// The space of the drawn bar. A drag is measured against this space, so
    /// a handle that moves under the pointer does not change the width it
    /// already produced.
    static let name = "sketchybar-simulation"
}

/// Where an item goes when it is dropped on the bar.
enum SimulationDrop {
    /// The position of the drop: the third of the bar the pointer is over.
    ///
    /// The bar lays its items out as left, center and right, so the thirds
    /// are the positions the drop can pick. The center third is generous:
    /// an item is dropped where the pointer is, not where the item happens
    /// to be.
    static func position(forX x: CGFloat, barWidth: CGFloat) -> BarPreviewPosition {
        guard barWidth > 0 else { return .left }
        let ratio = x / barWidth
        if ratio < 1.0 / 3.0 { return .left }
        if ratio > 2.0 / 3.0 { return .right }
        return .center
    }

    /// The item a drop goes before or after, when the bar has one.
    ///
    /// The target is the first item of the position whose centre is to the
    /// right of the drop. A drop to the right of every item of the position
    /// targets the last item `after` it.
    static func target(forX x: CGFloat,
                       position: BarPreviewPosition,
                       barWidth: CGFloat,
                       rects: [String: CGRect]) -> (alias: String, after: Bool)? {
        let candidates = rects
            .filter { $0.value.width > 0 && $0.value.midX >= 0 && $0.value.midX <= barWidth }
            .filter { Self.position(forX: $0.value.midX, barWidth: barWidth) == position }
            .sorted { $0.value.midX < $1.value.midX }
        guard !candidates.isEmpty else { return nil }
        if let first = candidates.first(where: { $0.value.midX >= x }) {
            return (first.key, false)
        }
        return candidates.last.map { ($0.key, true) }
    }

}

/// The click, drag and resize layer over the rendered bar.
struct SimulationOverlay: View {
    @ObservedObject var store: SketchyBarStore
    let theme: AppTheme
    let layout: BarRenderLayout
    let barWidth: CGFloat
    let barRects: [String: CGRect]
    let origins: [String: BarRenderOrigin]
    @Binding var selectedAlias: String?
    let onOpen: (String) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The empty part of the bar clears the selection. It sits under
            // the items, so a click on an item never reaches it.
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .frame(width: layout.drawnSize.width, height: layout.drawnSize.height)
                .onTapGesture { selectedAlias = nil }

            ForEach(orderedAliases, id: \.self) { alias in
                if let barRect = barRects[alias] {
                    let rect = SimulationGeometry.drawnRect(forBarRect: barRect, layout: layout)
                    itemOverlay(alias: alias, rect: rect)
                }
            }

            if let alias = selectedAlias,
               let barRect = barRects[alias],
               let widthValue = widthValue(for: alias) {
                let rect = SimulationGeometry.drawnRect(forBarRect: barRect, layout: layout)
                SimulationResizeHandle(theme: theme,
                                       value: widthValue,
                                       height: max(12, rect.height),
                                       pointsPerBarPoint: SimulationGeometry.pointsPerBarPoint(layout: layout),
                                       onResize: { store.update(valueID: widthValue.id, draftValue: $0) })
                    .offset(x: rect.maxX - 4, y: rect.minY)
            }
        }
        .frame(width: layout.drawnSize.width, height: layout.drawnSize.height, alignment: .topLeading)
    }

    /// The aliases in the order of the bar, so the overlays stack the way
    /// the items are drawn.
    private var orderedAliases: [String] {
        barRects
            .filter { $0.value.width > 0 && $0.value.midX >= 0 && $0.value.midX <= barWidth }
            .keys
            .sorted { lhs, rhs in
                (barRects[lhs]?.minX ?? 0) < (barRects[rhs]?.minX ?? 0)
            }
    }

    private func itemOverlay(alias: String, rect: CGRect) -> some View {
        let isSelected = selectedAlias == alias
        return RoundedRectangle(cornerRadius: 4)
            .fill(isSelected ? theme.accent.opacity(0.26) : Color.clear)
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isSelected ? theme.accent : theme.accent.opacity(0.24),
                            lineWidth: isSelected ? 2 : 1)
            }
            .frame(width: max(1, rect.width), height: max(1, rect.height))
            .contentShape(Rectangle())
            .offset(x: rect.minX, y: rect.minY)
            .onTapGesture(count: 2) {
                onOpen(alias)
            }
            .onTapGesture {
                selectedAlias = alias
                if let file = store.configFile(for: origins[alias]) {
                    store.selectedFileID = file.id
                }
            }
            .draggable(alias)
            .help(helpText(for: alias))
            .accessibilityElement()
            .accessibilityLabel("Item \(alias)")
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction {
                selectedAlias = alias
                if let file = store.configFile(for: origins[alias]) {
                    store.selectedFileID = file.id
                }
            }
            .accessibilityAction(named: "Edit file") { onOpen(alias) }
            .contextMenu {
                if let file = store.configFile(for: origins[alias]) {
                    Button("Edit \(file.displayName)") { onOpen(alias) }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    }
                    if file.activationReference != nil {
                        Divider()
                        Button("Move Earlier") {
                            store.moveItem(fileID: file.id, direction: .up)
                        }
                        Button("Move Later") {
                            store.moveItem(fileID: file.id, direction: .down)
                        }
                        Button("Deactivate \(alias)") {
                            store.setActive(false, fileID: file.id)
                        }
                    }
                    if let width = widthValue(for: alias) {
                        Divider()
                        Button("Wider") {
                            let current = Double(width.draftValue) ?? 1
                            store.update(valueID: width.id, draftValue: String(Int(current.rounded()) + 1))
                        }
                        Button("Narrower") {
                            let current = Double(width.draftValue) ?? 1
                            store.update(valueID: width.id, draftValue: String(max(1, Int(current.rounded()) - 1)))
                        }
                    }
                }
            }
    }

    /// The width value of the item, when it has a numeric width.
    private func widthValue(for alias: String) -> LuaEditableValue? {
        guard let file = store.configFile(for: origins[alias]) else { return nil }
        return file.values.last {
            $0.keyPath.lowercased() == "width" && Double($0.draftValue) != nil
        }
    }

    private func helpText(for alias: String) -> String {
        guard let file = store.configFile(for: origins[alias]) else {
            return "\(alias): click to select. Drag to move."
        }
        return "\(alias) — \(file.displayName)\nClick to select, drag to move, double-click to edit the file."
    }
}

/// The handle that resizes an item of the rendered bar.
///
/// The handle only appears when the item has a numeric width, because a
/// dynamic width has no number to change. The drag is in the points of the
/// bar, so the width the user sees is the width the bar gets.
private struct SimulationResizeHandle: View {
    let theme: AppTheme
    let value: LuaEditableValue
    let height: CGFloat
    let pointsPerBarPoint: CGFloat
    let onResize: (String) -> Void

    @State private var startingWidth: Double?
    @State private var startLocation: CGFloat?

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(theme.accent)
            .frame(width: 7, height: height)
            .contentShape(Rectangle().inset(by: -7))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(SimulationCoordinateSpace.name))
                    .onChanged { gesture in
                        guard pointsPerBarPoint > 0 else { return }
                        if startingWidth == nil {
                            startingWidth = Double(value.draftValue) ?? 0
                            startLocation = gesture.location.x
                        }
                        // The gesture is in the space of the bar, and the
                        // start point is kept, so a handle that moves with
                        // the drag stays under the pointer instead of
                        // feeding its own movement back into the width.
                        let delta = Double((gesture.location.x - (startLocation ?? gesture.location.x))
                            / pointsPerBarPoint)
                        let width = max(1, (startingWidth ?? 0) + delta)
                        onResize(formatBarNumber(width.rounded()))
                    }
                    .onEnded { _ in
                        startingWidth = nil
                        startLocation = nil
                    }
            )
            .help("Drag to change the width of \(value.keyPath)")
            .accessibilityLabel("Resize width")
            .accessibilityValue(value.draftValue)
            .accessibilityAdjustableAction { direction in
                let current = Double(value.draftValue) ?? 1
                switch direction {
                case .increment:
                    onResize(formatBarNumber(max(1, current + 1)))
                case .decrement:
                    onResize(formatBarNumber(max(1, current - 1)))
                @unknown default:
                    break
                }
            }
    }

}

private protocol StoreBindingProvider {
    var store: SketchyBarStore { get }
}

extension StoreBindingProvider {
    func binding(for value: LuaEditableValue) -> Binding<String> {
        Binding(
            get: { value.draftValue },
            set: { store.update(valueID: value.id, draftValue: $0) }
        )
    }

    @ViewBuilder
    func colorField(_ value: LuaEditableValue) -> some View {
        HStack(spacing: 6) {
            ColorPicker("Color",
                        selection: Binding(
                            get: { Color(hexLike: value.draftValue) },
                            set: { store.update(valueID: value.id, draftValue: SketchyBarColor.hexString(from: $0, preservingFormatOf: value.draftValue)) }),
                        supportsOpacity: true)
                .labelsHidden()

            TextField("Color", text: binding(for: value))
                .textFieldStyle(.roundedBorder)
        }
    }
}

/// One inspector field. The field is only shown when the config sets the
/// value, because a missing value cannot be written safely from here.
private struct InspectorField<Content: View>: View {
    let title: String
    let value: LuaEditableValue?
    let theme: AppTheme
    let content: (LuaEditableValue) -> Content

    init(title: String,
         value: LuaEditableValue?,
         theme: AppTheme,
         @ViewBuilder content: @escaping (LuaEditableValue) -> Content) {
        self.title = title
        self.value = value
        self.theme = theme
        self.content = content
    }

    var body: some View {
        if let value {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(theme.muted)
                content(value)
            }
        }
    }
}

/// The inspector of the selected item of the simulation.
struct SimulationItemInspector: View, StoreBindingProvider {
    @ObservedObject var store: SketchyBarStore
    let theme: AppTheme
    let alias: String
    let file: ConfigFile
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(alias, systemImage: "cursorarrow.click.2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)

                Text(file.displayName)
                    .font(.caption)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button("Edit Values", action: onOpen)
                    .help("Open this item in the structured editor")

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.muted)
                .help("Deselect the item")
                .accessibilityLabel("Deselect the item")
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)],
                      alignment: .leading,
                      spacing: 8) {
                field("Position", value: value(["position"], leaf: "position")) { value in
                    Picker("Position", selection: binding(for: value)) {
                        ForEach(BarPreviewPosition.allCases) { position in
                            Text(position.rawValue).tag(position.rawValue)
                        }
                        if !BarPreviewPosition.allCases.contains(where: {
                            $0.rawValue == value.draftValue.lowercased()
                        }) {
                            Text(value.draftValue).tag(value.draftValue)
                        }
                    }
                    .labelsHidden()
                }

                field("Label", value: value(["label.string", "label"], leaf: "label")) { value in
                    TextField("Label", text: binding(for: value))
                        .textFieldStyle(.roundedBorder)
                }

                field("Icon", value: value(["icon.string", "icon"], leaf: "icon.string")) { value in
                    TextField("Icon", text: binding(for: value))
                        .textFieldStyle(.roundedBorder)
                }

                field("Width", value: file.values.last { $0.keyPath.lowercased() == "width" }) { value in
                    TextField("Width", text: binding(for: value))
                        .textFieldStyle(.roundedBorder)
                }

                field("Background", value: value(["background.color", "background_color"], leaf: "background.color")) { value in
                    colorField(value)
                }

                field("Label color", value: value(["label.color", "color"], leaf: "label.color")) { value in
                    colorField(value)
                }

                field("Icon color", value: value(["icon.color", "icon_color"], leaf: "icon.color")) { value in
                    colorField(value)
                }
            }
        }
        .padding(12)
        .background(theme.surface.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(theme.accent.opacity(0.35), lineWidth: 1)
        }
    }

    /// One inspector field. The field is only shown when the config sets the
    /// value, because a missing value cannot be written safely from here.
    @ViewBuilder
    private func field<Content: View>(_ title: String,
                                      value: LuaEditableValue?,
                                      @ViewBuilder content: @escaping (LuaEditableValue) -> Content) -> some View {
        InspectorField(title: title, value: value, theme: theme, content: content)
    }

    /// The value of the item for one of the names the config uses.
    ///
    /// The exact key paths win, so `label.color` is never read as the color
    /// of the item, and the leaf is only a fallback for a value that the
    /// scanner writes without its domain.
    private func value(_ keyPaths: [String], leaf: String) -> LuaEditableValue? {
        let wanted = keyPaths.map { $0.lowercased() }
        if let exact = file.values.last(where: { wanted.contains($0.keyPath.lowercased()) }) {
            return exact
        }
        let loweredLeaf = leaf.lowercased()
        return file.values.last {
            let path = $0.keyPath.lowercased()
            return path == loweredLeaf || path.hasSuffix("." + loweredLeaf)
        }
    }
}

/// The inspector of the bar itself, shown when no item is selected.
struct SimulationBarInspector: View, StoreBindingProvider {
    @ObservedObject var store: SketchyBarStore
    let theme: AppTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Bar", systemImage: "rectangle.topthird.inset.filled")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)

                Text("Click an item of the rendered bar to edit it.")
                    .font(.caption)
                    .foregroundStyle(theme.muted)

                Spacer()
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)],
                      alignment: .leading,
                      spacing: 8) {
                field("Position", key: "position") { value in
                    Picker("Position", selection: binding(for: value)) {
                        Text("top").tag("top")
                        Text("bottom").tag("bottom")
                        if !["top", "bottom"].contains(value.draftValue.lowercased()) {
                            Text(value.draftValue).tag(value.draftValue)
                        }
                    }
                    .labelsHidden()
                }

                field("Height", key: "height") { value in
                    TextField("Height", text: binding(for: value))
                        .textFieldStyle(.roundedBorder)
                }

                field("Margin", key: "margin") { value in
                    TextField("Margin", text: binding(for: value))
                        .textFieldStyle(.roundedBorder)
                }

                field("Left padding", key: "padding_left") { value in
                    TextField("Left padding", text: binding(for: value))
                        .textFieldStyle(.roundedBorder)
                }

                field("Right padding", key: "padding_right") { value in
                    TextField("Right padding", text: binding(for: value))
                        .textFieldStyle(.roundedBorder)
                }

                field("Color", key: "color") { value in
                    colorField(value)
                }
            }
        }
        .padding(12)
        .background(theme.surface.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(theme.accent.opacity(0.18), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func field<Content: View>(_ title: String,
                                      key: String,
                                      @ViewBuilder content: @escaping (LuaEditableValue) -> Content) -> some View {
        InspectorField(title: title, value: store.barValue(key), theme: theme, content: content)
    }
}
