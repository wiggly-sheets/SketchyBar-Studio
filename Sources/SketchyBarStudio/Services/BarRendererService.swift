import AppKit
import CoreGraphics
import CSketchyBar
import Foundation

/// What the preview pane renders.
///
/// A source is a config of the library or a saved profile of a config. The
/// config the app has open is one of the choices, not the only one.
enum BarRenderSource: Hashable, Identifiable {
    /// A config of the library, by its id.
    case config(ConfigWorkspace.ID)
    /// A saved profile of a config, by the path of the profile.
    case profile(profilePath: String)

    var id: String {
        switch self {
        case .config(let id):
            return "config:\(id)"
        case .profile(let profilePath):
            return "profile:\(profilePath)"
        }
    }
}

/// A saved profile of a config, with the config it belongs to.
///
/// The profiles of a config live in the archive of that config
/// (`ProfileArchiveService.profilesRoot(for:)`), so the profile of
/// another config is a choice of the preview pane too.
struct BarRenderProfile: Identifiable, Hashable {
    /// The config the profile belongs to.
    let config: ConfigWorkspace
    /// The saved profile.
    let profile: ConfigProfile

    var id: String { profile.id }
}

/// One file of a config, as the render reads it.
struct BarRenderFile: Sendable {
    let url: URL
    let kind: ConfigFileKind
    /// The text of the file, or nil to read the file from disk.
    ///
    /// The text of a file of the config the app has open is the text with
    /// the pending drafts of the app, so the preview shows the unsaved
    /// edits.
    let contents: String?
}

/// The request of one render.
struct BarRenderRequest: Sendable {
    /// The files of the config, in the order of the bar.
    let files: [BarRenderFile]
    /// The folder of the config, when the source has one.
    ///
    /// The Lua resolver needs the whole tree on disk to resolve the
    /// requires of the config, so it reads the config from the disk and
    /// the draft of the app is applied on top of the resolved tree.
    let root: URL?
    /// The files of the config in the order of the loader, when the source
    /// has a loader order.
    ///
    /// The resolved Lua tree keeps the order of the files on disk. A staged
    /// reorder of the app is not on disk yet, so the render puts the items
    /// in the staged order here. The value is a path relative to the root.
    let fileOrder: [String]?
    /// True when the files of the request come in the order of their
    /// names.
    ///
    /// The files of the config the app has open come in the order of the
    /// loader, and the files of a config that is not open come in the
    /// order of their names. The render needs to know, because the items
    /// of the bar follow the order of the files when the config is not
    /// resolved with Lua.
    let filesAreInFileOrder: Bool
    /// The width of the virtual display, in points.
    let displayWidthPoints: Double
    /// The height of the virtual display, in points.
    let displayHeightPoints: Double
    /// The warnings about the source, found before the render.
    ///
    /// The render knows the files it reads, but not whether the app has
    /// the config open, so the pane hands the warnings it knows over.
    let warnings: [String]

    init(files: [BarRenderFile],
         root: URL? = nil,
         fileOrder: [String]? = nil,
         filesAreInFileOrder: Bool = true,
         displayWidthPoints: Double,
         displayHeightPoints: Double,
         warnings: [String] = []) {
        self.files = files
        self.root = root
        self.fileOrder = fileOrder
        self.filesAreInFileOrder = filesAreInFileOrder
        self.displayWidthPoints = displayWidthPoints
        self.displayHeightPoints = displayHeightPoints
        self.warnings = warnings
    }
}

/// One bar of a rendered config.
struct RenderedBar: @unchecked Sendable {
    let image: CGImage
    let pixelSize: CGSize
    let frame: CGRect?
    /// The rects of the items of this bar, relative to it. Items of the
    /// other bars are absent.
    let relativeRects: [String: CGRect]
}

/// The result of one render.
///
/// The image of the result is immutable, so the result can cross the
/// boundary of the actor safely.
struct BarRenderResult: @unchecked Sendable {
    /// The image of the bar, at the fixed backing scale of 2.0.
    let image: CGImage
    /// The size of the image, in pixels.
    let pixelSize: CGSize
    /// The rectangle of every item, in absolute display points, with the y
    /// growing downwards from the top of the display.
    ///
    /// This is the value the C API answers
    /// (`include/sketchybar_preview.h`), and the value the pane and
    /// golden-image tests pin.
    let itemRects: [String: CGRect]
    /// The rectangle of every item, relative to the bar, with the y
    /// growing downwards from the top of the bar.
    ///
    /// The value is already in the top-left coordinate space of the drawn
    /// image: the y of a rectangle is the distance from the top of the bar,
    /// so the interactive layer maps it directly.
    let barRelativeRects: [String: CGRect]
    /// The frame of the bar, in the points of the display.
    let barFrame: CGRect?
    /// The file that declared each item, when the render knows it.
    ///
    /// The interactive simulation maps an item of the rendered bar back to
    /// the file of the config, so a click, a drag and a resize edit the
    /// right file.
    let itemOrigins: [String: BarRenderOrigin]
    /// True when at least one item of the plan has a script, so the values
    /// of the bar can change while it is shown.
    let hasScripts: Bool
    /// The revision of the values of the scripts when the render ran.
    ///
    /// The simulation compares it with the revision of the service on a
    /// timer, so a new value of a script repaints the bar.
    let liveValuesRevision: Int
    /// The problems of the config and of the vendored code.
    let warnings: [String]
    /// Every bar of the config, in creation order. A config with a top
    /// bar and a bottom bar renders both, stacked in the pane. The first
    /// entry is the bar `image` and `barFrame` describe.
    let bars: [RenderedBar]
}

/// Why a render did not produce an image.
enum BarRenderError: LocalizedError {
    /// The core could not start, so another preview is probably still alive.
    case previewUnavailable
    /// The core could not paint the bar. The reason says why.
    case renderFailed(String)

    var errorDescription: String? {
        switch self {
        case .previewUnavailable:
            return "The preview core could not start. Another preview is probably still running."
        case .renderFailed(let reason):
            return reason
        }
    }
}

/// Renders a bar of a config with the vendored SketchyBar code.
///
/// The vendored core keeps its model in one global bar manager, so only one
/// preview exists at a time (`include/sketchybar_preview.h`). The service is
/// an actor, so the renders run one after the other and never overlap, and
/// the render runs off the main actor, because the layout and the drawing
/// take real time.
actor BarRendererService {
    static let shared = BarRendererService()

    /// The resolved plans of the roots the pane rendered, so a draft of the
    /// app does not run the Lua of the config again.
    static let resolvedPlans = ResolvedPlanCache()

    /// The biggest width of the virtual display the render accepts, in
    /// points.
    ///
    /// The bitmap of the bar is the width of the display times the backing
    /// scale of 2.0, so 20,000 points is a bitmap of 40,000 pixels. A
    /// bigger width is refused: the bitmap would be too big to allocate,
    /// the vendored code would draw into a context that is not there
    /// (`src/context.c:6-20`, `src/bar.c:152`), and the app would die with
    /// the drafts of the user in it.
    static let maximumDisplayWidthPoints: Double = 20_000

    /// How often the scripts of the items run while the preview is in use.
    static let liveValuesInterval: TimeInterval = 1

    /// The runner of the scripts of the items.
    ///
    /// The scripts run in the preview, so the bar shows the values they
    /// produce. The runner keeps the values of the last run, so a render
    /// that follows a run of the timer does not run the scripts again.
    let runner = PreviewScriptRunner()

    /// The timer that runs the scripts of the items again and again.
    ///
    /// The timer lives while the renders are requested and stops when the
    /// requests stop: the pane of the preview cannot tell the service that
    /// it is hidden without a change in the views.
    var liveValuesTimer: DispatchSourceTimer?

    /// The tree of the last render: the plan of the items.
    ///
    /// The timer runs the scripts of these items, so it needs the plan.
    var livePlan: BarRenderPlan?

    /// The display of the last render: the tree of the timer is built for
    /// it, so the items have the same place on the bar.
    var liveDisplay: (width: Double, height: Double)?

    /// Bumped when the scripts of the items produced new values.
    ///
    /// The simulation polls the number and renders again when it changed,
    /// so a bar with scripts really shows the values the scripts produce.
    /// A tick that produced nothing does not bump it, so the bar is not
    /// painted again for nothing.
    var liveValuesRevision = 0

    /// The core has one preview at a time, so there is one service.
    private init() {}

    /// Renders the bar of a config.
    ///
    /// The files of the request are read, parsed and sent to the vendored
    /// core, which lays the bar out and paints it into a bitmap. The
    /// warnings of the config and of the vendored code come back with the
    /// image.
    ///
    /// The body runs inside an autorelease pool: the render allocates the
    /// objects of Foundation and of the vendored code, and a preview that
    /// stays open would grow without bound without the pool.
    func render(_ request: BarRenderRequest) throws -> BarRenderResult {
        // The size of the display is checked before the core is touched.
        // A width that is not a number, or a width that is too big, would
        // make the vendored code draw into a bitmap that could not be
        // allocated.
        try Self.checkDisplay(request)

        return try autoreleasepool {
            let plan = Self.plan(for: request)

            var origins: [String: BarRenderOrigin] = [:]
            for item in plan.items {
                if let origin = item.origin {
                    origins[item.alias] = origin
                }
            }

            // Every bar declaration of the config renders on a fresh
            // preview, so a declaration that omits a key falls back to
            // the core defaults instead of inheriting the previous
            // declaration's value. The single-bar result fields keep the
            // last rendered declaration's state, as they did when the
            // merged properties were applied in one pass.
            let declarations = plan.bars.isEmpty ? [plan.bar] : plan.bars
            var warnings = request.warnings
            var bars: [RenderedBar] = []
            var image: CGImage?
            var frame: CGRect?
            var rects: [String: CGRect] = [:]
            var barRects: [String: CGRect] = [:]
            var hasScripts = false
            for (index, declaration) in declarations.enumerated() {
                let rendered = try autoreleasepool { () throws -> (bars: [RenderedBar], displayRects: [String: CGRect], warnings: [String], hasScripts: Bool)? in
                    guard let handle = SketchyBarPreviewC.create() else { return nil }
                    defer { SketchyBarPreviewC.destroy(handle) }

                    // The virtual display comes first: the call rebuilds
                    // the bar, so its frame follows the new display
                    // (`src/bar.c:516-522`).
                    try setDisplay(handle, request: request)

                    // The defaults of the plan come before its items, so
                    // every item inherits them the way it does in
                    // SketchyBar. Only the first declaration carries the
                    // plan's own warnings; later ones would repeat them.
                    let iterationPlan = index == 0 ? plan : plan.withWarnings([])
                    var iterationWarnings = PreviewConfigBridge.apply(iterationPlan, to: handle, excludingBar: true)

                    // The scripts of the items run inside the preview, so
                    // the bar shows the values they produce. The scripts
                    // reach the shim and not the live bar of the user.
                    //
                    // The scripts are the ones the vendored core knows: a
                    // space item gets the script of the daemon
                    // (`src/bar_item.c:428-431`), and the key of the
                    // values holds it.
                    let scripts = PreviewScriptRunner.scripts(of: plan, in: handle)
                    runner.touch()
                    let outcome = runner.values(for: scripts, in: handle)
                    if index == 0 {
                        iterationWarnings += outcome.warnings
                    }
                    for assignment in outcome.assignments {
                        iterationWarnings += Self.apply(assignment, to: handle)
                    }

                    iterationWarnings += PreviewConfigBridge.applyBarProperties(declaration, to: handle)
                    guard let declarationImage = SketchyBarPreviewC.render(handle) else { return nil }
                    let declarationFrame = SketchyBarPreviewC.barFrame(handle)
                    var declarationRects: [String: CGRect] = [:]
                    var declarationBarRects: [String: CGRect] = [:]
                    for item in plan.items {
                        guard let rect = SketchyBarPreviewC.itemRect(handle, alias: item.alias) else { continue }
                        declarationRects[item.alias] = rect
                        declarationBarRects[item.alias] = Self.barRelative(rect, in: declarationFrame)
                    }
                    var declarationBars = [RenderedBar(
                        image: declarationImage,
                        pixelSize: CGSize(width: declarationImage.width, height: declarationImage.height),
                        frame: declarationFrame,
                        relativeRects: declarationBarRects
                    )]
                    if declarations.count == 1 {
                        for barIndex in 1..<SketchyBarPreviewC.barCount(handle) {
                            guard let barImage = SketchyBarPreviewC.renderBar(handle, at: barIndex) else { continue }
                            let barFrame = SketchyBarPreviewC.barFrame(handle, at: barIndex)
                            var own: [String: CGRect] = [:]
                            if let barFrame {
                                for (alias, rect) in declarationRects where rect.intersects(barFrame) {
                                    own[alias] = Self.barRelative(rect, in: barFrame)
                                }
                            }
                            declarationBars.append(RenderedBar(
                                image: barImage,
                                pixelSize: CGSize(width: barImage.width, height: barImage.height),
                                frame: barFrame,
                                relativeRects: own
                            ))
                        }
                    }
                    return (declarationBars, declarationRects, iterationWarnings, !scripts.isEmpty)
                }
                guard let rendered else {
                    warnings.append("The bar declaration \(index + 1) could not be rendered.")
                    continue
                }
                warnings += rendered.warnings
                bars.append(contentsOf: rendered.bars)
                if let first = rendered.bars.first {
                    image = first.image
                    frame = first.frame
                }
                rects = rendered.displayRects
                barRects = rendered.bars.first?.relativeRects ?? [:]
                hasScripts = rendered.hasScripts
            }

            guard let image else {
                throw BarRenderError.renderFailed("The bar could not be rendered.")
            }

            livePlan = plan
            liveDisplay = (request.displayWidthPoints, request.displayHeightPoints)
            startLiveValuesTimer()

            return BarRenderResult(
                image: image,
                pixelSize: CGSize(width: image.width, height: image.height),
                itemRects: rects,
                barRelativeRects: barRects,
                barFrame: frame,
                itemOrigins: origins,
                hasScripts: hasScripts,
                liveValuesRevision: liveValuesRevision,
                warnings: warnings,
                bars: bars
            )
        }
    }

    /// Puts one assignment of a script into the preview.
    ///
    /// The answer of the vendored code is not swallowed: a property that
    /// the vendored parser refuses answers with a message, and the app has
    /// to show the user why the property was refused.
    private static func apply(_ assignment: PreviewScriptShim.Assignment, to handle: OpaquePointer?) -> [String] {
        let code = SketchyBarPreviewC.setItem(handle,
                                               alias: assignment.alias,
                                               key: assignment.key,
                                               value: assignment.value)
        guard code != SketchyBarPreviewC.Code.ok else { return [] }

        let message = SketchyBarPreviewC.messages(handle).trimmingCharacters(in: .whitespacesAndNewlines)
        let reason = message.isEmpty ? "the property was refused" : message
        return ["The property '\(assignment.key)' of the item '\(assignment.alias)' was refused: \(reason)"]
    }

    /// Refuses a display the render cannot draw.
    ///
    /// The width and the height of the display are the size of the bitmap
    /// of the bar, so a size that is not a number, or a size that is too
    /// big, is refused before the core is called.
    private static func checkDisplay(_ request: BarRenderRequest) throws {
        guard request.displayWidthPoints.isFinite,
              request.displayWidthPoints > 0,
              request.displayWidthPoints <= maximumDisplayWidthPoints else {
            throw BarRenderError.renderFailed(
                "The bar cannot be rendered for a display of \(sizeName(of: request.displayWidthPoints)) points wide. "
                + "The width must be a number between 1 and \(Int(maximumDisplayWidthPoints)) points."
            )
        }
        guard request.displayHeightPoints.isFinite,
              request.displayHeightPoints > 0,
              request.displayHeightPoints <= maximumDisplayWidthPoints else {
            throw BarRenderError.renderFailed(
                "The bar cannot be rendered for a display of \(sizeName(of: request.displayHeightPoints)) points high. "
                + "The height must be a number between 1 and \(Int(maximumDisplayWidthPoints)) points."
            )
        }
    }

    /// The name of a size that is not a number, for the user.
    private static func sizeName(of size: Double) -> String {
        if size.isNaN { return "an unknown" }
        if size.isInfinite { return size > 0 ? "an infinite" : "a negative infinite" }
        return String(format: "%.0f", size)
    }

    /// Sets the virtual display the bar is laid out for.
    ///
    /// The width and the height are the ones the caller measured on the
    /// main actor, so the render never asks the window server for a
    /// display: `NSScreen` belongs to the main thread. The scale is the
    /// fixed scale of 2.0 of SketchyBar, and the core ignores it anyway
    /// (`include/sketchybar_preview.h`).
    private func setDisplay(_ handle: OpaquePointer?, request: BarRenderRequest) throws {
        let code = sb_preview_set_display(handle,
                                          request.displayWidthPoints,
                                          request.displayHeightPoints,
                                          2.0)
        guard code == SketchyBarPreviewC.Code.ok else {
            throw BarRenderError.renderFailed("The virtual display of the render was refused.")
        }
    }

    /// The rectangle of an item, relative to the bar.
    ///
    /// The rectangle of the C API is in the points of the display, with
    /// the y growing downwards from the top of the display
    /// (`include/sketchybar_preview.h`). The bar sits at the frame of the
    /// bar, so the rectangle of the item inside the bar starts at the top
    /// of the bar.
    private static func barRelative(_ rect: CGRect, in frame: CGRect?) -> CGRect {
        guard let frame else { return rect }
        return CGRect(x: rect.origin.x - frame.origin.x,
                      y: rect.origin.y - frame.origin.y,
                      width: rect.width,
                      height: rect.height)
    }
}

/// The wording of the warnings the render produces itself.
///
/// The wording lives here, so the render and the store say the same thing
/// about the same problem.
enum BarRenderWarning {    /// A source without a readable file.
    ///
    /// A missing folder, an empty config or a deleted profile leaves the
    /// render without a file, and the bar would be an empty strip without
    /// a word about it.
    static func noReadableFile() -> String {
        "No readable config file was found, so the bar is empty."
    }
}

/// The geometry of the rendered bar inside the preview pane.
///
/// The bar is drawn at its true size and the view applies one uniform
/// factor, so the proportions of the real menu bar survive. The bar is
/// never re-laid out to the shape of the pane, and it is never stretched:
/// the same factor goes to both axes.
struct BarRenderLayout {
    /// The scale of the backing bitmap of the render.
    ///
    /// The bitmap of the bar is always at the fixed scale of 2.0 of
    /// SketchyBar, so the points of the bar are the pixels of the image
    /// divided by two.
    static let bitmapScale: CGFloat = 2.0

    /// The size of the rendered image, in pixels.
    let imageSize: CGSize
    /// The size the pane offers, in points.
    let paneSize: CGSize
    /// True when the image is drawn at its true point size, so one image
    /// pixel lands on one device pixel of a display with the scale of 2.0.
    let isOneToOne: Bool

    /// The one factor the view applies to both axes.
    ///
    /// At 1:1 the factor is the one that turns the pixels of the image
    /// into the points of the bar, so the bar is drawn at its true size.
    var scaleFactor: CGFloat {
        guard !isOneToOne else { return 1 / Self.bitmapScale }
        guard imageSize.width > 0, imageSize.height > 0, paneSize.width > 0, paneSize.height > 0 else { return 1 }
        // Fit inside the pane on both axes: a wide bar is bound by the
        // width, a tall vertical bar by the height.
        return min(paneSize.width / imageSize.width, paneSize.height / imageSize.height)
    }

    /// The size the image is drawn at, in points.
    var drawnSize: CGSize {
        CGSize(width: imageSize.width * scaleFactor,
               height: imageSize.height * scaleFactor)
    }
}

