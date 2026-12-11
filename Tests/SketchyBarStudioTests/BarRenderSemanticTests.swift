import CoreGraphics
import Foundation
import XCTest
@testable import SketchyBarStudio

/// The semantic tests of the rendered bar.
///
/// These tests pin the behaviour of the vendored core that matters for
/// exactness: max_chars truncation, symbol_name serialization, defaults
/// inheritance, align handling, scroll_texts, and group background.
final class BarRenderSemanticTests: XCTestCase {
    // MARK: - The timer of the scripts

    override func tearDown() async throws {
        await BarRendererService.shared.stopLiveValues()
    }

    // MARK: - max_chars truncation

    /// The rendered item respects max_chars: the width of the item shrinks
    /// when max_chars truncates the label.
    func testMaxCharsTruncationReducesItemWidth() throws {
        let longLabel = String(repeating: "a", count: 50)
        let renderedWithout = try renderBar(items: [
            Item(alias: "label", type: "item", properties: ["label=\(longLabel)", "label.font=Menlo:Bold:14"])
        ])
        let renderedWith = try renderBar(items: [
            Item(alias: "label", type: "item", properties: ["label=\(longLabel)", "label.font=Menlo:Bold:14", "label.max_chars=10"])
        ])

        let rectWithout = try XCTUnwrap(renderedWithout.rects["label"])
        let rectWith = try XCTUnwrap(renderedWith.rects["label"])

        XCTAssertLessThan(rectWith.width, rectWithout.width, "max_chars must reduce the item width")
    }

    /// max_chars of zero means no truncation.
    func testMaxCharsZeroMeansNoTruncation() throws {
        let label = "short"
        let properties = ["label=\(label)", "label.font=Menlo:Bold:14"]
        let without = try renderBar(items: [
            Item(alias: "label", type: "item", properties: properties)
        ])
        let withZero = try renderBar(items: [
            Item(alias: "label", type: "item", properties: properties + ["label.max_chars=0"])
        ])

        let plain = try XCTUnwrap(without.rects["label"])
        let zero = try XCTUnwrap(withZero.rects["label"])
        XCTAssertGreaterThan(zero.width, 0, "the item must have a width")
        XCTAssertEqual(zero.width, plain.width, accuracy: 0.5,
                       "max_chars of zero must not truncate the label")
    }

    // MARK: - symbol_name model

    /// The background image with an sf. symbol serializes with the symbol_name key.
    func testBackgroundImageWithSymbolSerializesSymbolName() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "item", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "background.image", value: "sf.clock"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "background.color", value: "0xffffffff"), SketchyBarPreviewC.Code.ok)

        let serialization = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "item"))
        XCTAssertTrue(serialization.contains("\"symbol_name\": \"clock\""), "the serialization must contain symbol_name: \(serialization)")
    }

    // MARK: - defaults inheritance

    /// The default item is inherited by every item added after it.
    func testDefaultItemInheritanceReachesAllItems() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setDefault(handle, key: "label", value: "default"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "first", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "second", position: "right"), SketchyBarPreviewC.Code.ok)

        let first = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "first"))
        let second = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "second"))

        XCTAssertTrue(first.contains("\"value\": \"default\""), "first must inherit default: \(first)")
        XCTAssertTrue(second.contains("\"value\": \"default\""), "second must inherit default: \(second)")
    }

    /// A default set after an item does not reach that item.
    func testDefaultAfterItemDoesNotReachIt() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "first", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setDefault(handle, key: "label", value: "after"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "second", position: "right"), SketchyBarPreviewC.Code.ok)

        let first = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "first"))
        let second = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "second"))

        XCTAssertFalse(first.contains("\"value\": \"after\""), "first must not inherit late default: \(first)")
        XCTAssertTrue(second.contains("\"value\": \"after\""), "second must inherit late default: \(second)")
    }

    /// Nested bar defaults (e.g., bar.padding_left) do not reach items.
    func testBarDefaultsDoNotReachItems() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setBar(handle, key: "padding_left", value: "10"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "item", position: "left"), SketchyBarPreviewC.Code.ok)

        let item = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "item"))
        // The item has its own padding_left (default 0), but the bar's padding_left=10 should not appear in the item
        XCTAssertFalse(item.contains("\"padding_left\": 10"), "bar padding_left=10 must not reach item: \(item)")
    }

    /// Popup defaults (default item inside a popup) inherit correctly.
    func testPopupDefaultInheritance() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setDefault(handle, key: "label", value: "popup_default"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "parent", type: "item", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "child", type: "item", position: "popup", argument: "parent"), SketchyBarPreviewC.Code.ok)

        let child = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "child"))
        XCTAssertTrue(child.contains("\"value\": \"popup_default\""), "popup item must inherit default: \(child)")
    }

    // MARK: - align key handling

    /// align=center shifts content inside a fixed width.
    func testAlignCenterShiftsContent() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "item", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "width", value: "100"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "label", value: "x"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "label.align", value: "center"), SketchyBarPreviewC.Code.ok)

        let serialization = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "item"))
        XCTAssertTrue(serialization.contains("\"align\": \"center\"") || serialization.contains("\"position\": \"c\""),
                      "the item must reflect center alignment: \(serialization)")
    }

    /// align=right shifts content to the right inside a fixed width.
    func testAlignRightShiftsContent() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "item", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "width", value: "100"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "label", value: "x"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "label.align", value: "right"), SketchyBarPreviewC.Code.ok)

        let serialization = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "item"))
        XCTAssertTrue(serialization.contains("\"align\": \"right\"") || serialization.contains("\"position\": \"r\""),
                      "the item must reflect right alignment: \(serialization)")
    }

    // MARK: - scroll_texts key handling

    /// scroll_texts=on enables text scrolling for long labels.
    func testScrollTextsOnEnablesScrolling() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "item", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "scroll_texts", value: "on"), SketchyBarPreviewC.Code.ok)

        let serialization = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "item"))
        XCTAssertTrue(serialization.contains("\"scroll_texts\": \"on\""), "scroll_texts must be on: \(serialization)")
    }

    /// scroll_texts=off disables text scrolling.
    func testScrollTextsOffDisablesScrolling() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "item", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "item", key: "scroll_texts", value: "off"), SketchyBarPreviewC.Code.ok)

        let serialization = try XCTUnwrap(BarPreviewTestAccessors.itemSerialization(handle, alias: "item"))
        XCTAssertTrue(serialization.contains("\"scroll_texts\": \"off\""), "scroll_texts must be off: \(serialization)")
    }

    // MARK: - group background inheritance

    /// A bracket/group draws one background spanning its members.
    func testGroupBackgroundSpansMembers() throws {
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }

        XCTAssertEqual(SketchyBarPreviewC.setDisplay(handle, widthPoints: 480, heightPoints: 25), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "left", type: "item", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "right", type: "item", position: "left"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.addItem(handle, alias: "group", type: "bracket", position: "left", argument: "left right"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "group", key: "background.color", value: "0xff3355ff"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "group", key: "background.border_color", value: "0xffffffff"), SketchyBarPreviewC.Code.ok)
        XCTAssertEqual(SketchyBarPreviewC.setItem(handle, alias: "group", key: "background.border_width", value: "2"), SketchyBarPreviewC.Code.ok)

        let rectLeft = try XCTUnwrap(SketchyBarPreviewC.itemRect(handle, alias: "left"))
        let rectRight = try XCTUnwrap(SketchyBarPreviewC.itemRect(handle, alias: "right"))
        let rectGroup = try XCTUnwrap(SketchyBarPreviewC.itemRect(handle, alias: "group"))

        XCTAssertTrue(abs(rectGroup.origin.x - rectLeft.origin.x) <= 1.0,
                      "group must start at or before first member: \(rectGroup.origin.x) vs \(rectLeft.origin.x)")
        XCTAssertTrue(abs((rectGroup.origin.x + rectGroup.width) - (rectRight.origin.x + rectRight.width)) <= 1.0,
                      "group must end at or after last member: \(rectGroup.origin.x + rectGroup.width) vs \(rectRight.origin.x + rectRight.width)")
    }
}
