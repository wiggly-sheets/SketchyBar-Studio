import CoreGraphics
import SwiftUI

/// The state of the rendered bar.
///
/// The render runs off the main actor and the image comes back to the main
/// actor. Every render gets a number, and the result of an older render is
/// dropped, so a slow render cannot overwrite a newer one.
@MainActor
final class BarRenderState: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var pixelSize: CGSize = .zero
    @Published private(set) var warnings: [String] = []
    @Published private(set) var isRendering = false
    @Published private(set) var failure: String?
    /// The rectangles of the items, relative to the bar, in the points of
    /// the bar. The simulation uses them as its hit targets.
    @Published private(set) var barRelativeRects: [String: CGRect] = [:]
    /// The frame of the bar, in the points of the display.
    @Published private(set) var barFrame: CGRect?
    /// The file that declared each item of the bar.
    @Published private(set) var itemOrigins: [String: BarRenderOrigin] = [:]
    /// True when at least one item of the bar has a script.
    @Published private(set) var hasScripts = false
    /// Bumped after every successful render, so the simulation can follow
    /// the selection of the store again.
    @Published private(set) var renderRevision = 0
    /// The revision of the values of the scripts that the shown image has.
    private(set) var liveValuesRevision = 0

    /// The number of the newest render. A result of an older render is
    /// dropped.
    private var generation = 0

    func render(_ request: BarRenderRequest) async {
        generation &+= 1
        let token = generation
        isRendering = true
        failure = nil

        do {
            let result = try await BarRendererService.shared.render(request)
            guard !Task.isCancelled, token == generation else {
                if token == generation { isRendering = false }
                return
            }
            image = result.image
            pixelSize = result.pixelSize
            warnings = result.warnings
            barRelativeRects = result.barRelativeRects
            barFrame = result.barFrame
            itemOrigins = result.itemOrigins
            hasScripts = result.hasScripts
            liveValuesRevision = result.liveValuesRevision
            renderRevision &+= 1
            isRendering = false
        } catch {
            guard !Task.isCancelled, token == generation else {
                if token == generation { isRendering = false }
                return
            }
            // The last good image stays on screen: a transient failure of
            // the preview core must not blank the bar the user is editing.
            // The banner says that the shown bar is not the newest one.
            failure = error.localizedDescription
            isRendering = false
        }
    }
}
