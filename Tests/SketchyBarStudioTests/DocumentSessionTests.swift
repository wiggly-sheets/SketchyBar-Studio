import Foundation
@testable import SketchyBarStudio
import XCTest

final class DocumentSessionTests: XCTestCase {
    func testRawDraftSaveWritesAndUpdatesFingerprint() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: [], activationReference: nil)
        var session = DocumentSession.loading(file)

        session.updateSourceContents("width = 11\n")
        try DocumentSessionSaver(luaScanner: LuaConfigScanner(), shellScanner: ShellConfigScanner(), backupService: ConfigBackupService()).save(&session)

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 11\n")
        XCTAssertFalse(session.hasRawDraft)
        XCTAssertEqual(session.savedContents, "width = 11\n")
    }

    func testRawSaveRejectsExternalEdit() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: [], activationReference: nil)
        var session = DocumentSession.loading(file)
        session.updateSourceContents("width = 11\n")
        try writeTestFile("width = 12\n", to: fileURL)

        XCTAssertThrowsError(try DocumentSessionSaver(luaScanner: LuaConfigScanner(), shellScanner: ShellConfigScanner(), backupService: ConfigBackupService()).save(&session)) { error in
            guard case DocumentSessionError.changedOnDisk = error else {
                return XCTFail("Expected changedOnDisk, got \(error)")
            }
        }

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 12\n")
    }

    func testRawSaveRefusedAfterExternalEditKeepsPreviousMirrorBackup() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        // A previous mirror backup, distinct from both the saved contents
        // and the external edit, so a backup taken during a refused save
        // would visibly replace it.
        let backupURL = root.appendingPathComponent("backups/.sketchybar-studio/items/first.lua")
        try writeTestFile("width = 9\nprevious backup\n", to: backupURL)
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: [], activationReference: nil)
        var session = DocumentSession.loading(file)
        session.updateSourceContents("width = 11\n")
        try writeTestFile("width = 12\n", to: fileURL)

        XCTAssertThrowsError(try DocumentSessionSaver(luaScanner: LuaConfigScanner(), shellScanner: ShellConfigScanner(), backupService: ConfigBackupService()).save(&session)) { error in
            guard case DocumentSessionError.changedOnDisk = error else {
                return XCTFail("Expected changedOnDisk, got \(error)")
            }
        }

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 12\n")
        XCTAssertEqual(
            try String(contentsOf: backupURL, encoding: .utf8),
            "width = 9\nprevious backup\n",
            "a refused save must not replace the previous mirror backup"
        )
    }

    func testCompetingDraftsRejected() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        session.updateSourceContents("width = 11\n")
        var values = session.file.values
        values[0].draftValue = "12"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        XCTAssertTrue(session.hasRawDraft)
        XCTAssertTrue(session.hasStructuredDraft)
        XCTAssertThrowsError(try DocumentSessionSaver(luaScanner: LuaConfigScanner(), shellScanner: ShellConfigScanner(), backupService: ConfigBackupService()).save(&session)) { error in
            guard case DocumentSessionError.competingDrafts = error else {
                return XCTFail("Expected competingDrafts, got \(error)")
            }
        }

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 10\n")
    }

    func testStructuredSaveRewritesOnlyChangedValues() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        try DocumentSessionSaver(luaScanner: LuaConfigScanner(), shellScanner: ShellConfigScanner(), backupService: ConfigBackupService()).save(&session)

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "width = 11\nheight = 20\n")
    }

    func testAValueTheScannerCannotWriteKeepsTheDraftAndRefusesTheSave() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("label = \"a\"\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "a\nb"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        XCTAssertThrowsError(
            try DocumentSessionSaver(
                luaScanner: LuaConfigScanner(),
                shellScanner: ShellConfigScanner(),
                backupService: ConfigBackupService()
            ).save(&session)
        ) { error in
            guard case DocumentSessionError.unrepresentableValue = error else {
                return XCTFail("Expected unrepresentableValue, got \(error)")
            }
        }

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "label = \"a\"\n",
                       "the file keeps its text")
        XCTAssertTrue(session.hasUnsavedChanges, "the draft stays in memory")
    }

    func testMergePreservesValueDraftsAcrossReload() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        let freshlyScanned = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        session.merge(from: freshlyScanned)

        XCTAssertEqual(session.file.values.count, 2)
        XCTAssertEqual(session.file.values[0].draftValue, "11")
        XCTAssertEqual(session.file.values[0].originalValue, "10")
        XCTAssertEqual(session.file.values[1].draftValue, "20")
        XCTAssertEqual(session.file.values[1].originalValue, "20")
    }

    func testMergeKeepsDraftsWhenTheValueMovesToAnotherLine() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        try writeTestFile("-- inserted\nwidth = 10\n", to: fileURL)
        let rescanned = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        session.merge(from: rescanned)

        XCTAssertEqual(session.file.values.count, 1)
        XCTAssertEqual(session.file.values[0].draftValue, "11")
        XCTAssertEqual(session.file.values[0].originalValue, "10")
        XCTAssertEqual(session.file.values[0].lineNumber, 2)
    }

    func testMergeKeepsTheDraftOfADeletedValue() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        try writeTestFile("height = 20\n", to: fileURL)
        let rescanned = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        let missingCount = session.merge(from: rescanned)

        XCTAssertEqual(missingCount, 1)
        let kept = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" })
        XCTAssertEqual(kept.draftValue, "11")
        XCTAssertTrue(kept.isMissingFromFile)
    }

    func testMergeReattachesADraftWhenTheValueReturnsAtTheSamePlace() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)
        let widthID = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" }).id

        // The edited line is deleted, so the draft is flagged missing...
        try writeTestFile("height = 20\n", to: fileURL)
        let deleted = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        XCTAssertEqual(session.merge(from: deleted), 1)

        // ...then the exact line comes back, so the draft reattaches to
        // the scanned row instead of staying flagged beside it.
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        let restored = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        XCTAssertEqual(session.merge(from: restored), 0)

        XCTAssertEqual(session.file.values.count, 2)
        XCTAssertEqual(Set(session.file.values.map(\.id)).count, session.file.values.count, "no two rows share an id")
        let width = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" })
        XCTAssertEqual(width.id, widthID)
        XCTAssertEqual(width.draftValue, "11")
        XCTAssertEqual(width.originalValue, "10")
        XCTAssertFalse(width.isMissingFromFile)
    }

    func testMergeReattachesAMissingDraftWhenTheValueReturnsOnAnotherLine() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        try writeTestFile("", to: fileURL)
        let deleted = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        XCTAssertEqual(session.merge(from: deleted), 1)

        try writeTestFile("-- inserted\nwidth = 10\n", to: fileURL)
        let restored = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        XCTAssertEqual(session.merge(from: restored), 0)

        XCTAssertEqual(session.file.values.count, 1)
        let width = try XCTUnwrap(session.file.values.first)
        XCTAssertEqual(width.draftValue, "11")
        XCTAssertEqual(width.originalValue, "10")
        XCTAssertEqual(width.lineNumber, 2)
        XCTAssertFalse(width.isMissingFromFile)
    }

    func testMergeKeepsAMissingDraftWhenTheValueReturnsWithDifferentText() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nheight = 20\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        try writeTestFile("height = 20\n", to: fileURL)
        let deleted = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        XCTAssertEqual(session.merge(from: deleted), 1)

        // The line comes back holding different text at the same place:
        // the draft was made on the old text, so it stays missing beside
        // the scanned row, and the two rows do not share an id.
        try writeTestFile("width = 12\nheight = 20\n", to: fileURL)
        let restored = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        XCTAssertEqual(session.merge(from: restored), 1)

        XCTAssertEqual(session.file.values.count, 3)
        XCTAssertEqual(Set(session.file.values.map(\.id)).count, session.file.values.count, "no two rows share an id")
        let onDisk = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" && !$0.isMissingFromFile })
        XCTAssertEqual(onDisk.originalValue, "12")
        XCTAssertEqual(onDisk.draftValue, "12")
        let kept = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" && $0.isMissingFromFile })
        XCTAssertEqual(kept.draftValue, "11")
        XCTAssertEqual(kept.originalValue, "10")
        XCTAssertNotEqual(kept.id, onDisk.id)
    }

    func testMergeDoesNotAttachADraftToTheSurvivorWhenItsOwnValueIsDeleted() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nwidth = 10\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        // The drafted line is deleted. The survivor shifts up to the
        // drafted line's place and stable key, so only the value count
        // shows that the survivor is not the drafted value.
        try writeTestFile("width = 10\n", to: fileURL)
        let rescanned = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        let missingCount = session.merge(from: rescanned)

        XCTAssertEqual(missingCount, 1)
        let onDisk = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" && !$0.isMissingFromFile })
        XCTAssertEqual(onDisk.draftValue, "10")
        let kept = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" && $0.isMissingFromFile })
        XCTAssertEqual(kept.draftValue, "11")
    }

    func testMergeDoesNotReattachAMissingDraftToTheOnlySurvivor() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\nwidth = 10\nwidth = 10\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        var session = DocumentSession.loading(file)
        var values = session.file.values
        values[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil)

        // The drafted line is deleted, so the draft is flagged missing
        // beside the two survivors, neither of which takes it.
        try writeTestFile("width = 10\nwidth = 10\n", to: fileURL)
        let deleted = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        XCTAssertEqual(session.merge(from: deleted), 1)
        for value in session.file.values where !value.isMissingFromFile {
            XCTAssertEqual(value.draftValue, value.originalValue)
        }

        // Another line is deleted, leaving one survivor. Being the only
        // value still holding the draft's text does not reattach the
        // missing draft to it: the count changed twice.
        try writeTestFile("width = 10\n", to: fileURL)
        let survivor = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        XCTAssertEqual(session.merge(from: survivor), 1)

        XCTAssertEqual(session.file.values.count, 2)
        let onDisk = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" && !$0.isMissingFromFile })
        XCTAssertEqual(onDisk.draftValue, "10")
        let kept = try XCTUnwrap(session.file.values.first { $0.keyPath == "width" && $0.isMissingFromFile })
        XCTAssertEqual(kept.draftValue, "11")
    }

    func testMergeWithDuplicateStableKeysDoesNotTrap() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let scanner = LuaConfigScanner()
        let scanned = scanner.scan(fileURL: fileURL)
        let original = try XCTUnwrap(scanned.first)
        var duplicate = LuaEditableValue(
            id: original.id + "-duplicate",
            fileURL: original.fileURL,
            keyPath: original.keyPath,
            lineNumber: original.lineNumber,
            kind: original.kind,
            originalValue: original.originalValue,
            draftValue: "12",
            suggestedValues: original.suggestedValues,
            valueStartOffset: original.valueEndOffset,
            valueEndOffset: original.valueEndOffset,
            sourceSnapshot: original.sourceSnapshot
        )
        duplicate.stableKey = original.stableKey
        var values = scanned
        values.append(duplicate)
        var session = DocumentSession.loading(ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: values, activationReference: nil))
        var drafted = session.file.values
        drafted[0].draftValue = "11"
        session.file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: drafted, activationReference: nil)

        let rescanned = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: scanner.scan(fileURL: fileURL), activationReference: nil)
        session.merge(from: rescanned)

        // Two drafted rows held the survivor's place and stable key, so
        // the count guard keeps both drafts missing instead of guessing
        // which drafted row the survivor is. Neither draft is lost.
        let kept = try XCTUnwrap(session.file.values.first { $0.draftValue == "11" && $0.isMissingFromFile })
        XCTAssertEqual(kept.originalValue, "10")
        XCTAssertTrue(session.file.values.contains { $0.draftValue == "12" && $0.isMissingFromFile })
        XCTAssertEqual(session.file.values.first { !$0.isMissingFromFile }?.draftValue, "10")
    }

    func testDiscardSourceChangesReloadsFromDisk() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioDocumentSessionTests", on: self)
        let fileURL = root.appendingPathComponent("items/first.lua")
        try writeTestFile("width = 10\n", to: fileURL)
        let file = ConfigFile(url: fileURL, rootURL: root, kind: .lua, values: [], activationReference: nil)
        var session = DocumentSession.loading(file)

        session.updateSourceContents("width = 11\n")
        try writeTestFile("width = 12\n", to: fileURL)
        session.discardSourceChanges()

        XCTAssertEqual(session.sourceContents, "width = 12\n")
        XCTAssertFalse(session.hasRawDraft)
    }

    func testExtensionlessLuaSnapshotRefusesAnInvalidLuaEscape() {
        let luaValue = LuaEditableValue(
            id: "sketchybarrc:2:label:8",
            fileURL: URL(fileURLWithPath: "/tmp/sketchybarrc"),
            keyPath: "label",
            lineNumber: 2,
            kind: .string,
            originalValue: "a",
            draftValue: "C:\\Users",
            suggestedValues: [],
            valueStartOffset: 8,
            valueEndOffset: 11,
            sourceSnapshot: "require(\"items/clock\")\nlabel = \"a\"\n"
        )
        XCTAssertFalse(SketchyBarValueRules.canSerializeDraft(luaValue),
                       "an invalid Lua escape in an extensionless Lua rc is refused")

        var escaped = luaValue
        escaped.draftValue = "C:\\\\Users"
        XCTAssertTrue(SketchyBarValueRules.canSerializeDraft(escaped),
                      "an escaped backslash stays writable")

        let shellValue = LuaEditableValue(
            id: "config.sh:2:LABEL:8",
            fileURL: URL(fileURLWithPath: "/tmp/config.sh"),
            keyPath: "LABEL",
            lineNumber: 2,
            kind: .string,
            originalValue: "a",
            draftValue: "C:\\Users",
            suggestedValues: [],
            valueStartOffset: 8,
            valueEndOffset: 11,
            sourceSnapshot: "#!/bin/sh\nLABEL=a\n"
        )
        XCTAssertTrue(SketchyBarValueRules.canSerializeDraft(shellValue),
                      "a shell file keeps the backslash")
    }

    func testExtensionlessCRLFLuaSnapshotUsesLuaEscapeRules() {
        var luaValue = LuaEditableValue(
            id: "sketchybarrc:3:label:8",
            fileURL: URL(fileURLWithPath: "/tmp/sketchybarrc"),
            keyPath: "label",
            lineNumber: 3,
            kind: .string,
            originalValue: "a",
            draftValue: "C:\\Users",
            suggestedValues: [],
            valueStartOffset: 8,
            valueEndOffset: 11,
            sourceSnapshot: "-- clock\r\nrequire(\"items/clock\")\r\nlabel = \"a\"\r\n"
        )
        XCTAssertFalse(SketchyBarValueRules.canSerializeDraft(luaValue),
                       "an invalid Lua escape in a CRLF Lua rc is refused")

        luaValue.draftValue = "\\x414"
        XCTAssertTrue(SketchyBarValueRules.canSerializeDraft(luaValue),
                      "a hex escape takes two digits and the rest is literal")

        luaValue.draftValue = "\\1234"
        XCTAssertTrue(SketchyBarValueRules.canSerializeDraft(luaValue),
                      "a decimal escape takes three digits and the rest is literal")
    }
}