import Foundation
@testable import SketchyBarStudio
import XCTest

final class FileSafetyTests: XCTestCase {
    // MARK: - Symlinked config files

    func testEditingSymlinkedConfigFileKeepsTheSymlinkAndUpdatesTheTarget() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("configs/current")
        let realFile = testRoot.appendingPathComponent("dotfiles/battery.lua")
        let linkedFile = configRoot.appendingPathComponent("battery.lua")
        try writeTestFile("original\n", to: realFile)
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedFile, withDestinationURL: realFile)

        let file = ConfigFile(url: linkedFile, rootURL: configRoot, kind: .lua, values: [], activationReference: nil)
        var session = DocumentSession.loading(file)
        session.updateSourceContents("edited\n")
        try DocumentSessionSaver(
            luaScanner: LuaConfigScanner(),
            shellScanner: ShellConfigScanner(),
            backupService: ConfigBackupService()
        ).save(&session)

        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: linkedFile.path),
            realFile.path
        )
        XCTAssertEqual(try String(contentsOf: realFile, encoding: .utf8), "edited\n")
    }

    func testSavingSnapshotThroughSymlinkKeepsTheSymlinkAndUpdatesTheTarget() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let supportRoot = testRoot.appendingPathComponent("support")
        let realFile = testRoot.appendingPathComponent("elsewhere/snapshot.json")
        try writeTestFile("old\n", to: realFile)
        try FileManager.default.createDirectory(at: supportRoot, withIntermediateDirectories: true)
        let store = LiveBarSnapshotStore(appSupportRoot: supportRoot)
        try FileManager.default.createSymbolicLink(at: store.url, withDestinationURL: realFile)

        let snapshot = LiveBarSnapshot(createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                       properties: [
                                           LiveBarSnapshot.Property(alias: "clock", key: "label", value: "09:00")
                                       ])
        try store.save(snapshot)

        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: store.url.path),
            realFile.path
        )
        XCTAssertEqual(store.load(), snapshot)
    }

    func testWritingThroughADanglingSymlinkKeepsTheLinkAndCreatesTheTarget() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("configs/current")
        let realFile = testRoot.appendingPathComponent("dotfiles/battery.lua")
        let linkedFile = configRoot.appendingPathComponent("battery.lua")
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The target does not exist yet, so the link dangles. A write
        // through it resolves to the target instead of replacing the
        // dangling link with a regular file.
        try FileManager.default.createSymbolicLink(at: linkedFile, withDestinationURL: realFile)

        let replacer = SafeFileReplacer()
        // The link resolves to its target path. Compare components, not
        // the whole URL: the fully resolved spelling of the temporary
        // root's ancestors differs by platform (`/var` vs `/private/var`),
        // and `resolvingSymlinksInPath` keeps that spelling unresolved.
        let resolved = replacer.resolvedFileURL(for: linkedFile)
        XCTAssertNotEqual(resolved.path, linkedFile.path)
        XCTAssertEqual(resolved.lastPathComponent, realFile.lastPathComponent)
        XCTAssertEqual(resolved.deletingLastPathComponent().lastPathComponent, "dotfiles")
        try replacer.writeAtomicallyPreservingSymlinks("edited\n", to: linkedFile)

        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: linkedFile.path),
            realFile.path
        )
        XCTAssertEqual(try String(contentsOf: realFile, encoding: .utf8), "edited\n")
    }

    func testBackupOfSymlinkedFileIsRegularFileWithPreEditContent() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("configs/current")
        let realFile = testRoot.appendingPathComponent("dotfiles/battery.lua")
        let linkedFile = configRoot.appendingPathComponent("battery.lua")
        try writeTestFile("original\n", to: realFile)
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedFile, withDestinationURL: realFile)

        let backupURL = try ConfigBackupService().backup(fileURL: linkedFile, rootURL: configRoot)

        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: backupURL.path))
        XCTAssertEqual(try String(contentsOf: backupURL, encoding: .utf8), "original\n")
    }

    // MARK: - Containment policies

    func testResolvedContainmentRejectsSymlinkedFolderPointingOutside() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("configs/current")
        let outside = testRoot.appendingPathComponent("outside")
        try writeTestFile("outside\n", to: outside.appendingPathComponent("evil.lua"))
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: configRoot.appendingPathComponent("linked"),
            withDestinationURL: outside
        )
        let viaLink = configRoot.appendingPathComponent("linked/evil.lua")
        let direct = configRoot.appendingPathComponent("bar.lua")
        try writeTestFile("inside\n", to: direct)

        // The standardized spelling is inside the root; the fully
        // resolved path escapes it, so the resolved policy refuses it.
        XCTAssertTrue(ConfigPath.isInside(viaLink, root: configRoot))
        XCTAssertFalse(ConfigPath.isResolvedInside(viaLink, root: configRoot))
        XCTAssertTrue(ConfigPath.isInside(direct, root: configRoot))
        XCTAssertTrue(ConfigPath.isResolvedInside(direct, root: configRoot))
        XCTAssertFalse(ConfigPath.isInside(configRoot, root: configRoot))
        XCTAssertFalse(ConfigPath.isResolvedInside(configRoot, root: configRoot))
    }

    func testResolvedContainmentResolvesDanglingSymlinks() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("configs/current")
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        // The targets do not exist yet, so the links dangle and fileExists
        // follows them to nothing. The link itself is still there, and a
        // write through it would land at its target.
        try FileManager.default.createSymbolicLink(
            at: configRoot.appendingPathComponent("linked-out"),
            withDestinationURL: testRoot.appendingPathComponent("outside/not-created-yet")
        )
        try FileManager.default.createSymbolicLink(
            at: configRoot.appendingPathComponent("linked-in"),
            withDestinationURL: configRoot.appendingPathComponent("real/not-created-yet")
        )
        try FileManager.default.createSymbolicLink(
            atPath: configRoot.appendingPathComponent("linked-relative").path,
            withDestinationPath: "../outside-relative"
        )

        XCTAssertFalse(ConfigPath.isResolvedInside(
            configRoot.appendingPathComponent("linked-out/evil.lua"), root: configRoot))
        XCTAssertFalse(ConfigPath.isResolvedInside(
            configRoot.appendingPathComponent("linked-relative/evil.lua"), root: configRoot))
        XCTAssertFalse(ConfigPath.isResolvedInside(
            configRoot.appendingPathComponent("linked-out"), root: configRoot))
        // A dangling link whose target stays inside the root resolves
        // inside, to where the link points.
        XCTAssertTrue(ConfigPath.isResolvedInside(
            configRoot.appendingPathComponent("linked-in/evil.lua"), root: configRoot))
    }

    // MARK: - Config switching

    func testConfigSwitchRejectsSourceNestedInsideSymlinkedLiveRoot() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let liveTarget = testRoot.appendingPathComponent("dotfiles/sketchybar")
        let liveRoot = testRoot.appendingPathComponent("live/sketchybar")
        let nestedSource = liveTarget.appendingPathComponent("profiles/alternate")
        try writeTestFile("current\n", to: liveTarget.appendingPathComponent("bar.lua"))
        try writeTestFile("alternate\n", to: nestedSource.appendingPathComponent("init.lua"))
        try FileManager.default.createDirectory(
            at: liveRoot.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: liveRoot, withDestinationURL: liveTarget)

        let service = ConfigSwitchService(
            liveSketchyBarConfigURL: liveRoot,
            appSupportRoot: testRoot.appendingPathComponent("Application Support/SketchyBarStudio")
        )

        XCTAssertThrowsError(
            try service.activate(config: ConfigWorkspace.make(name: "Nested", url: nestedSource))
        ) { error in
            guard case ConfigSwitchError.unsafeSource = error else {
                return XCTFail("Expected an unsafe-source error, got \(error)")
            }
        }
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: liveRoot.path),
            liveTarget.path
        )
    }

    // MARK: - Loader matching

    func testBareRequireIsNotAttributedToNestedItem() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let nestedItem = testRoot.appendingPathComponent("items/battery.lua")
        let rootItem = testRoot.appendingPathComponent("battery.lua")
        try writeTestFile("drawing = true\n", to: nestedItem)
        try writeTestFile("drawing = true\n", to: rootItem)
        try writeTestFile("require(\"battery\")\n", to: testRoot.appendingPathComponent("init.lua"))

        let references = ConfigActivationService().references(
            for: [nestedItem, rootItem],
            rootURL: testRoot
        )

        XCTAssertNil(references[nestedItem.path])
        XCTAssertEqual(references[rootItem.path]?.lineNumber, 1)
    }

    func testTogglingItemCommentsEveryLoaderReference() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let itemURL = testRoot.appendingPathComponent("items/battery.lua")
        let initURL = testRoot.appendingPathComponent("init.lua")
        let rcURL = testRoot.appendingPathComponent("sketchybarrc")
        try writeTestFile("drawing = true\n", to: itemURL)
        try writeTestFile("require(\"items.battery\")\n", to: initURL)
        try writeTestFile("source \"$CONFIG_DIR/items/battery.lua\"\n", to: rcURL)

        let service = ConfigActivationService()
        let reference = try XCTUnwrap(service.reference(for: itemURL, rootURL: testRoot))
        XCTAssertEqual(reference.matches.count, 2)
        let file = ConfigFile(
            url: itemURL,
            rootURL: testRoot,
            kind: .lua,
            values: [],
            activationReference: reference
        )

        try service.setActive(false, for: file)

        XCTAssertEqual(
            try String(contentsOf: initURL, encoding: .utf8),
            "-- require(\"items.battery\")\n"
        )
        XCTAssertEqual(
            try String(contentsOf: rcURL, encoding: .utf8),
            "# source \"$CONFIG_DIR/items/battery.lua\"\n"
        )
    }

    func testRestoreWithMissingSecondEntrypointLeavesFirstEntrypointUntouched() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let firstURL = testRoot.appendingPathComponent("init.lua")
        let missingURL = testRoot.appendingPathComponent("sketchybarrc")
        try writeTestFile("after first\n", to: firstURL)
        // The second entrypoint is never created, so its read fails in
        // phase 1, before any entrypoint is written.

        let service = ConfigActivationService()
        let changes = [
            ActivationChange(
                entrypointURL: firstURL,
                previousContents: "before first\n",
                newContents: "after first\n"
            ),
            ActivationChange(
                entrypointURL: missingURL,
                previousContents: "before second\n",
                newContents: "after second\n"
            )
        ]

        XCTAssertThrowsError(try service.restore(changes, rootURL: testRoot))
        XCTAssertEqual(try String(contentsOf: firstURL, encoding: .utf8), "after first\n")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: testRoot
                .appendingPathComponent("backups")
                .appendingPathComponent(ConfigBackupService.mirrorDirectoryName)
                .appendingPathComponent("init.lua")
                .path
        ))
    }

    func testRollbackReportKeepsCombinedErrorMessageUnchanged() throws {
        func failure(_ message: String) -> Error {
            NSError(domain: "RollbackReportTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }

        // Labelled record (entrypoint restore), plain record and append
        // (store install) keep their order and their exact wording.
        var report = RollbackReport()
        report.record(label: "init.lua", error: failure("write failed"))
        report.record(failure("remove failed"))
        var extra = RollbackReport()
        extra.record(label: "sketchybarrc", error: failure("restore failed"))
        report.append(extra)

        let combined = report.combinedError(original: failure("original failed"))
        guard case ActivationUpdateError.rollbackIncomplete = combined else {
            return XCTFail("expected rollbackIncomplete, got \(combined)")
        }
        XCTAssertFalse(report.isEmpty)
        XCTAssertTrue(RollbackReport().isEmpty)
        XCTAssertEqual(
            combined.localizedDescription,
            "The change failed and part of the rollback could not be applied: original failed; rollback: init.lua: write failed; remove failed; sketchybarrc: restore failed"
        )
    }

    func testSetActiveSurfacesAFailedRollback() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let itemURL = testRoot.appendingPathComponent("items/battery.lua")
        let initURL = testRoot.appendingPathComponent("init.lua")
        let rcURL = testRoot.appendingPathComponent("sketchybarrc")
        try writeTestFile("drawing = true\n", to: itemURL)
        // The first entrypoint already holds the toggled state, so its
        // write is a no-op that still records a change. The second
        // entrypoint then fails on its backup, and putting the first
        // entrypoint back fails on the same backup blocker, so the
        // thrown error must carry both failures. The active bar require
        // keeps the file detected as Lua: a commented require alone is
        // a comment, not code, and the scan would miss the entrypoint.
        try writeTestFile("require(\"bar\")\n-- require(\"items.battery\")\n", to: initURL)
        try writeTestFile("source \"$CONFIG_DIR/items/battery.lua\"\n", to: rcURL)
        // A regular file where the backup mirror folder belongs makes
        // every backup under the root fail.
        try writeTestFile("blocker\n", to: testRoot.appendingPathComponent("backups/.sketchybar-studio"))

        let service = ConfigActivationService()
        let reference = try XCTUnwrap(service.reference(for: itemURL, rootURL: testRoot))
        XCTAssertEqual(reference.matches.count, 2)
        let file = ConfigFile(
            url: itemURL,
            rootURL: testRoot,
            kind: .lua,
            values: [],
            activationReference: reference
        )

        XCTAssertThrowsError(try service.setActive(false, for: file)) { error in
            guard case ActivationUpdateError.rollbackIncomplete = error else {
                return XCTFail("expected rollbackIncomplete, got \(error)")
            }
            XCTAssertTrue(error.localizedDescription.contains("rollback:"), "\(error)")
        }

        XCTAssertEqual(
            try String(contentsOf: initURL, encoding: .utf8),
            "require(\"bar\")\n-- require(\"items.battery\")\n"
        )
        XCTAssertEqual(
            try String(contentsOf: rcURL, encoding: .utf8),
            "source \"$CONFIG_DIR/items/battery.lua\"\n"
        )
    }

    func testByteOrderMarkEntrypointStillExposesFirstRequire() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let itemURL = testRoot.appendingPathComponent("items/battery.lua")
        try writeTestFile("drawing = true\n", to: itemURL)
        let initURL = testRoot.appendingPathComponent("init.lua")
        try Data([0xEF, 0xBB, 0xBF] + Array("require(\"items.battery\")\n".utf8)).write(to: initURL)

        let reference = ConfigActivationService().reference(for: itemURL, rootURL: testRoot)

        XCTAssertEqual(reference?.lineNumber, 1)
    }

    // MARK: - Backups

    func testFailedBackupCopyKeepsPreviousBackup() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("config")
        let fileURL = configRoot.appendingPathComponent("battery.lua")
        try writeTestFile("first\n", to: fileURL)

        let backupURL = try ConfigBackupService().backup(fileURL: fileURL, rootURL: configRoot)
        XCTAssertEqual(try String(contentsOf: backupURL, encoding: .utf8), "first\n")

        try writeTestFile("second\n", to: fileURL)
        let failingService = ConfigBackupService(fileManager: FailingFileManager(failsCopyItem: true))

        XCTAssertThrowsError(try failingService.backup(fileURL: fileURL, rootURL: configRoot))
        XCTAssertEqual(try String(contentsOf: backupURL, encoding: .utf8), "first\n")
    }

    func testBackupMirrorDoesNotOverwriteUserFileInBackupsFolder() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("config")
        let fileURL = configRoot.appendingPathComponent("battery.lua")
        let userBackup = configRoot.appendingPathComponent("backups/battery.lua")
        try writeTestFile("original\n", to: fileURL)
        try writeTestFile("user scratch\n", to: userBackup)

        _ = try ConfigBackupService().backup(fileURL: fileURL, rootURL: configRoot)

        XCTAssertEqual(try String(contentsOf: userBackup, encoding: .utf8), "user scratch\n")
    }

    func testBackupRejectsFileOutsideConfigRoot() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("config")
        let outsideFile = testRoot.appendingPathComponent("elsewhere/battery.lua")
        try writeTestFile("original\n", to: outsideFile)

        XCTAssertThrowsError(
            try ConfigBackupService().backup(fileURL: outsideFile, rootURL: configRoot)
        ) { error in
            guard case ConfigBackupError.fileOutsideRoot = error else {
                return XCTFail("Expected a file-outside-root error, got \(error)")
            }
        }
    }

    // MARK: - Displaced copies

    // MARK: - Profiles

    func testProfileNameWithLeadingDotIsListed() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("config")
        try writeTestFile("current\n", to: configRoot.appendingPathComponent("bar.lua"))

        let service = ProfileArchiveService(
            appSupportRoot: testRoot.appendingPathComponent("Application Support/SketchyBarStudio")
        )
        try service.saveProfile(named: ".backup", from: configRoot, configID: "workspace")

        let profiles = service.listProfiles(for: "workspace")
        XCTAssertEqual(profiles.map(\.name), ["backup"])
    }

    func testProfileSnapshotSkipsBackupMirror() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let appSupportRoot = testRoot.appendingPathComponent("Application Support/SketchyBarStudio")
        let configRoot = testRoot.appendingPathComponent("config")
        let fileURL = configRoot.appendingPathComponent("battery.lua")
        try writeTestFile("original\n", to: fileURL)
        try writeTestFile("backup copy\n", to: configRoot.appendingPathComponent("backups/battery.lua"))

        let service = ProfileArchiveService(appSupportRoot: appSupportRoot)
        try service.saveProfile(named: "Snapshot", from: configRoot, configID: "workspace")

        let snapshotRoot = service.profilesRoot(for: "workspace").appendingPathComponent("Snapshot")
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotRoot.appendingPathComponent("backups").path))
        XCTAssertEqual(
            try String(contentsOf: snapshotRoot.appendingPathComponent("battery.lua"), encoding: .utf8),
            "original\n"
        )
    }

    func testStaleStagingDirectoryIsSweptBeforeTheNextOperation() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let appSupportRoot = testRoot.appendingPathComponent("Application Support/SketchyBarStudio")
        let liveRoot = testRoot.appendingPathComponent("live/sketchybar")
        let profileRoot = testRoot.appendingPathComponent("profiles/selected")
        try writeTestFile("current\n", to: liveRoot.appendingPathComponent("bar.lua"))
        try writeTestFile("restored\n", to: profileRoot.appendingPathComponent("bar.lua"))
        let staleStaging = liveRoot.deletingLastPathComponent()
            .appendingPathComponent(".sketchybar.studio-restore-stale")
        try writeTestFile("leftover\n", to: staleStaging.appendingPathComponent("bar.lua"))

        let service = ProfileArchiveService(appSupportRoot: appSupportRoot)
        try service.restore(
            profile: ConfigProfile(name: "Selected", url: profileRoot, createdAt: .now),
            to: liveRoot
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: staleStaging.path))
    }

    // MARK: - Config library

    func testSavingConfigLibraryThroughSymlinkKeepsTheSymlinkAndUpdatesTheTarget() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let libraryURL = testRoot.appendingPathComponent("support/config-library.json")
        let realFile = testRoot.appendingPathComponent("elsewhere/config-library.json")
        try writeTestFile("[]\n", to: realFile)
        try FileManager.default.createDirectory(at: libraryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: libraryURL, withDestinationURL: realFile)
        let service = ConfigLibraryService(libraryURL: libraryURL)

        try service.save([ConfigWorkspace.make(name: "Test", url: testRoot)])

        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: libraryURL.path),
            realFile.path
        )
        XCTAssertEqual(
            try service.load(defaultConfigRoot: testRoot).map(\.name),
            ["Test"]
        )
    }

    func testCorruptConfigLibraryIsReportedAndNotOverwritten() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let libraryURL = testRoot.appendingPathComponent("config-library.json")
        try Data("{ not json".utf8).write(to: libraryURL)
        let service = ConfigLibraryService(libraryURL: libraryURL)

        XCTAssertThrowsError(try service.load(defaultConfigRoot: testRoot)) { error in
            guard case ConfigLibraryError.corrupt = error else {
                return XCTFail("Expected a corrupt-library error, got \(error)")
            }
        }
        XCTAssertThrowsError(
            try service.save([ConfigWorkspace.make(name: "Test", url: testRoot)])
        )
        XCTAssertEqual(try String(contentsOf: libraryURL, encoding: .utf8), "{ not json")
    }

    // MARK: - Crash recovery

    func testRecoverPendingInstallRestoresMissingLivePath() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let appSupportRoot = testRoot.appendingPathComponent("Application Support/SketchyBarStudio")
        let destination = testRoot.appendingPathComponent("live/sketchybar")
        let displaced = testRoot.appendingPathComponent("live/.sketchybar.studio-rollback-old")
        try writeTestFile("original\n", to: displaced.appendingPathComponent("bar.lua"))

        let replacer = SafeFileReplacer(appSupportRoot: appSupportRoot)
        let journal = """
        {
          "staged": "\(testRoot.appendingPathComponent("live/.sketchybar.studio-switch-staged").path)",
          "destination": "\(destination.path)",
          "displaced": "\(displaced.path)",
          "keepDisplaced": true
        }
        """
        try writeTestFile(journal, to: appSupportRoot.appendingPathComponent("pending-install.json"))

        replacer.recoverPendingInstalls()

        XCTAssertEqual(
            try String(contentsOf: destination.appendingPathComponent("bar.lua"), encoding: .utf8),
            "original\n"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: appSupportRoot.appendingPathComponent("pending-install.json").path)
        )
    }

    // MARK: - The preview bridge

    func testTheBridgeOverAConfigRootChangesNothingOnDisk() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("config")
        try writeTestFile("""
        #!/bin/sh
        sketchybar --bar height=30
        sketchybar --default icon.padding_left=2
        sketchybar --add item clock right
        sketchybar --set clock label="10:00"
        """, to: configRoot.appendingPathComponent("sketchybarrc"))
        try writeTestFile("""
        sbar.default({ icon = { padding_left = 2 } })
        sbar.add("item", "clock", { position = "right" })
        """, to: configRoot.appendingPathComponent("default.lua"))
        try writeTestFile("user scratch\n", to: configRoot.appendingPathComponent("backups/sketchybarrc"))

        let before = try snapshot(of: configRoot)

        let plan = renderPlan(of: configRoot)
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }
        PreviewConfigBridge.apply(plan, to: handle)

        XCTAssertEqual(before, try snapshot(of: configRoot))
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("backups/sketchybarrc"), encoding: .utf8),
            "user scratch\n"
        )
    }

    /// The live-value cycle of the preview changes nothing on the disk.
    ///
    /// The cycle is the one of the preview: read the config, run the
    /// scripts of the items, read what they set and render the bar. The
    /// scripts run in a child process and write into a sink file of their
    /// own, so nothing of the config of the user is touched.
    func testTheLiveValueCycleOfThePreviewChangesNothingOnDisk() throws {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioFileSafetyTests", on: self)
        let configRoot = testRoot.appendingPathComponent("config")
        try writeTestFile("""
        sbar.add("item", "clock", {
            position = "right",
            label = "before",
            script = "sketchybar --set clock label=12:00",
        })
        """, to: configRoot.appendingPathComponent("items/clock.lua"))
        try writeTestFile("user scratch\n", to: configRoot.appendingPathComponent("backups/sketchybarrc"))

        let before = try snapshot(of: configRoot)

        let plan = renderPlan(of: configRoot)
        let handle = try XCTUnwrap(SketchyBarPreviewC.create())
        defer { SketchyBarPreviewC.destroy(handle) }
        PreviewConfigBridge.apply(plan, to: handle)

        let scripts = plan.items.compactMap { item -> PreviewScriptRunner.Script? in
            guard let script = item.properties.first(where: { $0.key == "script" })?.value else { return nil }
            return PreviewScriptRunner.Script(alias: item.alias, script: script)
        }
        let runner = PreviewScriptRunner()
        let outcome = runner.values(for: scripts, in: handle)
        for assignment in outcome.assignments {
            SketchyBarPreviewC.setItem(handle,
                                       alias: assignment.alias,
                                       key: assignment.key,
                                       value: assignment.value)
        }
        _ = SketchyBarPreviewC.render(handle)

        XCTAssertEqual(before, try snapshot(of: configRoot))
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("backups/sketchybarrc"), encoding: .utf8),
            "user scratch\n"
        )
    }

    /// The bytes and the modification date of every file under a folder.
    private func snapshot(of root: URL) throws -> [String: FileState] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil
        ) else { return [:] }

        var states: [String: FileState] = [:]
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard values.isRegularFile == true else { continue }
            states[url.path] = FileState(
                bytes: try Data(contentsOf: url),
                modified: values.contentModificationDate
            )
        }
        return states
    }
}

/// The state of a file on disk: its bytes and its modification date.
private struct FileState: Equatable {
    let bytes: Data
    let modified: Date?
}

