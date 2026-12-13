import Foundation
@testable import SketchyBarStudio
import XCTest

@MainActor
final class StoreDraftSafetyTests: XCTestCase {
    func testSavingOneFilePreservesAnotherFilesDraft() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        try writeTestFile("width = 10\n", to: firstURL)
        try writeTestFile("width = 20\n", to: secondURL)
        let store = try makeTestStore(configRoot: root)

        let first = try XCTUnwrap(store.files.first { $0.url == firstURL })
        let second = try XCTUnwrap(store.files.first { $0.url == secondURL })
        store.update(valueID: try XCTUnwrap(first.values.first).id, draftValue: "11")
        store.update(valueID: try XCTUnwrap(second.values.first).id, draftValue: "21")
        store.selectedFileID = first.id

        XCTAssertTrue(store.saveSelectedFile())

        let preserved = try XCTUnwrap(store.files.first { $0.id == second.id }?.values.first)
        XCTAssertEqual(preserved.originalValue, "20")
        XCTAssertEqual(preserved.draftValue, "21")
    }

    func testSourceDraftSurvivesSelectionAndReload() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        try writeTestFile("width = 10\n", to: firstURL)
        try writeTestFile("width = 20\n", to: secondURL)
        let store = try makeTestStore(configRoot: root)
        let first = try XCTUnwrap(store.files.first { $0.url == firstURL })
        let second = try XCTUnwrap(store.files.first { $0.url == secondURL })

        store.prepareSourceEditing(for: first)
        store.updateSourceContents("width = 11\n", for: first)
        store.selectedFileID = second.id
        store.reload()

        let reloadedFirst = try XCTUnwrap(store.files.first { $0.id == first.id })
        XCTAssertEqual(store.sourceContents(for: reloadedFirst), "width = 11\n")
        XCTAssertTrue(store.sourceHasUnsavedChanges(for: reloadedFirst))
    }

    func testFailedSourceSaveKeepsDraftUnsaved() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.prepareSourceEditing(for: file)
        store.updateSourceContents("width = 11\n", for: file)
        try FileManager.default.removeItem(at: fileURL)

        XCTAssertFalse(store.saveRawContents(for: file))
        XCTAssertTrue(store.sourceHasUnsavedChanges(for: file))
        XCTAssertEqual(store.sourceContents(for: file), "width = 11\n")
        XCTAssertTrue(store.statusMessage.contains("Source save failed"))
    }

    func testSourceSaveRejectsAnExternalEditWithoutLosingEitherVersion() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.prepareSourceEditing(for: file)
        store.updateSourceContents("width = 11\n", for: file)
        try writeTestFile("width = 12\n", to: fileURL)

        XCTAssertFalse(store.saveRawContents(for: file))
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 12\n")
        XCTAssertEqual(store.sourceContents(for: file), "width = 11\n")
        XCTAssertTrue(store.sourceHasUnsavedChanges(for: file))
        XCTAssertTrue(store.statusMessage.contains("changed on disk"))
    }

    func testControlEditIsRejectedWhileTheSameFileHasASourceDraft() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let value = try XCTUnwrap(file.values.first)
        store.prepareSourceEditing(for: file)
        store.updateSourceContents("width = 11\n", for: file)

        store.update(valueID: value.id, draftValue: "12")

        XCTAssertEqual(store.files.first { $0.id == file.id }?.values.first?.draftValue, "10")
        XCTAssertTrue(store.statusMessage.contains("source draft"))
    }

    func testSourceOnlySupportedFileRemainsVisible() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("scripts/event.sh")
        try writeTestFile("#!/bin/sh\nsketchybar --trigger studio_test\n", to: fileURL)

        let store = try makeTestStore(configRoot: root)

        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        XCTAssertTrue(file.values.isEmpty)
    }

    func testLoaderReorderIsStagedUntilSelectedFileIsSaved() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        let loaderURL = root.appendingPathComponent("init.lua")
        try writeTestFile("width = 10\n", to: firstURL)
        try writeTestFile("width = 20\n", to: secondURL)
        try writeTestFile("require(\"items.first\")\n-- setup stays here\nrequire(\"items.second\")\n", to: loaderURL)
        let originalLoader = try String(contentsOf: loaderURL, encoding: .utf8)
        let store = try makeTestStore(configRoot: root)
        let first = try XCTUnwrap(store.files.first { $0.url == firstURL })
        let second = try XCTUnwrap(store.files.first { $0.url == secondURL })

        store.moveItem(fileID: second.id, before: first.id)

        XCTAssertEqual(try String(contentsOf: loaderURL, encoding: .utf8), originalLoader)
        XCTAssertEqual(store.unsavedFileCount, 2)

        store.selectedFileID = second.id
        XCTAssertTrue(store.saveSelectedFile())
        XCTAssertEqual(
            try String(contentsOf: loaderURL, encoding: .utf8),
            "require(\"items.second\")\n-- setup stays here\nrequire(\"items.first\")\n"
        )
    }

    func testFilesInPreviewOrderReflectsStagedLoaderReorder() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        let loaderURL = root.appendingPathComponent("init.lua")
        try writeTestFile("width = 10\n", to: firstURL)
        try writeTestFile("width = 20\n", to: secondURL)
        try writeTestFile("require(\"items.first\")\n-- setup stays here\nrequire(\"items.second\")\n", to: loaderURL)
        let store = try makeTestStore(configRoot: root)
        let first = try XCTUnwrap(store.files.first { $0.url == firstURL })
        let second = try XCTUnwrap(store.files.first { $0.url == secondURL })

        store.moveItem(fileID: second.id, before: first.id)

        let previewOrder = store.filesInPreviewOrder
            .filter { $0.displayName.hasPrefix("items/") }
            .map(\.displayName)
        XCTAssertEqual(previewOrder, ["items/second.lua", "items/first.lua"])
    }

    func testDiscardSelectedChangesDoesNotDiscardAnotherFilesDraft() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        try writeTestFile("width = 10\n", to: firstURL)
        try writeTestFile("width = 20\n", to: secondURL)
        let store = try makeTestStore(configRoot: root)

        let first = try XCTUnwrap(store.files.first { $0.url == firstURL })
        let second = try XCTUnwrap(store.files.first { $0.url == secondURL })
        store.update(valueID: try XCTUnwrap(first.values.first).id, draftValue: "11")
        store.update(valueID: try XCTUnwrap(second.values.first).id, draftValue: "21")
        store.selectedFileID = first.id

        store.discardSelectedChanges()

        let discarded = try XCTUnwrap(store.files.first { $0.id == first.id }?.values.first)
        let preserved = try XCTUnwrap(store.files.first { $0.id == second.id }?.values.first)
        XCTAssertEqual(discarded.draftValue, "10")
        XCTAssertEqual(preserved.draftValue, "21")
    }

    func testDraftSurvivesALineInsertionAboveIt() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let clockURL = root.appendingPathComponent("items/clock.lua")
        let batteryURL = root.appendingPathComponent("items/battery.lua")
        try writeTestFile("-- clock\n-- config\nwidth = 10\n", to: clockURL)
        try writeTestFile("width = 20\n", to: batteryURL)
        let store = try makeTestStore(configRoot: root)
        let clock = try XCTUnwrap(store.files.first { $0.url == clockURL })
        let battery = try XCTUnwrap(store.files.first { $0.url == batteryURL })

        store.update(valueID: try XCTUnwrap(clock.values.first).id, draftValue: "20")
        store.update(valueID: try XCTUnwrap(battery.values.first).id, draftValue: "21")
        store.selectedFileID = battery.id

        // A formatter inserts a line above the edited value.
        try writeTestFile("-- clock\n-- config\n-- inserted\nwidth = 10\n", to: clockURL)
        XCTAssertTrue(store.saveSelectedFile())

        let preserved = try XCTUnwrap(store.files.first { $0.id == clock.id }?.values.first)
        XCTAssertEqual(preserved.originalValue, "10")
        XCTAssertEqual(preserved.draftValue, "20")
    }

    func testDraftOfADeletedValueIsKeptAndReported() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let value = try XCTUnwrap(file.values.first { $0.keyPath == "width" })

        store.update(valueID: value.id, draftValue: "11")
        try writeTestFile("height = 20\n", to: fileURL)
        store.reload()

        let kept = try XCTUnwrap(store.files.first { $0.id == file.id }?.values.first { $0.keyPath == "width" })
        XCTAssertEqual(kept.draftValue, "11")
        XCTAssertTrue(kept.isMissingFromFile)
        XCTAssertTrue(store.statusMessage.contains("no longer exist"))
    }

    func testAMissingDraftReattachesWhenTheValueReturns() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let value = try XCTUnwrap(file.values.first { $0.keyPath == "width" })

        store.update(valueID: value.id, draftValue: "11")
        try writeTestFile("height = 20\n", to: fileURL)
        store.reload()
        let flagged = try XCTUnwrap(store.files.first { $0.id == file.id }?.values.first { $0.keyPath == "width" })
        XCTAssertTrue(flagged.isMissingFromFile)
        XCTAssertTrue(store.statusMessage.contains("no longer exist"))

        // The exact line returns: the draft reattaches, is no longer
        // reported missing, and saves without a dropped-draft suffix.
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        store.reload()

        let values = try XCTUnwrap(store.files.first { $0.id == file.id }?.values)
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(Set(values.map(\.id)).count, values.count, "no two rows share an id")
        let restored = try XCTUnwrap(values.first { $0.keyPath == "width" })
        XCTAssertEqual(restored.id, value.id)
        XCTAssertEqual(restored.draftValue, "11")
        XCTAssertFalse(restored.isMissingFromFile)
        XCTAssertFalse(store.statusMessage.contains("kept as a draft"))

        store.selectedFileID = file.id
        XCTAssertTrue(store.saveSelectedFile())
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 11\nheight = 20\n")
        XCTAssertFalse(store.statusMessage.contains("could not be saved"))
    }

    func testAMissingDraftSurvivesReloadsUntilASaveReportsItOnce() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        try writeTestFile("width = 10\nheight = 20\n", to: firstURL)
        try writeTestFile("width = 20\n", to: secondURL)
        let store = try makeTestStore(configRoot: root)
        let first = try XCTUnwrap(store.files.first { $0.url == firstURL })
        let second = try XCTUnwrap(store.files.first { $0.url == secondURL })
        store.update(valueID: try XCTUnwrap(first.values.first { $0.keyPath == "width" }).id, draftValue: "11")
        store.update(valueID: try XCTUnwrap(second.values.first).id, draftValue: "21")

        // The edited line is deleted on disk, so the reload flags the
        // draft as missing.
        try writeTestFile("height = 20\n", to: firstURL)
        store.reload()
        XCTAssertTrue(store.statusMessage.contains("1 edited value no longer exists in first.lua and was kept as a draft"))

        // Saving another file reloads this file again. The missing draft
        // must survive that internal reload, still flagged and counted.
        store.selectedFileID = second.id
        XCTAssertTrue(store.saveSelectedFile())
        let afterOtherSave = try XCTUnwrap(store.files.first { $0.id == first.id }?.values.first { $0.keyPath == "width" })
        XCTAssertEqual(afterOtherSave.draftValue, "11")
        XCTAssertTrue(afterOtherSave.isMissingFromFile)
        XCTAssertTrue(store.hasUnsavedChanges(fileID: first.id))

        // A plain reload still reports the missing draft.
        store.reload()
        XCTAssertTrue(store.statusMessage.contains("1 edited value no longer exists in first.lua and was kept as a draft"))
        let afterReload = try XCTUnwrap(store.files.first { $0.id == first.id }?.values.first { $0.keyPath == "width" })
        XCTAssertEqual(afterReload.draftValue, "11")
        XCTAssertTrue(afterReload.isMissingFromFile)

        // Saving the file itself drops the missing draft and reports the
        // drop once.
        store.selectedFileID = first.id
        XCTAssertTrue(store.saveSelectedFile())
        XCTAssertEqual(
            store.statusMessage,
            "Saved items/first.lua and backed up the original under backups/. 1 edited value no longer exists in the file and could not be saved."
        )
        let saved = try XCTUnwrap(store.files.first { $0.id == first.id })
        XCTAssertFalse(saved.values.contains { $0.keyPath == "width" })
        XCTAssertEqual(try String(contentsOf: firstURL, encoding: .utf8), "height = 20\n")
    }

    func testFileMissingFromDiskKeepsItsDraftAcrossAReload() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.update(valueID: try XCTUnwrap(file.values.first).id, draftValue: "11")

        try FileManager.default.removeItem(at: fileURL)
        store.reload()

        XCTAssertFalse(store.files.contains { $0.id == file.id })
        let missing = try XCTUnwrap(store.missingFiles.first { $0.id == file.id })
        XCTAssertTrue(missing.values.contains { $0.draftValue == "11" })
        XCTAssertTrue(store.statusMessage.contains("missing from disk"))
        XCTAssertTrue(store.hasUnsavedChanges)

        // The file comes back: the draft is still there and can be saved.
        try writeTestFile("width = 10\n", to: fileURL)
        store.reload()
        let restored = try XCTUnwrap(store.files.first { $0.id == file.id }?.values.first)
        XCTAssertEqual(restored.draftValue, "11")
    }

    func testUpdateWithAnUnknownValueIDReportsTheMiss() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        try writeTestFile("width = 10\n", to: root.appendingPathComponent("items/first.lua"))
        let store = try makeTestStore(configRoot: root)

        store.update(valueID: "not-a-known-value", draftValue: "11")

        XCTAssertTrue(store.statusMessage.contains("no longer exists"))
    }

    func testSetActiveMessageSurvivesTheReload() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        try writeTestFile("require(\"items.first\")\n", to: root.appendingPathComponent("init.lua"))
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })

        store.setActive(false, fileID: file.id)

        XCTAssertTrue(store.statusMessage.contains("Deactivated"))
    }

    func testSaveSelectedFileAppliesEveryStagedLoaderOrder() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        let widgetURL = root.appendingPathComponent("widgets/one.lua")
        let otherWidgetURL = root.appendingPathComponent("widgets/two.lua")
        let loaderURL = root.appendingPathComponent("init.lua")
        let shellLoaderURL = root.appendingPathComponent("sketchybarrc")
        try writeTestFile("width = 10\n", to: firstURL)
        try writeTestFile("width = 20\n", to: secondURL)
        try writeTestFile("width = 30\n", to: widgetURL)
        try writeTestFile("width = 40\n", to: otherWidgetURL)
        try writeTestFile("require(\"items.first\")\nrequire(\"items.second\")\n", to: loaderURL)
        try writeTestFile("source widgets/one.lua\nsource widgets/two.lua\n", to: shellLoaderURL)
        let store = try makeTestStore(configRoot: root)
        let first = try XCTUnwrap(store.files.first { $0.url == firstURL })
        let second = try XCTUnwrap(store.files.first { $0.url == secondURL })
        let widget = try XCTUnwrap(store.files.first { $0.url == widgetURL })
        let otherWidget = try XCTUnwrap(store.files.first { $0.url == otherWidgetURL })

        store.moveItem(fileID: second.id, before: first.id)
        store.moveItem(fileID: otherWidget.id, before: widget.id)
        store.selectedFileID = first.id

        XCTAssertTrue(store.saveSelectedFile())

        XCTAssertEqual(
            try String(contentsOf: loaderURL, encoding: .utf8),
            "require(\"items.second\")\nrequire(\"items.first\")\n"
        )
        XCTAssertEqual(
            try String(contentsOf: shellLoaderURL, encoding: .utf8),
            "source widgets/two.lua\nsource widgets/one.lua\n"
        )
    }

    func testSymlinkedConfigRootDoesNotCreateASecondLibraryEntry() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        try writeTestFile("width = 10\n", to: root.appendingPathComponent("items/first.lua"))
        let link = root.deletingLastPathComponent().appendingPathComponent("link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: link)
        }
        let store = try makeTestStore(configRoot: root)

        store.addConfig(name: "Linked", path: link.path, selectAfterAdd: true)

        XCTAssertEqual(store.configs.count, 1)
    }

    func testSelectingTheSameConfigKeepsDrafts() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.update(valueID: try XCTUnwrap(file.values.first).id, draftValue: "11")

        store.selectConfig(try XCTUnwrap(store.selectedConfigID))

        XCTAssertEqual(store.files.first { $0.id == file.id }?.values.first?.draftValue, "11")
    }

    // MARK: - Source draft publishing

    func testSourceEditPublishesAChangeNotification() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.prepareSourceEditing(for: file)

        let notifications = Counter()
        let observation = store.objectWillChange.sink { notifications.increment() }
        defer { observation.cancel() }

        store.updateSourceContents("width = 11\n", for: file)

        XCTAssertTrue(store.sourceHasUnsavedChanges(for: file))
        XCTAssertGreaterThan(notifications.value, 0)
    }

    func testDiscardingTheSourceDraftPublishesAChangeNotification() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.prepareSourceEditing(for: file)
        store.updateSourceContents("width = 11\n", for: file)

        let notifications = Counter()
        let observation = store.objectWillChange.sink { notifications.increment() }
        defer { observation.cancel() }

        store.discardSourceChanges(for: file)

        XCTAssertFalse(store.sourceHasUnsavedChanges(for: file))
        XCTAssertGreaterThan(notifications.value, 0)
    }

    func testTheSourceDraftCanBeSavedAfterAnEdit() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.prepareSourceEditing(for: file)
        store.updateSourceContents("width = 11\n", for: file)

        XCTAssertTrue(store.saveRawContents(for: file))

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 11\n")
        XCTAssertFalse(store.sourceHasUnsavedChanges(for: file))
    }

    // MARK: - Effective contents

    func testEffectiveContentsShowTheStructuredDraft() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let value = try XCTUnwrap(file.values.first)

        XCTAssertEqual(store.effectiveContents(for: file), "width = 10\n")

        store.update(valueID: value.id, draftValue: "11")

        XCTAssertEqual(store.effectiveContents(for: file), "width = 11\n")
    }

    func testEffectiveContentsShowTheRawSourceDraft() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.prepareSourceEditing(for: file)
        store.updateSourceContents("width = 12\n", for: file)

        XCTAssertEqual(store.effectiveContents(for: file), "width = 12\n")
    }

    func testEffectiveContentsAreTheBytesTheSaveWrites() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("-- item\nwidth = 10\nlabel = \"clock\"\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        let width = try XCTUnwrap(file.values.first { $0.keyPath == "width" })

        store.update(valueID: width.id, draftValue: "20")
        let preview = try XCTUnwrap(store.effectiveContents(for: file))
        store.selectedFileID = file.id
        XCTAssertTrue(store.saveSelectedFile())

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), preview)
    }

    // MARK: - Unsaved file count

    func testUnsavedFileCountCountsStagedOrdersAndDrafts() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        let clockURL = root.appendingPathComponent("widgets/clock.lua")
        let loaderURL = root.appendingPathComponent("init.lua")
        try writeTestFile("width = 10\n", to: firstURL)
        try writeTestFile("width = 20\n", to: secondURL)
        try writeTestFile("width = 30\n", to: clockURL)
        try writeTestFile("require(\"items.first\")\nrequire(\"items.second\")\n", to: loaderURL)
        let store = try makeTestStore(configRoot: root)
        let first = try XCTUnwrap(store.files.first { $0.url == firstURL })
        let second = try XCTUnwrap(store.files.first { $0.url == secondURL })
        let clock = try XCTUnwrap(store.files.first { $0.url == clockURL })

        XCTAssertEqual(store.unsavedFileCount, 0)

        store.moveItem(fileID: second.id, before: first.id)
        store.update(valueID: try XCTUnwrap(clock.values.first).id, draftValue: "31")

        XCTAssertEqual(store.unsavedFileCount, 3)
        XCTAssertTrue(store.hasUnsavedChanges(fileID: first.id))
        XCTAssertTrue(store.hasUnsavedChanges(fileID: second.id))
        XCTAssertTrue(store.hasUnsavedChanges(fileID: clock.id))
    }

    // MARK: - Save guards

    func testAStructuredDraftIsNotSavedOverAnExternalEdit() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let store = try makeTestStore(configRoot: root)
        let file = try XCTUnwrap(store.files.first { $0.url == fileURL })
        store.update(valueID: try XCTUnwrap(file.values.first).id, draftValue: "11")
        store.selectedFileID = file.id
        try writeTestFile("width = 12\n", to: fileURL)

        XCTAssertFalse(store.saveSelectedFile())
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 12\n")
        XCTAssertEqual(store.files.first { $0.id == file.id }?.values.first?.draftValue, "11")
    }

    // MARK: - Background reload

    func testTheBackgroundReloadFillsTheStore() async throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioStoreTests", on: self)
        try writeTestFile("width = 10\n", to: root.appendingPathComponent("items/first.lua"))
        let store = try makeTestStore(configRoot: root)

        store.reloadAsync()

        try await waitUntil("the background reload fills the store", timeout: 5) { !store.files.isEmpty }
        XCTAssertEqual(store.files.count, 1)
        XCTAssertEqual(store.files.first?.values.first?.draftValue, "10")
    }
}
