import CoreGraphics
import XCTest
@testable import SketchyBarStudio

/// One item of a rendered bar.
///
/// The alias, the type, the position and the argument are the four
/// arguments of the add command of the daemon
/// (`src/message.c:180-256`).
struct Item {
    let alias: String
    let type: String
    var position: String = "left"
    var argument: String? = nil
    var properties: [String] = []
}

/// The image of a rendered bar, the rectangles of its items and the
/// frame of the bar.
struct RenderedBar {
    let image: CGImage
    let rects: [String: CGRect]
    let frame: CGRect?
}

/// Renders a bar and returns the image with the rectangles of the items
/// and the frame of the bar.
///
/// The menu bar and the notch are parameters of the display, so a test
/// that does not ask for them gets the plain display.
func renderBar(widthPoints: Double = 480,
               heightPoints: Double = 25,
               scale: Double = 2.0,
               menuBarPoints: Double = 0,
               notch: Bool = false,
               bar: [String] = [],
               items: [Item]) throws -> RenderedBar {
    let handle = try XCTUnwrap(SketchyBarPreviewC.create(), "the core must hand out a preview handle")
    defer { SketchyBarPreviewC.destroy(handle) }

    XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle,
                                                  widthPoints: widthPoints,
                                                  heightPoints: heightPoints,
                                                  scale: scale),
                   SketchyBarPreviewC.Code.ok)
    if menuBarPoints > 0 {
        XCTAssertEqual(BarPreviewTestAccessors.setMenuBar(handle, heightPoints: menuBarPoints),
                       SketchyBarPreviewC.Code.ok)
    }
    if notch {
        XCTAssertEqual(BarPreviewTestAccessors.setNotch(handle, hasNotch: true),
                       SketchyBarPreviewC.Code.ok)
    }
    for property in bar {
        let (key, value) = try XCTUnwrap(splitProperty(property))
        XCTAssertEqual(SketchyBarPreviewC.setBar(handle, key: key, value: value),
                       SketchyBarPreviewC.Code.ok, property)
    }
    for item in items {
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle,
                                                   alias: item.alias,
                                                   type: item.type,
                                                   position: item.position,
                                                   argument: item.argument),
                       SketchyBarPreviewC.Code.ok, item.alias)
        for property in item.properties {
            let (key, value) = try XCTUnwrap(splitProperty(property))
            XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: item.alias, key: key, value: value),
                           SketchyBarPreviewC.Code.ok, property)
        }
    }

    let image = try XCTUnwrap(SketchyBarPreviewC.render(handle), "the render must hand back an image")
    var rects: [String: CGRect] = [:]
    for item in items {
        // A missing rectangle stays missing, so a test that expects one fails on the unwrap.
        rects[item.alias] = SketchyBarPreviewC.itemRect(handle, alias: item.alias)
    }
    return RenderedBar(image: image, rects: rects, frame: SketchyBarPreviewC.barFrame(handle))
}
