import AppKit
import CoreGraphics
import SwiftUI

/// The preview pane of the rendered bar.
///
/// The bar is rendered by the vendored SketchyBar code, so the pane shows
/// the bar as SketchyBar would draw it. The image is drawn at the true
/// point size of the bar and the view applies one uniform factor that fits
/// the pane, so the proportions of the real menu bar survive. The 1:1
/// control shows the bar at its true point size, so one image pixel lands
/// on one device pixel of a display with the scale of 2.0, and the pane
/// scrolls sideways.
///
/// The pane is also the editor of the bar: the rendered items are hit
/// targets. Clicking one selects it, double-clicking it opens its file,
/// dragging it moves it along the bar, and dragging the handle of a
/// selected item resizes it. The inspector under the image edits the
/// properties of the selected item, and the values reach the same drafts as
/// the structured editor, so the simulation is live.
struct BarRenderView: View {
    /// The axis the pane scrolls on.
    ///
    /// The pane always scrolls sideways, because the bar of a display is
    /// wider than the pane at its true size.
    static let scrollAxis: Axis.Set = .horizontal

    @ObservedObject var store: SketchyBarStore
    let theme: AppTheme
    @ObservedObject var state: BarRenderState
    /// True size by default: the simulation draws the bar at the exact
    /// point size it has in the real menu bar and scrolls sideways,
    /// instead of shrinking the whole display width into the pane.
    @AppStorage("simulation.oneToOne") private var isOneToOne = true
    /// Whether the preview warnings list is expanded past the cap. The
    /// placeholder notices repeat per item, so the full list floods the
    /// pane; the first few stay visible and the rest hide behind this.
    @State private var showAllWarnings = false
    /// The picked simulation item lives in the store, shared with the
    /// inspector panel on the split view.
    private var selectedAlias: String? {
        get { store.simSelectedAlias }
        nonmutating set { store.simSelectedAlias = newValue }
    }
    @FocusState private var isBarFocused: Bool
    /// True after the first render synced the selection of the store.
    ///
    /// The first render arrives after the pane appears, so the selection of
    /// the store is applied once. Afterwards the selection belongs to the
    /// user: a deselected item stays deselected across renders.
    @State private var hasSyncedInitialSelection = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            liveBarNote
            BarRenderProfilePicker(store: store, theme: theme)
            imagePane
            messages
        }
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .task(id: requestKey) {
            // The render runs the Lua plan and paints the bitmap, and a
            // keystroke changes the drafts. The short wait collapses a run of
            // keystrokes into one render: the task is cancelled when the key
            // changes again, so only the newest text is rendered.
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await renderCurrent()
        }
        .onReceive(Self.liveValuesTimer) { _ in refreshLiveValues() }
        .onDisappear {
            Task { await state.stopLiveValues() }
        }
        .onChange(of: store.selectedFileID) { _, _ in syncSelectionFromStore() }
        .onAppear { syncSelectionFromStore() }
        .onChange(of: state.renderRevision) { _, _ in
            guard !hasSyncedInitialSelection else { return }
            hasSyncedInitialSelection = true
            syncSelectionFromStore()
        }
        .onChange(of: store.effectiveBarRenderSource) { _, _ in
            selectedAlias = nil
            hasSyncedInitialSelection = false
        }
    }

    /// The timer that looks for new values of the scripts of the items.
    ///
    /// The service runs the scripts on its own timer and bumps a revision
    /// when they produced values. The simulation reads the revision and
    /// renders again only when it changed, so the bar really follows its
    /// scripts without repainting the bar for nothing.
    private static let liveValuesTimer = Timer
        .publish(every: 1, on: .main, in: .common)
        .autoconnect()

    private var header: some View {
        HStack {
            Label("Live Simulation", systemImage: "menubar.rectangle")
                .font(.headline)
                .foregroundStyle(theme.accent)

            Spacer()

            if store.liveBarIsWorking {
                ProgressView()
                    .controlSize(.small)
                    .help("Writing the live bar. This can take a moment on a large config.")
            }

            LiveUpdateModePicker(store: store)

            Toggle("1:1", isOn: $isOneToOne)
                .toggleStyle(.checkbox)
                .help("Show the bar at its true point size, so one image pixel lands on one device pixel of a display with the scale of 2.0. The pane scrolls sideways then.")
        }
    }

    /// What the live bar does now, and what the user can do about it.
    private var liveBarNote: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(store.liveUpdateMode.explanation)
                .font(.caption)
                .foregroundStyle(theme.muted)

            if store.liveBarHasSnapshot {
                Label("The live bar was changed by this app. Restore Bar in the Config menu puts it back.",
                      systemImage: "arrow.uturn.backward")
                    .font(.caption)
                    .foregroundStyle(theme.accent)
            }

            if !store.liveBarMessage.isEmpty {
                Text(store.liveBarMessage)
                    .font(.caption)
                    .foregroundStyle(theme.muted)
            }
        }
    }

    /// True when the pane must scroll vertically: several bars stacked,
    /// or one tall vertical bar.
    private var paneNeedsVerticalScroll: Bool {
        state.bars.count > 1 || (state.barFrame.map { $0.height > $0.width } ?? false)
    }

    private var imagePane: some View {
        GeometryReader { proxy in
            ScrollView(paneNeedsVerticalScroll ? Axis.Set([.vertical, .horizontal]) : Self.scrollAxis) {
                imageView(in: proxy.size)
                    .frame(minWidth: proxy.size.width, maxHeight: .infinity, alignment: .center)
            }
        }
        .frame(height: paneNeedsVerticalScroll ? 320 : 120)
        .background(theme.surface.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func imageView(in paneSize: CGSize) -> some View {
        if state.bars.count > 1 {
            // A config with a top bar and a bottom bar renders both, one
            // over the other, each at its true size.
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(state.bars.enumerated()), id: \.offset) { _, bar in
                    barSection(bar, paneSize: paneSize)
                }
            }
        } else if let bar = state.bars.first {
            barSection(bar, paneSize: paneSize)
        } else {
            Text(state.isRendering ? "Rendering the bar..." : "No bar to show yet.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func barSection(_ bar: RenderedBar, paneSize: CGSize) -> some View {
        let layout = BarRenderLayout(imageSize: bar.pixelSize,
                                     paneSize: paneSize,
                                     isOneToOne: isOneToOne)
        ZStack(alignment: .topLeading) {
            Image(decorative: bar.image, scale: 1, orientation: .up)
                .resizable()
                .interpolation(.high)
                .frame(width: layout.drawnSize.width, height: layout.drawnSize.height)

            if store.isBarSourceOpen(store.effectiveBarRenderSource), let frame = bar.frame {
                SimulationOverlay(store: store,
                                  theme: theme,
                                  layout: layout,
                                  barWidth: frame.width,
                                  barRects: bar.relativeRects,
                                  origins: state.itemOrigins,
                                  selectedAlias: $store.simSelectedAlias,
                                  onOpen: openInEditor)
            }
        }
        .frame(width: layout.drawnSize.width, height: layout.drawnSize.height, alignment: .topLeading)
        .coordinateSpace(name: SimulationCoordinateSpace.name)
        .contentShape(Rectangle())
        .focusable()
        .focused($isBarFocused)
        .onMoveCommand(perform: moveSelected)
        .onExitCommand {
            selectedAlias = nil
            isBarFocused = false
        }
        .dropDestination(for: String.self) { droppedAliases, location in
            drop(droppedAliases, at: location, layout: layout, barWidth: bar.frame?.width ?? frameWidth)
        }
        .dropDestination(for: URL.self) { droppedURLs, location in
            drop(droppedURLs.map(\.path), at: location, layout: layout, barWidth: bar.frame?.width ?? frameWidth)
        }
    }

    /// The width of the bar in points, which is the width of the image
    /// divided by the backing scale of 2.0.
    private var frameWidth: CGFloat {
        state.barFrame?.width ?? (state.pixelSize.width / BarRenderLayout.bitmapScale)
    }

    @ViewBuilder
    private var messages: some View {
        if let failure = state.failure {
            Label(failure, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(Color.errorRed)
        } else if !visibleWarnings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(visibleWarnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(Color.warningOrange)
                }

                if dedupedWarnings.count > Self.visibleWarningLimit {
                    Button(showAllWarnings ? "Show fewer warnings" : "Show all \(dedupedWarnings.count) warnings") {
                        showAllWarnings.toggle()
                    }
                    .font(.caption)
                }
            }
            .onChange(of: state.warnings) { _, _ in
                showAllWarnings = false
            }
        }
    }

    /// How many preview warnings stay visible before the rest hide
    /// behind the disclosure.
    private static let visibleWarningLimit = 8

    /// The warnings with exact repeats removed, first occurrence kept.
    private var dedupedWarnings: [String] {
        var seen = Set<String>()
        return state.warnings.filter { seen.insert($0).inserted }
    }

    private var visibleWarnings: [String] {
        showAllWarnings ? dedupedWarnings : Array(dedupedWarnings.prefix(Self.visibleWarningLimit))
    }

    /// What the render depends on: the source, the display and the files
    /// of that source.
    ///
    /// The key changes with every draft of the config the app has open,
    /// and with every change on disk of a config that is not open, so the
    /// bar is rendered again when the rendered source really changed.
    private var requestKey: Int {
        var hasher = Hasher()
        hasher.combine(store.effectiveBarRenderSource)
        hasher.combine(store.barRenderDisplayID)
        hasher.combine(store.barRenderWidthOverride)
        hasher.combine(store.barRenderSignature(for: store.effectiveBarRenderSource))
        // The signature above follows the text of the files. The order and
        // the activation of the items are structure, not text, so a drag or
        // an activation toggle has to be part of the key as well.
        hasher.combine(store.filesInPreviewOrder.map(\.id))
        hasher.combine(store.filesInPreviewOrder.map(\.isActive))
        return hasher.finalize()
    }

    /// The display the bar is rendered for.
    ///
    /// The width of that display is the width of the virtual display, so
    /// the bar has the proportions of the real menu bar of that display: a
    /// SketchyBar bar is the display width minus twice the margin
    /// (`src/bar.c:437-494`).
    private func targetDisplay() -> BarRenderDisplay? {
        let displays = BarRenderDisplays.all()
        if let id = store.barRenderDisplayID,
           let display = displays.first(where: { $0.id == id }) {
            return display
        }
        if let main = BarRenderDisplays.main(),
           let display = displays.first(where: { $0.id == main.id }) {
            return display
        }
        return displays.first
    }

    /// Renders the bar of the current source.
    @MainActor
    private func renderCurrent() async {
        guard let source = store.effectiveBarRenderSource else { return }
        let display = targetDisplay()
        let width = store.barRenderWidthOverride ?? display?.widthPoints ?? 1440
        let request = BarRenderRequest(
            files: store.barRenderFiles(for: source),
            root: store.barRenderRoot(for: source),
            fileOrder: store.barRenderFileOrder(for: source),
            filesAreInFileOrder: store.barRenderFilesAreInFileOrder(for: source),
            displayWidthPoints: width,
            displayHeightPoints: display?.heightPoints ?? 900,
            warnings: store.barRenderWarnings(for: source)
        )
        await state.render(request)
    }

    /// Renders again when the scripts of the items produced new values.
    private func refreshLiveValues() {
        guard state.hasScripts, !state.isRendering else { return }
        Task {
            guard await state.hasNewLiveValues() else { return }
            await renderCurrent()
        }
    }

    /// Selects the item of the bar that belongs to the file of the store.
    ///
    /// A file can declare more than one item. The item of the first
    /// declaration wins, so the selection does not jump between items after
    /// a render.
    private func syncSelectionFromStore() {
        guard let fileID = store.selectedFileID else {
            selectedAlias = nil
            return
        }
        // A file can declare more than one item. When the user picked the
        // second item, the store points at the same file, and the pick must
        // survive the change of the store selection.
        if let selectedAlias,
           store.configFile(for: state.itemOrigins[selectedAlias])?.id == fileID {
            return
        }
        selectedAlias = alias(for: fileID)
    }

    /// The item of the simulation that belongs to a file.
    ///
    /// Only an item the bar really draws is picked: a popup item or an item
    /// of another display keeps the nirvana rectangle.
    private func alias(for fileID: ConfigFile.ID) -> String? {
        state.itemOrigins
            .filter { alias, origin in
                guard store.configFile(for: origin)?.id == fileID else { return false }
                return isDrawable(state.barRelativeRects[alias])
            }
            .min { $0.value.index < $1.value.index }?
            .key
    }

    /// True when the rectangle is inside the bar the simulation draws.
    ///
    /// The x axis is enough: an item the bar does not draw keeps the
    /// nirvana rectangle far to the left of the bar.
    private func isDrawable(_ rect: CGRect?) -> Bool {
        guard let rect, rect.width > 0 else { return false }
        return rect.midX >= 0 && rect.midX <= frameWidth
    }

    /// Opens the file of an item in the structured editor.
    private func openInEditor(_ alias: String) {
        guard let file = store.configFile(for: state.itemOrigins[alias]) else { return }
        selectedAlias = alias
        store.selectedFileID = file.id
        store.detailPaneMode = .edit
    }

    /// Moves or resizes the selected item with the arrow keys.
    ///
    /// The left and right arrows move the item in its loader, and the up and
    /// down arrows change a numeric width. The keys only act on a selected
    /// item that really has a file.
    private func moveSelected(_ direction: MoveCommandDirection) {
        guard let alias = selectedAlias,
              let file = store.configFile(for: state.itemOrigins[alias]) else { return }
        switch direction {
        case .left:
            store.moveItem(fileID: file.id, direction: .up)
        case .right:
            store.moveItem(fileID: file.id, direction: .down)
        case .up, .down:
            guard let width = file.values.last(where: {
                $0.keyPath.lowercased() == "width" && Double($0.draftValue) != nil
            }) else { return }
            let current = Double(width.draftValue) ?? 1
            let next = direction == .up ? current + 1 : current - 1
            store.update(valueID: width.id, draftValue: String(max(1, Int(next.rounded()))))
        @unknown default:
            break
        }
    }

    /// Moves the dropped item to the position and the place of the drop.
    ///
    /// The drop lands on the rendered bar, so the third of the bar the
    /// pointer is over is the position, and the nearest item of that third
    /// is the place the item goes before. An empty third only changes the
    /// position.
    private func drop(_ aliases: [String], at location: CGPoint, layout: BarRenderLayout, barWidth: CGFloat) -> Bool {
        guard store.isBarSourceOpen(store.effectiveBarRenderSource), let payload = aliases.first else { return false }
        // A drag can come from the simulation (the alias) or from the
        // sidebar (the path of the file). Both land on the same item.
        let candidate = store.configFile(for: state.itemOrigins[payload])
            ?? store.files.first { $0.url.path == payload }
        guard let file = candidate else { return false }
        let rects = state.barRelativeRects.filter { alias, _ in
            store.configFile(for: state.itemOrigins[alias])?.id != file.id
        }
        let points = SimulationGeometry.barPoints(forDrawn: location, layout: layout)
        let position = SimulationDrop.position(forX: points.x, barWidth: barWidth)
        let target = SimulationDrop.target(forX: points.x,
                                           position: position,
                                           barWidth: barWidth,
                                           rects: rects)
        let targetFileID = target.flatMap { store.configFile(for: state.itemOrigins[$0.alias])?.id }
        if let target, let targetFileID {
            return target.after
                ? store.moveItem(fileID: file.id, after: targetFileID, to: position.rawValue)
                : store.moveItem(fileID: file.id, before: targetFileID, to: position.rawValue)
        }
        return store.moveItem(fileID: file.id, before: nil, to: position.rawValue)
    }
}
