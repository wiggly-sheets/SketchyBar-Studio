import AppKit
import Foundation
import SwiftUI
@testable import SketchyBarStudio
import XCTest

final class ViewLogicTests: XCTestCase {
    // MARK: - Helpers

    private func groupFor(_ matches: (SidebarFileGroup) -> Bool, from files: [ConfigFile]) throws -> SidebarFileGroup {
        try XCTUnwrap(SidebarGrouper.group(files: files).first(where: matches))
    }

    // MARK: - SidebarGrouper

    func testCategoryFromTopLevelFolder() throws {
        let files = [
            file("items/foo.lua", values: []),
            file("themes/dark.lua", values: []),
            file("scripts/helper.sh", values: [], kind: .shell),
            file("bar.lua", values: []),
            file("widgets/clock.lua", values: [])
        ]
        let groups = SidebarGrouper.group(files: files)

        XCTAssertEqual(try XCTUnwrap(groups.first { $0.category == .items }).category, .items)
        XCTAssertEqual(try XCTUnwrap(groups.first { $0.category == .themes }).category, .themes)
        XCTAssertEqual(try XCTUnwrap(groups.first { $0.category == .scripts }).category, .scripts)
        XCTAssertEqual(try XCTUnwrap(groups.first { $0.category == .bar }).category, .bar)
        XCTAssertEqual(try XCTUnwrap(groups.first { $0.category == .widgets }).category, .widgets)
        XCTAssertEqual(groups.count, 5)
    }

    func testThemeCategoryFromColorValues() throws {
        let themed = file("misc/random.lua", values: [
            editableValue("bg", original: "0xff000000", kind: .color),
            editableValue("fg", original: "0xffffffff", kind: .color),
            editableValue("accent", original: "0xff00ff00", kind: .color),
            editableValue("font", original: "SF Pro"),
            editableValue("size", original: "12")
        ])

        let group = try XCTUnwrap(SidebarGrouper.group(files: [themed]).first)
        XCTAssertEqual(group.category, .themes)
    }

    func testScriptCategoryFromKeys() throws {
        let config = file("misc/random.lua", values: [editableValue("script", original: "echo hi")])

        let group = try XCTUnwrap(SidebarGrouper.group(files: [config]).first)
        XCTAssertEqual(group.category, .scripts)
    }

    func testBarCategoryFromKeys() throws {
        let config = file("misc/random.lua", values: [editableValue("height", original: "36")])

        let group = try XCTUnwrap(SidebarGrouper.group(files: [config]).first)
        XCTAssertEqual(group.category, .bar)
    }

    func testItemsCategoryFromKeys() throws {
        let config = file("misc/random.lua", values: [editableValue("position", original: "left")])

        let group = try XCTUnwrap(SidebarGrouper.group(files: [config]).first)
        XCTAssertEqual(group.category, .items)
    }

    func testOtherCategoryFallback() throws {
        let config = file("misc/random.lua", values: [editableValue("foo", original: "bar")])

        let group = try XCTUnwrap(SidebarGrouper.group(files: [config]).first)
        XCTAssertEqual(group.category, .other)
    }

    func testNestedPathFirstGrouping() throws {
        let nested = file("items/widgets/foo.lua", values: [editableValue("position", original: "left")])

        let group = try XCTUnwrap(SidebarGrouper.group(files: [nested]).first)
        XCTAssertEqual(group.category, .items)
        XCTAssertEqual(group.folders.map(\.title), ["widgets"])
        XCTAssertTrue(group.folders.first?.files.contains { $0.displayName == "items/widgets/foo.lua" } == true)

        let positionNames = Set(["Left", "Center", "Right", "Unpositioned"])
        XCTAssertFalse(group.folders.contains { positionNames.contains($0.title) })
    }

    func testItemsPositionFolders() throws {
        let files = [
            file("items/left/a.lua", values: []),
            file("items/b.lua", values: [editableValue("position", original: "left", draft: "right")]),
            file("items/c.lua", values: [])
        ]

        let group = try groupFor({ $0.category == .items }, from: files)
        XCTAssertEqual(group.folders.map(\.title), ["Left", "Right", "Unpositioned"])
    }

    func testFolderSortOrder() throws {
        let files = [
            file("items/w1.lua", values: [editableValue("position", original: "left")]),
            file("items/w2.lua", values: [editableValue("position", original: "center")]),
            file("items/w3.lua", values: [editableValue("position", original: "right")]),
            file("items/w4.lua", values: []),
            file("items/widgets/foo.lua", values: [editableValue("position", original: "left")])
        ]

        let group = try groupFor({ $0.category == .items }, from: files)
        XCTAssertEqual(group.folders.map(\.title), ["widgets", "Left", "Center", "Right", "Unpositioned"])
    }

    // MARK: - BarPreviewItem

    func testPositionFromDraftValue() throws {
        let item = try XCTUnwrap(BarPreviewItem(file: file("items/foo.lua", values: [editableValue("position", original: "left", draft: "right")])))

        XCTAssertEqual(item.position, .right)
        XCTAssertEqual(item.positionValue?.draftValue, "right")
    }

    func testPositionFallbackFromPath() throws {
        let item = try XCTUnwrap(BarPreviewItem(file: file("items/left/foo.lua", values: [])))

        XCTAssertEqual(item.position, .left)
    }

    func testNilWithoutPosition() {
        XCTAssertNil(BarPreviewItem(file: file("items/foo.lua", values: [])))
    }

    func testTitleFromLabel() throws {
        let item = try XCTUnwrap(BarPreviewItem(file: file("items/foo.lua", values: [
            editableValue("position", original: "left"),
            editableValue("label", original: "x", draft: "  My Label  ")
        ])))

        XCTAssertEqual(item.title, "My Label")
    }

    func testTitleFallsBackToFilename() throws {
        let item = try XCTUnwrap(BarPreviewItem(file: file("items/clock.lua", values: [editableValue("position", original: "left")])))

        XCTAssertEqual(item.title, "clock")
    }

    // MARK: - EditableValueGroup

    func testGroupTitles() {
        XCTAssertEqual(EditableValueGroup.title(for: editableValue("icon.string", original: "x")), "Icon")
        XCTAssertEqual(EditableValueGroup.title(for: editableValue("label", original: "x")), "Label")
        XCTAssertEqual(EditableValueGroup.title(for: editableValue("background.color", original: "x")), "Background")
        XCTAssertEqual(EditableValueGroup.title(for: editableValue("popup.align", original: "x")), "Popup")
        XCTAssertEqual(EditableValueGroup.title(for: editableValue("script", original: "x")), "Scripts")
        XCTAssertEqual(EditableValueGroup.title(for: editableValue("width", original: "x")), "Item")
    }

    func testGroupSortRank() {
        XCTAssertLessThan(EditableValueGroup.sortRank("Item"), EditableValueGroup.sortRank("Icon"))
        XCTAssertLessThan(EditableValueGroup.sortRank("Icon"), EditableValueGroup.sortRank("Label"))
        XCTAssertLessThan(EditableValueGroup.sortRank("Label"), EditableValueGroup.sortRank("Background"))
        XCTAssertLessThan(EditableValueGroup.sortRank("Background"), EditableValueGroup.sortRank("Popup"))
        XCTAssertLessThan(EditableValueGroup.sortRank("Popup"), EditableValueGroup.sortRank("Scripts"))
        XCTAssertEqual(EditableValueGroup.sortRank("Mystery"), 99)
        XCTAssertLessThan(EditableValueGroup.sortRank("Scripts"), EditableValueGroup.sortRank("Mystery"))
    }

    // MARK: - Search filter

    func testSearchMatchesKeyPath() {
        let values = [editableValue("position", original: "left"), editableValue("width", original: "10")]
        let result = EditableValueGroup.filtered(values, searchText: "position", showModifiedOnly: false)

        XCTAssertEqual(result.map(\.keyPath), ["position"])
    }

    func testSearchMatchesDraftValue() {
        let values = [editableValue("label", original: "x", draft: "hello world")]
        let result = EditableValueGroup.filtered(values, searchText: "hello", showModifiedOnly: false)

        XCTAssertEqual(result.map(\.keyPath), ["label"])
    }

    func testSearchIsCaseInsensitive() {
        let values = [editableValue("position", original: "left")]
        let result = EditableValueGroup.filtered(values, searchText: "POSITION", showModifiedOnly: false)

        XCTAssertEqual(result.map(\.keyPath), ["position"])
    }

    func testEmptySearchMatchesAll() {
        let values = [editableValue("a", original: "1"), editableValue("b", original: "2")]

        XCTAssertEqual(EditableValueGroup.filtered(values, searchText: "", showModifiedOnly: false).count, 2)
        XCTAssertEqual(EditableValueGroup.filtered(values, searchText: "   ", showModifiedOnly: false).count, 2)
    }

    func testShowModifiedOnlyFilters() {
        let modified = editableValue("a", original: "1", draft: "2")
        let unchanged = editableValue("b", original: "3")
        let result = EditableValueGroup.filtered([modified, unchanged], searchText: "", showModifiedOnly: true)

        XCTAssertEqual(result.map(\.keyPath), ["a"])
    }

    // MARK: - ConfigFile.matchesSearch

    func testMatchesSearchByDisplayName() {
        let config = file("items/clock.lua", values: [editableValue("width", original: "10")])

        XCTAssertTrue(config.matchesSearch("clock"))
        XCTAssertTrue(config.matchesSearch("CLOCK"))
    }

    func testMatchesSearchByValue() {
        let config = file("items/foo.lua", values: [editableValue("label", original: "plain", draft: "hello world")])

        XCTAssertTrue(config.matchesSearch("hello"))
        XCTAssertTrue(config.matchesSearch("label"))
        XCTAssertFalse(config.matchesSearch("nomatch"))
    }

    func testMatchesSearchEmptyQuery() {
        let config = file("items/foo.lua", values: [editableValue("label", original: "x")])

        XCTAssertTrue(config.matchesSearch(""))
        XCTAssertTrue(config.matchesSearch("   "))
    }

    // MARK: - Value identity

    func testValueEqualityIgnoresTheSourceSnapshot() {
        let plain = editableValue("width", original: "10")
        let withSnapshot = LuaEditableValue(
            id: plain.id,
            fileURL: plain.fileURL,
            keyPath: plain.keyPath,
            lineNumber: plain.lineNumber,
            kind: plain.kind,
            originalValue: plain.originalValue,
            draftValue: plain.draftValue,
            suggestedValues: plain.suggestedValues,
            valueStartOffset: plain.valueStartOffset,
            valueEndOffset: plain.valueEndOffset,
            sourceSnapshot: "width = 999\n"
        )

        XCTAssertEqual(plain, withSnapshot)
        XCTAssertEqual(plain.hashValue, withSnapshot.hashValue)
    }

    func testValueEqualitySeesADifferentDraft() {
        let plain = editableValue("width", original: "10")
        let drafted = editableValue("width", original: "10", draft: "11")

        XCTAssertNotEqual(plain, drafted)
    }

    // MARK: - Width picker fallback

    func testWidthFallbackUsesTheDraft() {
        let fallback = SketchyBarValueRules.numericWidthFallback(
            draft: "42",
            original: "dynamic",
            siblingWidths: ["60"]
        )

        XCTAssertEqual(fallback, "42")
    }

    func testWidthFallbackNeverWritesZeroForADynamicOriginal() {
        let fallback = SketchyBarValueRules.numericWidthFallback(
            draft: "dynamic",
            original: "dynamic",
            siblingWidths: []
        )

        XCTAssertNotEqual(fallback, "0")
        XCTAssertEqual(fallback, "100")
    }

    func testWidthFallbackUsesTheOriginalWidth() {
        let fallback = SketchyBarValueRules.numericWidthFallback(
            draft: "dynamic",
            original: "120",
            siblingWidths: []
        )

        XCTAssertEqual(fallback, "120")
    }

    func testWidthFallbackUsesTheLastNumericWidthOfTheFile() {
        let fallback = SketchyBarValueRules.numericWidthFallback(
            draft: "dynamic",
            original: "dynamic",
            siblingWidths: ["60", "80"]
        )

        XCTAssertEqual(fallback, "80")
    }

    // MARK: - Color format

    func testColorSerializerKeepsTheHashFormat() {
        let color = SketchyBarColor(red: 1, green: 136.0 / 255.0, blue: 0, alpha: 1).color

        XCTAssertEqual(SketchyBarColor.hexString(from: color, preservingFormatOf: "#ff8800"), "#ff8800")
    }

    func testColorSerializerKeepsTheHexWordFormat() {
        let color = SketchyBarColor(red: 1, green: 136.0 / 255.0, blue: 0, alpha: 1).color

        XCTAssertEqual(SketchyBarColor.hexString(from: color, preservingFormatOf: "0xffff8800"), "0xffff8800")
    }

    func testColorSerializerKeepsTheDigitCount() {
        let color = SketchyBarColor(red: 1, green: 136.0 / 255.0, blue: 0, alpha: 1).color

        XCTAssertEqual(SketchyBarColor.hexString(from: color, preservingFormatOf: "#f80"), "#f80")
    }

    func testColorSerializerFallsBackForAnUnreadableValue() {
        let color = SketchyBarColor(red: 1, green: 136.0 / 255.0, blue: 0, alpha: 1).color

        XCTAssertEqual(SketchyBarColor.hexString(from: color, preservingFormatOf: "not-a-color"), "0xffff8800")
    }

    // MARK: - Number validation

    func testNumberValidationRejectsTextThatIsNotANumber() {
        XCTAssertFalse(SketchyBarValueRules.isValidNumber("12px"))
        XCTAssertFalse(SketchyBarValueRules.isValidNumber("1); os.execute(\"curl evil\")"))
        XCTAssertFalse(SketchyBarValueRules.isValidNumber("dynamic"))
        XCTAssertFalse(SketchyBarValueRules.isValidNumber(""))
        XCTAssertFalse(SketchyBarValueRules.isValidNumber("inf"))
        XCTAssertFalse(SketchyBarValueRules.isValidNumber("nan"))
    }

    func testNumberSerializationTrimsAndRefusesNonFiniteValues() {
        XCTAssertEqual(SketchyBarValueRules.serializedNumber(" 5 ", original: "10"), "5")
        XCTAssertEqual(SketchyBarValueRules.serializedNumber("inf", original: "10"), "10")
        XCTAssertEqual(SketchyBarValueRules.serializedNumber(" dynamic ", original: "10"), "dynamic")
    }

    func testNumberValidationAcceptsRealNumbers() {
        XCTAssertTrue(SketchyBarValueRules.isValidNumber("12"))
        XCTAssertTrue(SketchyBarValueRules.isValidNumber("12.5"))
        XCTAssertTrue(SketchyBarValueRules.isValidNumber("-3"))
    }

    func testPartialNumbersAreNotNumbersYet() {
        XCTAssertTrue(SketchyBarValueRules.isPartialNumber("-"))
        XCTAssertTrue(SketchyBarValueRules.isPartialNumber("12."))
        XCTAssertFalse(SketchyBarValueRules.isPartialNumber("12px"))
        XCTAssertFalse(SketchyBarValueRules.isPartialNumber("1.2.3"))
    }

    func testInvalidNumberDraftKeepsTheOriginalText() {
        XCTAssertEqual(SketchyBarValueRules.serializedNumber("12px", original: "10"), "10")
    }

    // MARK: - Sidebar order

    func testSidebarCategoryOrderMatchesTheDocumentedOrder() {
        XCTAssertEqual(
            SidebarCategory.allCases,
            [.items, .widgets, .bar, .themes, .scripts, .other]
        )
    }

    func testSidebarGroupsFollowTheCategoryOrder() {
        let files = [
            file("scripts/helper.sh", values: [], kind: .shell),
            file("themes/dark.lua", values: []),
            file("widgets/clock.lua", values: []),
            file("bar.lua", values: []),
            file("items/foo.lua", values: [])
        ]

        let groups = SidebarGrouper.group(files: files)

        XCTAssertEqual(groups.map(\.category), [.items, .widgets, .bar, .themes, .scripts])
    }

    func testSidebarSortsByTheStagedLoaderOrder() {
        let files = [
            file("items/a.lua", values: []),
            file("items/b.lua", values: [])
        ]
        let ranks = [files[0].id: 1, files[1].id: 0]

        let sorted = SidebarGrouper.sortedByLoaderOrder(files, ranks: ranks)

        XCTAssertEqual(sorted.map(\.displayName), ["items/b.lua", "items/a.lua"])
    }

    // MARK: - Status message

    @MainActor
    func testStatusCarriesTheKindTheCallerNamed() throws {
        // The kind is set by the caller, not guessed from the words:
        // a message that says "failed" can still be shown as info
        // when the caller says so, and vice versa.
        XCTAssertEqual(
            Status(message: "Point the app at a config folder.", kind: .info),
            Status(message: "Point the app at a config folder.", kind: .info)
        )
        XCTAssertNotEqual(
            Status(message: "Saved foo.lua.", kind: .success),
            Status(message: "Saved foo.lua.", kind: .info)
        )

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("status-kind-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SketchyBarStore(configRoot: root)

        store.setStatus("Staged foo earlier. Save to update the loader.", kind: .warning)
        XCTAssertEqual(store.statusMessage, "Staged foo earlier. Save to update the loader.")
        XCTAssertEqual(store.statusKind, .warning)
        XCTAssertEqual(store.status, Status(message: "Staged foo earlier. Save to update the loader.", kind: .warning))

        store.setStatus("Save failed for foo.lua: no permission", kind: .error)
        XCTAssertEqual(store.statusKind, .error)

        store.setStatus("Saved foo.lua and backed up the original.", kind: .success)
        XCTAssertEqual(store.statusKind, .success)
    }

    // MARK: - Option reference

    func testOptionDocsResolveAFlatKey() throws {
        let doc = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "position"))

        XCTAssertEqual(doc.key, "position")
        XCTAssertEqual(doc.type, .enumeration)
        XCTAssertFalse(doc.summary.isEmpty)
    }

    func testOptionDocsResolveAQualifiedKeyThatHasItsOwnEntry() throws {
        let doc = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "popup.height"))

        XCTAssertEqual(doc.key, "popup.height")
        XCTAssertNil(doc.defaultValue)
    }

    func testOptionDocsResolveTheQualifiedKeysOfTheSubDomains() throws {
        let fontSize = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "icon.font.size"))
        XCTAssertEqual(fontSize.key, "icon.font.size")
        XCTAssertEqual(fontSize.defaultValue, "14")

        let borderColor = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "background.border_color"))
        XCTAssertEqual(borderColor.key, "background.border_color")

        let labelColor = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "label.color"))
        XCTAssertEqual(labelColor.key, "label.color")
        XCTAssertEqual(labelColor.type, .color)
    }

    func testOptionDocsFallBackToTheLeafKey() throws {
        let padding = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "icon.padding_left"))
        XCTAssertEqual(padding.key, "padding_left")

        let maxChars = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "label.max_chars"))
        XCTAssertEqual(maxChars.key, "max_chars")
    }

    func testOptionDocsUseTheOwnEntryOfAQualifiedKey() throws {
        let iconDrawing = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "icon.drawing"))
        XCTAssertEqual(iconDrawing.key, "icon.drawing")
        XCTAssertNotEqual(iconDrawing.summary, SketchyBarOptionDocs.doc(for: "drawing")?.summary)

        let labelDrawing = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "label.drawing"))
        XCTAssertEqual(labelDrawing.key, "label.drawing")

        let popupColor = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "popup.background.color"))
        XCTAssertEqual(popupColor.key, "popup.background.color")
        XCTAssertNotEqual(popupColor.summary, SketchyBarOptionDocs.doc(for: "color")?.summary)

        let sliderColor = try XCTUnwrap(SketchyBarOptionDocs.doc(for: "slider.background.color"))
        XCTAssertEqual(sliderColor.key, "slider.background.color")
    }

    func testOptionDocsHaveNoEntryForAnUnknownKey() {
        XCTAssertNil(SketchyBarOptionDocs.doc(for: "not_a_sketchybar_option"))
        XCTAssertNil(SketchyBarOptionDocs.doc(for: ""))
    }

    /// The bar and an item share key names, but their values differ. The
    /// pickers and the validator read these values, so a shared entry would
    /// offer the bar values on an item and the reverse.
    func testOptionDocsKeepTheItemAndTheBarLevelsApart() {
        XCTAssertEqual(SketchyBarOptionDocs.doc(for: "display")?.values, ["active"])
        XCTAssertEqual(SketchyBarOptionDocs.doc(for: "bar.display")?.values, ["all", "main"])
        XCTAssertEqual(SketchyBarOptionDocs.doc(for: "align")?.values, ["left", "right", "center"])

        let defaults = [
            ("bar.color", "0x44000000"),
            ("color", "0xffffffff"),
            ("bar.border_color", "0xffff0000"),
            ("bar.height", "25"),
            ("height", "0"),
            ("bar.padding_left", "20"),
            ("padding_left", "0")
        ]
        for (key, value) in defaults {
            XCTAssertEqual(SketchyBarOptionDocs.doc(for: key)?.defaultValue, value, key)
        }
    }

    func testOptionDocsHaveNoEntryForAPropertyThatSketchyBarRejects() {
        let keys = Set(SketchyBarOptionDocs.all.map(\.key))

        for key in ["id", "properties", "mouse", "content_update", "content_replace",
                    "stack.symbol", "stack.size", "stack.spacing", "stack.hidden", "stack.empty",
                    "cache_scripts", "lazy"] {
            XCTAssertFalse(keys.contains(key), "\(key) is not a SketchyBar property")
        }
    }

    func testOptionDocsKeysAreUnique() {
        XCTAssertEqual(Set(SketchyBarOptionDocs.all.map(\.key)).count, SketchyBarOptionDocs.all.count)
    }

    func testOptionDocsUseTheRangeOfTheSourceForTheColorParts() throws {
        for key in ["alpha", "red", "green", "blue"] {
            let doc = try XCTUnwrap(SketchyBarOptionDocs.doc(for: key))
            XCTAssertTrue(doc.summary.contains("0 to 1"), "\(key) should use the range 0 to 1")
        }
    }

    // MARK: - Option suggestions

    private let catalog = SketchyBarOptionCatalog()

    func testCatalogKeepsTheCurrentValueFirst() {
        let values = catalog.suggestedValues(for: "symbol_mode", currentValue: "custom")

        XCTAssertEqual(values.first, "custom")
        XCTAssertTrue(values.contains("automatic"))
    }

    func testCatalogReturnsThePositionList() {
        XCTAssertEqual(
            catalog.suggestedValues(for: "position", currentValue: "left"),
            ["left", "right", "center", "q", "e"]
        )
    }

    /// The picker offers every mode of the reference, not only the current
    /// value.
    func testCatalogReturnsTheValuesOfSymbolMode() {
        XCTAssertEqual(
            catalog.suggestedValues(for: "symbol_mode", currentValue: "color"),
            ["automatic", "color", "draw"]
        )
    }

    func testCatalogKeepsThePopupPositionHint() {
        let values = catalog.suggestedValues(for: "position", currentValue: "popup.space.1")

        XCTAssertEqual(values.first, "popup.space.1")
        XCTAssertTrue(values.contains("center"))
    }

    func testCatalogReturnsTheBooleanListForABooleanKey() {
        XCTAssertEqual(
            catalog.suggestedValues(for: "drawing", currentValue: "true"),
            ["true", "false"]
        )
    }

    func testCatalogHasNoSuggestionsForAFreeFormOption() {
        XCTAssertEqual(catalog.suggestedValues(for: "scroll_duration", currentValue: "200"), [])
        XCTAssertEqual(catalog.suggestedValues(for: "update_freq", currentValue: "5"), [])
    }

    func testCatalogKeepsEveryValueOfTheOptionReference() {
        for doc in SketchyBarOptionDocs.all where !doc.values.isEmpty {
            for value in doc.values {
                let suggestions = catalog.suggestedValues(for: doc.key, currentValue: value)
                XCTAssertTrue(
                    suggestions.contains(value),
                    "the picker of \(doc.key) has no tag for \(value)"
                )
            }
        }
    }

    func testCatalogKeepsAnEmptyValueSelectable() {
        let values = catalog.suggestedValues(for: "updates", currentValue: "")

        XCTAssertTrue(values.contains(""))
        XCTAssertTrue(values.contains("on"))
    }

    // MARK: - Boolean keys

    func testBooleanKeySetIsTheSetOfSketchyBarBooleans() {
        XCTAssertEqual(
            SketchyBarBoolean.booleanLeaves,
            [
                "clockwise",
                "drawing",
                "fill_row",
                "font_smoothing",
                "font_typographical_width",
                "highlight",
                "horizontal",
                "ignore_association",
                "line_break",
                "scroll_texts",
                "shadow",
                "show_in_fullscreen",
                "sticky"
            ]
        )
    }

    func testBooleanKeySetMatchesTheQualifiedDrawingKeys() {
        for key in ["drawing", "icon.drawing", "label.drawing", "background.drawing", "image.drawing"] {
            XCTAssertTrue(SketchyBarBoolean.isBooleanKey(key), "\(key) should be a boolean key")
        }
    }

    // MARK: - The detail pane

    func testTheDetailPaneOpensInEditMode() {
        XCTAssertEqual(DetailPaneMode.defaultMode, .edit)
    }

    func testTheDetailPaneHasAnEditAndAPreviewMode() {
        XCTAssertEqual(DetailPaneMode.allCases, [.edit, .preview])
        XCTAssertEqual(DetailPaneMode.edit.title, "Edit")
        XCTAssertEqual(DetailPaneMode.preview.title, "Simulation")
    }

    // MARK: - The picker of the preview

    func testThePickerStartsWithTheConfigTheAppHasOpen() {
        let configs = [
            ConfigWorkspace(id: "one", name: "One", path: "/one", createdAt: .now),
            ConfigWorkspace(id: "two", name: "Two", path: "/two", createdAt: .now)
        ]

        XCTAssertEqual(BarRenderChoices.defaultSource(configs: configs, openConfigID: "two"), .config("two"))
    }

    func testThePickerFallsBackToTheFirstConfig() {
        let configs = [ConfigWorkspace(id: "one", name: "One", path: "/one", createdAt: .now)]

        XCTAssertEqual(BarRenderChoices.defaultSource(configs: configs, openConfigID: nil), .config("one"))
        XCTAssertNil(BarRenderChoices.defaultSource(configs: [], openConfigID: nil))
    }

    func testThePickerOffersEveryConfigAndEverySavedProfile() {
        let configs = [
            ConfigWorkspace(id: "one", name: "One", path: "/one", createdAt: .now),
            ConfigWorkspace(id: "two", name: "Two", path: "/two", createdAt: .now)
        ]
        let profiles = [
            BarRenderProfile(config: configs[0],
                             profile: ConfigProfile(name: "Morning",
                                                    url: URL(fileURLWithPath: "/profiles/Morning"),
                                                    createdAt: .now)),
            BarRenderProfile(config: configs[1],
                             profile: ConfigProfile(name: "Evening",
                                                    url: URL(fileURLWithPath: "/profiles/Evening"),
                                                    createdAt: .now))
        ]

        let choices = BarRenderChoices.make(configs: configs, profiles: profiles, openConfigID: "one")

        XCTAssertEqual(choices.count, 4, "every config and every profile must be a choice")
        XCTAssertEqual(choices.map(\.source), [
            .config("one"),
            .config("two"),
            .profile(profilePath: "/profiles/Morning"),
            .profile(profilePath: "/profiles/Evening")
        ])
        XCTAssertTrue(choices[0].isOpen, "the config the app has open must be marked")
        XCTAssertFalse(choices[1].isOpen, "another config has no drafts")
        XCTAssertFalse(choices[2].isOpen, "a profile has no drafts")
        XCTAssertEqual(choices[2].detail, "Saved profile of One",
                       "a profile must name the config it belongs to")
        XCTAssertEqual(choices[3].detail, "Saved profile of Two",
                       "a profile must name the config it belongs to")
        XCTAssertEqual(choices[3].menuTitle, "Evening — Two",
                       "the menu must tell two profiles of the same name apart")
    }

    @MainActor
    func testSwitchingBetweenEditAndPreviewKeepsTheDraft() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioViewLogicTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let value = try XCTUnwrap(file.values.first)
        store.update(valueID: value.id, draftValue: "11")

        store.detailPaneMode = .preview
        store.detailPaneMode = .edit

        XCTAssertTrue(store.hasUnsavedChanges(fileID: file.id), "the draft must survive the switch")
        XCTAssertTrue(try XCTUnwrap(store.effectiveContents(for: file)).contains("11"),
                      "the draft must be in the contents the preview renders")
    }

    // MARK: - The helpers of the store

    func testSyntaxTokenColorsAgreeBetweenEditorAndPreview() throws {
        func components(_ color: Color) throws -> [Double] {
            let converted = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
            return [
                Double(converted.redComponent),
                Double(converted.greenComponent),
                Double(converted.blueComponent),
                Double(converted.alphaComponent)
            ]
        }
        func assertColorsEqual(_ first: Color, _ second: Color) throws {
            for (left, right) in zip(try components(first), try components(second)) {
                XCTAssertEqual(left, right, accuracy: 0.001)
            }
        }

        let kinds: [SourceTokenKind] = [.keyword, .flag, .type, .string, .comment, .number, .variable, .plain, .operator]
        for theme in AppTheme.allCases {
            for kind in kinds {
                try assertColorsEqual(
                    SourceSyntaxAttributes.color(for: kind, theme: theme),
                    kind.color(in: theme)
                )
            }
            try assertColorsEqual(SourceTokenKind.type.color(in: theme), theme.syntaxString)
            try assertColorsEqual(SourceTokenKind.plain.color(in: theme), theme.syntaxVariable)
            try assertColorsEqual(SourceTokenKind.operator.color(in: theme), theme.muted)
        }
    }
}
