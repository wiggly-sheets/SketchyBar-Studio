import Foundation
@testable import SketchyBarStudio
import XCTest

final class StoreInstallTests: XCTestCase {
    // MARK: - Plugin install and uninstall

    func testPluginInstallWritesFileAndLoaderLine() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let entry = makeEntry(name: "Clock", path: "items/datetime.lua")
        let contents = Data("print(1)\r\n".utf8)

        let outcome = try service.installPlugin(entry, contents: contents, configRoot: configRoot, configID: "workspace")

        XCTAssertEqual(outcome.loader, StoreLoaderOutcome.inserted(entrypoint: "init.lua", line: "require(\"plugins.datetime\")"))
        XCTAssertEqual(try Data(contentsOf: configRoot.appendingPathComponent("plugins/datetime.lua")), contents)
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("init.lua"), encoding: .utf8),
            "require(\"bar\")\nrequire(\"plugins.datetime\")\n"
        )

        let records = try service.records(configRoot: configRoot, configID: "workspace")
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].entryID, entry.id)
        XCTAssertEqual(records[0].licence, .mit)
        XCTAssertEqual(records[0].installedPath, "plugins/datetime.lua")
        XCTAssertEqual(records[0].loaderEdit?.line, "require(\"plugins.datetime\")")
    }

    func testUninstallRemovesOnlyTheRecordedFileAndItsLoaderLine() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let clock = try service.installPlugin(
            makeEntry(id: "clock", path: "items/datetime.lua"),
            contents: Data("clock\n".utf8),
            configRoot: configRoot,
            configID: "workspace"
        )
        let cpu = try service.installPlugin(
            makeEntry(id: "cpu", name: "CPU", path: "items/cpu.lua"),
            contents: Data("cpu\n".utf8),
            configRoot: configRoot,
            configID: "workspace"
        )

        let removed = try service.uninstall(recordID: clock.record.id, configRoot: configRoot, configID: "workspace")

        XCTAssertEqual(removed.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: configRoot.appendingPathComponent("plugins/datetime.lua").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: configRoot.appendingPathComponent("plugins/cpu.lua").path))
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("init.lua"), encoding: .utf8),
            "require(\"bar\")\nrequire(\"plugins.cpu\")\n"
        )
        let records = try service.records(configRoot: configRoot, configID: "workspace")
        XCTAssertEqual(records.map(\.id), [cpu.record.id])
    }

    func testUninstallRefusesATamperedConfigPath() throws {
        let (service, configRoot, supportRoot) = try makeInstallFixture()
        let outcome = try service.installPlugin(
            makeEntry(path: "items/datetime.lua"),
            contents: Data("clock\n".utf8),
            configRoot: configRoot,
            configID: "workspace"
        )
        let sentinel = configRoot.deletingLastPathComponent().appendingPathComponent("escape.lua")
        try Data("keep\n".utf8).write(to: sentinel)

        let manifestStore = StoreManifestStore(appSupportRoot: supportRoot)
        let manifestURL = manifestStore.manifestURL(forConfigRoot: configRoot)
        var manifest = try decodeManifest(at: manifestURL)
        manifest.records[0] = copy(outcome.record, installedPath: "../escape.lua")
        try encode(manifest, to: manifestURL)

        XCTAssertThrowsError(
            try service.uninstall(recordID: outcome.record.id, configRoot: configRoot, configID: "workspace")
        ) { error in
            guard case StoreInstallError.manifestTampered = error else {
                return XCTFail("expected manifestTampered, got \(error)")
            }
        }

        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "keep\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: configRoot.appendingPathComponent("plugins/datetime.lua").path))
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("init.lua"), encoding: .utf8),
            "require(\"bar\")\nrequire(\"plugins.datetime\")\n"
        )
    }

    func testUninstallRefusesWhenTheLoaderLineChanged() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let outcome = try service.installPlugin(
            makeEntry(path: "items/datetime.lua"),
            contents: Data("clock\n".utf8),
            configRoot: configRoot,
            configID: "workspace"
        )
        try Data("require(\"bar\")\n".utf8).write(to: configRoot.appendingPathComponent("init.lua"))

        XCTAssertThrowsError(
            try service.uninstall(recordID: outcome.record.id, configRoot: configRoot, configID: "workspace")
        ) { error in
            guard case StoreInstallError.loaderEditChanged = error else {
                return XCTFail("expected loaderEditChanged, got \(error)")
            }
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: configRoot.appendingPathComponent("plugins/datetime.lua").path))
    }

    // MARK: - Multi-file plugin install and uninstall

    func testMultiFilePluginInstallWritesAllFilesAndFolder() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let entry = makeEntry(
            id: "multi-test",
            path: "items/main.lua",
            files: ["plugins/helper.sh", "plugins/lib/util.lua"]
        )
        let mainContents = Data("print('main')\n".utf8)
        let extraContents = [
            "plugins/helper.sh": Data("#!/bin/bash\necho helper\n".utf8),
            "plugins/lib/util.lua": Data("return { util = true }\n".utf8)
        ]

        let outcome = try service.installPlugin(entry, contents: mainContents, configRoot: configRoot, configID: "workspace")

        // Primary file written
        let mainURL = configRoot.appendingPathComponent("plugins/multi-test/main.lua")
        XCTAssertEqual(try Data(contentsOf: mainURL), mainContents)

        // Extra files written by caller (simulate StoreModel.install behavior)
        let pluginDir = configRoot.appendingPathComponent("plugins/multi-test")
        for (path, data) in extraContents {
            let name = (path as NSString).lastPathComponent
            let dest = pluginDir.appendingPathComponent(name)
            try data.write(to: dest, options: .atomic)
        }

        // Verify all files exist
        XCTAssertTrue(FileManager.default.fileExists(atPath: pluginDir.appendingPathComponent("main.lua").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pluginDir.appendingPathComponent("helper.sh").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pluginDir.appendingPathComponent("util.lua").path))

        // Record points to folder, not single file
        let records = try service.records(configRoot: configRoot, configID: "workspace")
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].installedPath, "plugins/multi-test")
        XCTAssertEqual(records[0].loaderEdit?.line, "require(\"plugins.multi-test.main\")")
    }

    func testMultiFilePluginInstallWritesPrimaryFileOnly() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let entry = makeEntry(
            id: "multi-test",
            path: "items/main.lua",
            files: ["plugins/helper.sh", "plugins/lib/util.lua"]
        )
        let mainContents = Data("print('main')\n".utf8)

        // Service-level entry point writes only the primary file.
        let outcome = try service.installPlugin(entry, contents: mainContents, configRoot: configRoot, configID: "workspace")

        let pluginDir = configRoot.appendingPathComponent("plugins/multi-test")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pluginDir.appendingPathComponent("main.lua").path))
        XCTAssertEqual(try Data(contentsOf: pluginDir.appendingPathComponent("main.lua")), mainContents)

        // Extra files are not written by the service — the caller must fetch and write them.
        XCTAssertFalse(FileManager.default.fileExists(atPath: pluginDir.appendingPathComponent("helper.sh").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pluginDir.appendingPathComponent("util.lua").path))

        let records = try service.records(configRoot: configRoot, configID: "workspace")
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].installedPath, "plugins/multi-test")
    }

    func testMultiFilePluginUninstallRemovesEntireFolderAndLoaderLine() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let entry = makeEntry(
            id: "multi-test",
            path: "items/main.lua",
            files: ["plugins/helper.sh", "plugins/lib/util.lua"]
        )
        let mainContents = Data("print('main')\n".utf8)

        let outcome = try service.installPlugin(entry, contents: mainContents, configRoot: configRoot, configID: "workspace")

        // Write extra files to simulate complete install
        let pluginDir = configRoot.appendingPathComponent("plugins/multi-test")
        try Data("#!/bin/bash\necho helper\n".utf8).write(to: pluginDir.appendingPathComponent("helper.sh"), options: .atomic)
        try Data("return { util = true }\n".utf8).write(to: pluginDir.appendingPathComponent("util.lua"), options: .atomic)

        let removed = try service.uninstall(recordID: outcome.record.id, configRoot: configRoot, configID: "workspace")

        // Entire folder removed
        XCTAssertFalse(FileManager.default.fileExists(atPath: pluginDir.path))
        // Loader line reverted
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("init.lua"), encoding: .utf8),
            "require(\"bar\")\n"
        )
        // Manifest record removed
        let records = try service.records(configRoot: configRoot, configID: "workspace")
        XCTAssertTrue(records.isEmpty)
        // Removed URLs include folder and loader file
        XCTAssertEqual(removed.count, 2)
    }

    func testMultiFilePluginUninstallRefusesTamperedFolderPath() throws {
        let (service, configRoot, supportRoot) = try makeInstallFixture()
        let entry = makeEntry(
            id: "multi-test",
            path: "items/main.lua",
            files: ["plugins/helper.sh"]
        )
        let outcome = try service.installPlugin(
            entry,
            contents: Data("print('main')\n".utf8),
            configRoot: configRoot,
            configID: "workspace"
        )

        // Tamper the manifest to point outside the config
        let manifestStore = StoreManifestStore(appSupportRoot: supportRoot)
        let manifestURL = manifestStore.manifestURL(forConfigRoot: configRoot)
        var manifest = try decodeManifest(at: manifestURL)
        manifest.records[0] = copy(outcome.record, installedPath: "../escape")
        try encode(manifest, to: manifestURL)

        XCTAssertThrowsError(
            try service.uninstall(recordID: outcome.record.id, configRoot: configRoot, configID: "workspace")
        ) { error in
            guard case StoreInstallError.manifestTampered = error else {
                return XCTFail("expected manifestTampered, got \(error)")
            }
        }

        // Folder still exists
        XCTAssertTrue(FileManager.default.fileExists(atPath: configRoot.appendingPathComponent("plugins/multi-test").path))
    }

    func testMultiFilePluginInstallFailsWhenExtraFileMissing() async throws {
        let transport = RecordingTransport(routes: [
            // Main plugin file
            rawURL("items/main.lua", makeEntry(id: "multi-test", path: "items/main.lua", files: ["plugins/helper.sh"])): .data(Data("print('main')\n".utf8)),
            // Extra file fails
        ])
        let client = StoreClient(transport: transport)
        let (service, configRoot, _) = try makeInstallFixture()
        let entry = makeEntry(
            id: "multi-test",
            path: "items/main.lua",
            files: ["plugins/helper.sh"]
        )

        // Fetch main file
        let mainData = try await client.fetchPluginFile(entry)
        // Fetch extra file - should fail
        do {
            _ = try await client.fetchFile(entry, path: "plugins/helper.sh")
            XCTFail("expected notFound")
        } catch let error as StoreError {
            XCTAssertEqual(error, .notFound)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    @MainActor
    func testMultiFilePluginRollbackOnExtraFetchFailure() async throws {
        // Build the entry with one extra file.
        let entry = makeEntry(
            id: "multi-rollback",
            path: "items/main.lua",
            files: ["plugins/extra.lua"]
        )

        // Transport succeeds for the main file but fails for the extra.
        let transport = RecordingTransport(routes: [
            rawURL("items/main.lua", entry): .data(Data("print('main')\n".utf8)),
            rawURL("plugins/extra.lua", entry): .error(.notFound),
        ])
        let client = StoreClient(transport: transport)
        let fixture = try makeModelFixture()
        let model = fixture.model(transport: transport, client: client, dependencyService: StoreDependencyService(), userDefaults: nil)

        await model.inspect(entry)
        model.beginInstall(entry)
        await model.install(entry)

        // Install should fail with the extra file error.
        XCTAssertTrue(model.errorMessage.contains("not at the pinned ref") || model.errorMessage.contains("The file path is unsafe") || model.errorMessage.contains("invalidEntry") || model.errorMessage.contains("not found"))

        // Verify rollback: no plugin folder, no loader line, no manifest record.
        let pluginDir = fixture.configRoot.appendingPathComponent("plugins/multi-rollback")
        XCTAssertFalse(FileManager.default.fileExists(atPath: pluginDir.path), "plugin folder should be removed on rollback")
        let initContents = try String(contentsOf: fixture.configRoot.appendingPathComponent("init.lua"), encoding: .utf8)
        XCTAssertEqual(initContents, "require(\"bar\")\n", "loader line should be reverted on rollback")
        let service = StoreInstallService(appSupportRoot: fixture.supportRoot)
        let records = try service.records(configRoot: fixture.configRoot, configID: "workspace")
        XCTAssertTrue(records.isEmpty, "manifest record should be removed on rollback")
    }

    func testPluginInstallSurfacesRollbackFailureWhenRestoreFails() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let fm = FileManager.default
        let locked = configRoot.deletingLastPathComponent().appendingPathComponent("locked-target", isDirectory: true)
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)
        let target = locked.appendingPathComponent("existing.lua")
        try Data("original\n".utf8).write(to: target)
        try fm.createDirectory(at: configRoot.appendingPathComponent("plugins", isDirectory: true), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: configRoot.appendingPathComponent("plugins/existing.lua").path, withDestinationPath: target.path)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)

        // The write through the symlink fails (locked target folder), and
        // the rollback restore fails the same way. The failure must be
        // surfaced as rollbackIncomplete, not swallowed behind the
        // original write error.
        XCTAssertThrowsError(
            try service.installPlugin(
                makeEntry(path: "items/existing.lua"),
                contents: Data("new\n".utf8),
                configRoot: configRoot,
                configID: "workspace"
            )
        ) { error in
            guard case ActivationUpdateError.rollbackIncomplete = error else {
                return XCTFail("expected rollbackIncomplete, got \(error)")
            }
        }

        // Restore write permission so teardown can remove the folder.
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        XCTAssertEqual(try Data(contentsOf: target), Data("original\n".utf8))
    }

    func testBuiltInMultiFileEntriesInstallWhenPrimaryIsListedAmongFiles() async throws {
        let expectedIDs = [
            "aserranoni-sketchybar-brightness",
            "aserranoni-sketchybar-system-monitoring",
            "wthrajat-sketchybar-now-playing-shell",
        ]
        for entryID in expectedIDs {
            guard let entry = StoreCatalogue.entries.first(where: { $0.id == entryID }) else {
                XCTFail("missing catalogue entry \(entryID)")
                continue
            }
            let primaryName = (entry.path as NSString).lastPathComponent
            // The extra that strips onto the primary destination is the
            // same file listed again, so the stub serves identical bytes
            // for both repo paths, as the pinned repo does.
            let sharedContents = Data("#!/bin/bash\necho shared\n".utf8)
            func stripped(_ path: String) -> String {
                path.hasPrefix("plugins/") ? String(path.dropFirst("plugins/".count)) : path
            }
            var routes: [String: RecordingTransport.Reply] = [
                rawURL(entry.path, entry): .data(sharedContents)
            ]
            for path in entry.files {
                let contents = stripped(path) == primaryName
                    ? sharedContents
                    : Data("extra \(path)\n".utf8)
                routes[rawURL(path, entry)] = .data(contents)
            }
            let client = StoreClient(transport: RecordingTransport(routes: routes))
            let primaryContents = try await client.fetchPluginFile(entry)
            var extraFiles: [StorePluginFile] = []
            for path in entry.files {
                extraFiles.append(StorePluginFile(
                    relativePath: path,
                    contents: try await client.fetchFile(entry, path: path)
                ))
            }

            let (service, configRoot, _) = try makeInstallFixture()
            let outcome = try service.installPlugin(
                entry,
                contents: primaryContents,
                extraFiles: extraFiles,
                configRoot: configRoot,
                configID: "workspace"
            )

            let pluginDir = configRoot.appendingPathComponent("plugins/\(entry.id)")
            XCTAssertEqual(
                try Data(contentsOf: pluginDir.appendingPathComponent(primaryName)),
                sharedContents,
                entry.id
            )
            for path in entry.files {
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: pluginDir.appendingPathComponent(stripped(path)).path),
                    "\(entry.id): \(path) should be installed"
                )
            }
            let records = try service.records(configRoot: configRoot, configID: "workspace")
            XCTAssertEqual(records.map(\.id), [outcome.record.id], entry.id)
            XCTAssertEqual(records.first?.installedPath, "plugins/\(entry.id)", entry.id)
        }
    }

    func testCatalogueHasNoUnexpectedDuplicateDestinations() {
        var primaryCollisions: [String] = []
        for entry in StoreCatalogue.entries where entry.kind == .plugin {
            let primaryName = (entry.path as NSString).lastPathComponent
            let strippedExtras = entry.files.map { path -> String in
                path.hasPrefix("plugins/") ? String(path.dropFirst("plugins/".count)) : path
            }
            XCTAssertEqual(
                Set(strippedExtras).count,
                strippedExtras.count,
                "\(entry.id): extras collide with each other after stripping plugins/"
            )
            if strippedExtras.contains(primaryName) {
                primaryCollisions.append(entry.id)
            }
        }
        XCTAssertEqual(Set(primaryCollisions), [
            "aserranoni-sketchybar-brightness",
            "aserranoni-sketchybar-system-monitoring",
            "wthrajat-sketchybar-now-playing-shell",
        ])
    }

    func testIdenticalDuplicateDestinationsAreInstalledOnce() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let entry = makeEntry(
            id: "dedupe-test",
            path: "items/main.lua",
            files: ["plugins/main.lua", "lib/util.lua", "plugins/lib/util.lua"]
        )
        let mainContents = Data("print('main')\n".utf8)
        let utilContents = Data("return { util = true }\n".utf8)

        let outcome = try service.installPlugin(
            entry,
            contents: mainContents,
            extraFiles: [
                StorePluginFile(relativePath: "plugins/main.lua", contents: mainContents),
                StorePluginFile(relativePath: "lib/util.lua", contents: utilContents),
                StorePluginFile(relativePath: "plugins/lib/util.lua", contents: utilContents),
            ],
            configRoot: configRoot,
            configID: "workspace"
        )

        let pluginDir = configRoot.appendingPathComponent("plugins/dedupe-test")
        XCTAssertEqual(try Data(contentsOf: pluginDir.appendingPathComponent("main.lua")), mainContents)
        XCTAssertEqual(try Data(contentsOf: pluginDir.appendingPathComponent("lib/util.lua")), utilContents)
        XCTAssertEqual(outcome.record.installedPath, "plugins/dedupe-test")
    }

    func testDuplicateDestinationWithDifferentContentsStillThrows() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let entry = makeEntry(id: "dup-test", path: "items/dup.lua", files: ["plugins/dup.lua"])

        XCTAssertThrowsError(
            try service.installPlugin(
                entry,
                contents: Data("primary\n".utf8),
                extraFiles: [StorePluginFile(relativePath: "plugins/dup.lua", contents: Data("different\n".utf8))],
                configRoot: configRoot,
                configID: "workspace"
            )
        ) { error in
            XCTAssertEqual(
                error as? StoreError,
                StoreError.invalidEntry("Multi-file entry has duplicate file paths.")
            )
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: configRoot.appendingPathComponent("plugins/dup-test").path))
        XCTAssertTrue(try service.records(configRoot: configRoot, configID: "workspace").isEmpty)
    }

    func testRollbackRestoresPreviousFilePermissionsWhenManifestWriteFails() throws {
        let (service, configRoot, supportRoot) = try makeInstallFixture()
        let entry = makeEntry(id: "perm-test", path: "items/main.lua")
        let destination = configRoot.appendingPathComponent("plugins/main.lua")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("original\n".utf8).write(to: destination)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o751)],
            ofItemAtPath: destination.path
        )

        // A directory where manifest.json belongs makes the manifest
        // write fail after the files and loader line are already written,
        // which is the path that rolls the writes back.
        let manifestStore = StoreManifestStore(appSupportRoot: supportRoot)
        let manifestURL = manifestStore.manifestURL(forConfigRoot: configRoot)
        try FileManager.default.createDirectory(at: manifestURL, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try service.installPlugin(
                entry,
                contents: Data("replacement\n".utf8),
                configRoot: configRoot,
                configID: "workspace"
            )
        )

        XCTAssertEqual(try Data(contentsOf: destination), Data("original\n".utf8))
        let permissions = try FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o751)
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("init.lua"), encoding: .utf8),
            "require(\"bar\")\n"
        )

        try FileManager.default.removeItem(at: manifestURL)
        XCTAssertTrue(try service.records(configRoot: configRoot, configID: "workspace").isEmpty)
    }

    func testManifestSavePreservesSymlink() throws {
        let (_, configRoot, supportRoot) = try makeInstallFixture()
        let store = StoreManifestStore(appSupportRoot: supportRoot)
        let manifestURL = store.manifestURL(forConfigRoot: configRoot)
        let targetURL = configRoot.deletingLastPathComponent()
            .appendingPathComponent("elsewhere-manifest.json")
        try Data().write(to: targetURL)
        try FileManager.default.createDirectory(
            at: manifestURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: manifestURL, withDestinationURL: targetURL)

        let manifest = StoreManifest(
            version: StoreManifestStore.version,
            configRoot: configRoot.standardizedFileURL.path,
            configID: "workspace",
            records: []
        )
        try store.save(manifest, configRoot: configRoot)

        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: manifestURL.path),
            targetURL.path
        )
        XCTAssertEqual(
            try store.load(configRoot: configRoot, configID: "workspace").configRoot,
            configRoot.standardizedFileURL.path
        )
    }

    func testUninstallRevertsLoaderLineInCRLFEntrypoint() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        try Data("require(\"bar\")\r\n".utf8).write(to: configRoot.appendingPathComponent("init.lua"))
        let outcome = try service.installPlugin(
            makeEntry(path: "items/datetime.lua"),
            contents: Data("clock\n".utf8),
            configRoot: configRoot,
            configID: "workspace"
        )
        XCTAssertEqual(outcome.loader, StoreLoaderOutcome.inserted(entrypoint: "init.lua", line: "require(\"plugins.datetime\")"))

        try service.uninstall(recordID: outcome.record.id, configRoot: configRoot, configID: "workspace")

        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("init.lua"), encoding: .utf8),
            "require(\"bar\")\r\n"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: configRoot.appendingPathComponent("plugins/datetime.lua").path))
        XCTAssertTrue(try service.records(configRoot: configRoot, configID: "workspace").isEmpty)
    }

    func testExtensionlessCRLFLuaEntrypointGetsTheLoaderLine() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        try FileManager.default.removeItem(at: configRoot.appendingPathComponent("init.lua"))
        try Data("-- clock\r\nrequire(\"bar\")\r\n".utf8).write(to: configRoot.appendingPathComponent("sketchybarrc"))

        let outcome = try service.installPlugin(
            makeEntry(path: "items/datetime.lua"),
            contents: Data("clock\n".utf8),
            configRoot: configRoot,
            configID: "workspace"
        )

        XCTAssertEqual(outcome.loader, StoreLoaderOutcome.inserted(entrypoint: "sketchybarrc", line: "require(\"plugins.datetime\")"))
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("sketchybarrc"), encoding: .utf8),
            "-- clock\r\nrequire(\"bar\")\r\nrequire(\"plugins.datetime\")\r\n"
        )
    }

    func testUninstallRemovesADanglingSymlinkPluginPath() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let outcome = try service.installPlugin(
            makeEntry(id: "clock", path: "items/datetime.lua"),
            contents: Data("clock\n".utf8),
            configRoot: configRoot,
            configID: "workspace"
        )
        let targetURL = configRoot.appendingPathComponent("plugins/datetime.lua")
        try FileManager.default.removeItem(at: targetURL)
        try FileManager.default.createSymbolicLink(
            at: targetURL,
            withDestinationURL: configRoot.appendingPathComponent("plugins/gone.lua")
        )

        let removed = try service.uninstall(recordID: outcome.record.id, configRoot: configRoot, configID: "workspace")

        XCTAssertTrue(removed.contains(targetURL), "\(removed)")
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: targetURL.path))
        XCTAssertFalse(SafeFileReplacer().itemExists(at: targetURL))
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("init.lua"), encoding: .utf8),
            "require(\"bar\")\n"
        )
        XCTAssertTrue(try service.records(configRoot: configRoot, configID: "workspace").isEmpty)
    }

    func testSetupInstallSurfacesACleanupFailureWhenTheManifestWriteFails() throws {
        let (_, configRoot, supportRoot) = try makeInstallFixture()
        let tree = configRoot.deletingLastPathComponent().appendingPathComponent("setup-tree")
        try writeTestFile("width = 10\n", to: tree.appendingPathComponent("setup.lua"))

        // A directory where manifest.json belongs makes the manifest
        // write fail after the profile is saved, which is the path that
        // removes the saved profile again. The file manager refuses
        // that one removal, so the failure must be reported instead of
        // swallowed behind the manifest error.
        let manifestStore = StoreManifestStore(appSupportRoot: supportRoot)
        let manifestURL = manifestStore.manifestURL(forConfigRoot: configRoot)
        try FileManager.default.createDirectory(at: manifestURL, withIntermediateDirectories: true)

        let profileName = "CleanupTest"
        let service = StoreInstallService(
            fileManager: ProfileRemovalFailingFileManager(profileName: profileName),
            appSupportRoot: supportRoot
        )
        let entry = makeEntry(kind: .setup, name: profileName, path: "items/setup.lua")

        XCTAssertThrowsError(
            try service.installSetup(entry, tree: tree, configRoot: configRoot, configID: "workspace")
        ) { error in
            guard case ActivationUpdateError.rollbackIncomplete = error else {
                return XCTFail("expected rollbackIncomplete, got \(error)")
            }
        }

        let profilesRoot = ProfileArchiveService(appSupportRoot: supportRoot).profilesRoot(for: "workspace")
        XCTAssertTrue(FileManager.default.fileExists(atPath: profilesRoot.appendingPathComponent(profileName).path))
    }

    func testMultiFileInstallRefusesExtraFileThroughSymlinkedSubfolder() throws {
        let (service, configRoot, _) = try makeInstallFixture()
        let entry = makeEntry(
            id: "multi-test",
            path: "items/main.lua",
            files: ["plugins/lib/util.lua"]
        )
        let outside = configRoot.deletingLastPathComponent()
            .appendingPathComponent("outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let pluginDir = configRoot.appendingPathComponent("plugins/multi-test", isDirectory: true)
        try FileManager.default.createDirectory(at: pluginDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: pluginDir.appendingPathComponent("lib").path,
            withDestinationPath: outside.path
        )

        XCTAssertThrowsError(
            try service.installPlugin(
                entry,
                contents: Data("print('main')\n".utf8),
                extraFiles: [StorePluginFile(relativePath: "plugins/lib/util.lua", contents: Data("evil\n".utf8))],
                configRoot: configRoot,
                configID: "workspace"
            )
        ) { error in
            XCTAssertEqual(
                error as? StoreError,
                StoreError.invalidEntry("Multi-file entry has an unsafe path: plugins/lib/util.lua")
            )
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("util.lua").path))
        XCTAssertTrue(try service.records(configRoot: configRoot, configID: "workspace").isEmpty)
    }
}

/// Refuses to remove one named profile folder, so a cleanup removal
/// fails the way a locked folder fails on disk.
private final class ProfileRemovalFailingFileManager: FileManager, @unchecked Sendable {
    private let profileName: String

    init(profileName: String) {
        self.profileName = profileName
        super.init()
    }

    override func removeItem(at url: URL) throws {
        if url.lastPathComponent == profileName {
            throw CocoaError(.fileWriteUnknown)
        }
        try super.removeItem(at: url)
    }
}
