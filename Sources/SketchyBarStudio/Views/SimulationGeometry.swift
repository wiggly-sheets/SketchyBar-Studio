import CoreGraphics

/// The geometry of the interactive layer of the simulation.
enum SimulationGeometry {
    /// The point of the bar under a point of the drawn image.
    ///
    /// The image is the bar at the fixed backing scale of 2.0, and the view
    /// draws it at one uniform factor, so the number of drawn points per
    /// point of the bar is the factor of the layout times the scale.
    static func barPoints(forDrawn point: CGPoint, layout: BarRenderLayout) -> CGPoint {
        let pointsPerBarPoint = pointsPerBarPoint(layout: layout)
        guard pointsPerBarPoint > 0 else { return .zero }
        return CGPoint(x: point.x / pointsPerBarPoint, y: point.y / pointsPerBarPoint)
    }

    /// The rectangle of an item of the bar in the drawn image.
    static func drawnRect(forBarRect rect: CGRect, layout: BarRenderLayout) -> CGRect {
        let factor = pointsPerBarPoint(layout: layout)
        return CGRect(x: rect.origin.x * factor,
                      y: rect.origin.y * factor,
                      width: rect.width * factor,
                      height: rect.height * factor)
    }

    /// The number of drawn points per point of the bar.
    static func pointsPerBarPoint(layout: BarRenderLayout) -> CGFloat {
        let barWidthPoints = layout.imageSize.width / BarRenderLayout.bitmapScale
        guard barWidthPoints > 0 else { return 0 }
        return layout.drawnSize.width / barWidthPoints
    }
}
