import Foundation
@testable import SketchyBarStudio
import XCTest

final class StoreTests: XCTestCase {
    // MARK: - Catalogue

    func testCatalogueEntriesAreVerifiedAndPinned() {
        let entries = StoreCatalogue.entries
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count, "entry ids must be unique")

        for entry in entries {
            XCTAssertTrue(entry.repositoryIsWellFormed, "\(entry.id): repository is not owner/repo")
            XCTAssertTrue(entry.hasPinnedRef, "\(entry.id): ref must be a tag or commit")
            XCTAssertTrue(entry.hasSafePath, "\(entry.id): path must be relative and free of ..")
            XCTAssertEqual(entry.licenceURL.hasPrefix("https://"), true, "\(entry.id): licence link")
            XCTAssertTrue(entry.licenceURL.contains(entry.repository), "\(entry.id): licence link must point at its repository")
            XCTAssertNotNil(entry.licence, "\(entry.id): a licence must be verified")
            if let licence = entry.licence {
                XCTAssertTrue(StoreLicence.permissive.contains(licence), "\(entry.id): \(licence.rawValue) is not permissive")
            }
            XCTAssertTrue(entry.isInstallable, "\(entry.id): listed entries must be installable")
        }
    }

    func testRawAndArchiveURLConstruction() {
        let entry = makeEntry(repository: "owner/repo", path: "items/clock.lua", ref: "v1.0.0")

        XCTAssertEqual(entry.rawFileURLString, "https://raw.githubusercontent.com/owner/repo/v1.0.0/items/clock.lua")
        XCTAssertEqual(entry.archiveURLString, "https://codeload.github.com/owner/repo/tar.gz/v1.0.0")
    }

    func testBranchRefAndUnsafePathAreNotInstallable() {
        XCTAssertFalse(makeEntry(ref: "main").hasPinnedRef)
        XCTAssertFalse(makeEntry(ref: "master").isInstallable)
        XCTAssertTrue(makeEntry(ref: "a1b2c3d").isInstallable)
        XCTAssertFalse(makeEntry(path: "/etc/passwd").hasSafePath)
        XCTAssertFalse(makeEntry(path: "../escape.lua").hasSafePath)
        XCTAssertTrue(makeEntry(kind: .setup, path: "").isInstallable)
    }

    func testSafeRelativePathCanonicalVerdicts() {
        // One canonical verdict per input. Dots inside a name, dot
        // components, and empty components cannot escape a root and are
        // collapsed by standardization; traversal, absolute paths,
        // backslashes, and NUL are unsafe.
        XCTAssertTrue(ConfigPath.isSafeRelativePath("items/clock.lua"))
        XCTAssertTrue(ConfigPath.isSafeRelativePath("a..b.lua"))
        XCTAssertTrue(ConfigPath.isSafeRelativePath("./a"))
        XCTAssertTrue(ConfigPath.isSafeRelativePath("a//b"))
        XCTAssertTrue(ConfigPath.isSafeRelativePath("a/"))
        XCTAssertFalse(ConfigPath.isSafeRelativePath(""))
        XCTAssertTrue(ConfigPath.isSafeRelativePath("", allowEmpty: true))
        XCTAssertFalse(ConfigPath.isSafeRelativePath("/etc/passwd"))
        XCTAssertFalse(ConfigPath.isSafeRelativePath(".."))
        XCTAssertFalse(ConfigPath.isSafeRelativePath("../escape.lua"))
        XCTAssertFalse(ConfigPath.isSafeRelativePath("a/../b"))
        XCTAssertFalse(ConfigPath.isSafeRelativePath("a\\b.lua"))
        XCTAssertFalse(ConfigPath.isSafeRelativePath("a\0b.lua"))

        // Catalogue and archive callers delegate to the same verdict.
        XCTAssertTrue(makeEntry(path: "a..b.lua").hasSafePath)
        XCTAssertTrue(makeEntry(path: "").hasSafePath)
        XCTAssertFalse(makeEntry(path: "a\\b.lua").hasSafePath)
        XCTAssertTrue(StoreClient.isSafeArchivePath("a..b"))
        XCTAssertTrue(StoreClient.isSafeArchivePath("pkg/"))
        XCTAssertTrue(StoreClient.isSafeArchivePath("./pkg/a.txt"))
        XCTAssertFalse(StoreClient.isSafeArchivePath("pkg/../escape"))
        XCTAssertFalse(StoreClient.isSafeArchivePath(""))
        XCTAssertFalse(StoreClient.isSafeArchivePath("a\\b"))
    }

    func testFetchFileUsesCanonicalSafePathVerdict() async throws {
        let entry = makeEntry(path: "items/clock.lua")
        let transport = RecordingTransport(routes: [
            rawURL("items/a..b.lua", entry): .data(Data("x\n".utf8))
        ])
        let client = StoreClient(transport: transport)

        // a..b is a legitimate name: only a whole .. component traverses.
        // The old substring check rejected it; the canonical check allows it.
        let fetched = try await client.fetchFile(entry, path: "items/a..b.lua")
        XCTAssertEqual(fetched, Data("x\n".utf8))

        for unsafe in ["../escape.lua", "a/../b.lua", "a\\b.lua", "/abs.lua", ""] {
            do {
                _ = try await client.fetchFile(entry, path: unsafe)
                XCTFail("expected invalidEntry for \(unsafe)")
            } catch let error as StoreError {
                XCTAssertEqual(error, .invalidEntry("The file path is unsafe."), "\(unsafe)")
            } catch {
                XCTFail("unexpected error: \(error)")
            }
        }
    }

    // MARK: - Client

    func testPluginFetchUsesThePinnedRawURL() async throws {
        let entry = makeEntry(repository: "owner/repo", path: "items/clock.lua", ref: "v1.0.0")
        let transport = RecordingTransport(routes: [
            "https://raw.githubusercontent.com/owner/repo/v1.0.0/items/clock.lua": .data(Data("print(1)\n".utf8))
        ])

        let data = try await StoreClient(transport: transport).fetchPluginFile(entry)

        XCTAssertEqual(data, Data("print(1)\n".utf8))
    }

    func testMissingLicenceRefusesBeforeAnyFetch() async {
        let transport = RecordingTransport(fallback: .error(.offline("the test must not fetch")))
        let service = StoreClient(transport: transport)

        do {
            _ = try await service.fetchPluginFile(makeEntry(licence: nil))
            XCTFail("expected licenceMissing")
        } catch let error as StoreError {
            XCTAssertEqual(error, .licenceMissing)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testDownloadLimitIsEnforced() async {
        let transport = RecordingTransport(fallback: .data(Data(repeating: 0, count: 8)))

        do {
            _ = try await StoreClient(transport: transport, downloadLimit: 4)
                .fetchPluginFile(makeEntry())
            XCTFail("expected tooLarge")
        } catch let error as StoreError {
            XCTAssertEqual(error, .tooLarge)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testArchiveExtractionTakesOnlyTheRequestedSubtree() throws {
        let root = try makeStoreTestRoot()
        let data = try tarData(
            in: root,
            files: [
                "pkg/a.txt": "a\n",
                "pkg/sub/b.txt": "b\n"
            ],
            members: ["pkg"]
        )
        let client = StoreClient(transport: RecordingTransport())

        let tree = try client.extractArchive(data, treePath: "pkg/sub")
        defer { tree.remove() }

        XCTAssertEqual(tree.contents.lastPathComponent, "sub")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: tree.contents.path),
            ["b.txt"]
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: tree.contents.appendingPathComponent("a.txt").path))
    }

    func testArchiveRejectsParentTraversalMember() throws {
        let root = try makeStoreTestRoot()
        let data = try tarData(
            in: root,
            files: ["pkg/a.txt": "a\n"],
            members: ["pkg/a.txt"],
            transform: ",^pkg/,../,"
        )

        XCTAssertThrowsError(try StoreClient(transport: RecordingTransport()).extractArchive(data, treePath: "")) { error in
            guard case StoreError.unsafeArchive = error else {
                return XCTFail("expected unsafeArchive, got \(error)")
            }
        }
    }

    func testArchiveRejectsAbsoluteMember() throws {
        let root = try makeStoreTestRoot()
        let data = try tarData(
            in: root,
            files: ["pkg/a.txt": "a\n"],
            members: ["pkg/a.txt"],
            transform: ",^pkg/,/abs/,",
            preserveAbsolute: true
        )

        XCTAssertFalse(StoreClient.isSafeArchivePath("/abs/a.txt"))
        XCTAssertThrowsError(try StoreClient(transport: RecordingTransport()).extractArchive(data, treePath: "")) { error in
            guard case StoreError.unsafeArchive = error else {
                return XCTFail("expected unsafeArchive, got \(error)")
            }
        }
    }

    func testArchiveRejectsSymlinkMember() throws {
        let root = try makeStoreTestRoot()
        let data = try tarData(
            in: root,
            files: ["pkg/a.txt": "a\n"],
            links: ["pkg/link": "a.txt"],
            members: ["pkg"]
        )

        XCTAssertThrowsError(try StoreClient(transport: RecordingTransport()).extractArchive(data, treePath: "")) { error in
            guard case StoreError.unsafeArchive = error else {
                return XCTFail("expected unsafeArchive, got \(error)")
            }
        }
    }

    func testArchiveFileCountLimitIsEnforced() throws {
        let root = try makeStoreTestRoot()
        let data = try tarData(
            in: root,
            files: [
                "pkg/a.txt": "a\n",
                "pkg/b.txt": "b\n",
                "pkg/c.txt": "c\n"
            ],
            members: ["pkg"]
        )

        XCTAssertThrowsError(
            try StoreClient(transport: RecordingTransport(), fileLimit: 2).extractArchive(data, treePath: "")
        ) { error in
            XCTAssertEqual(error as? StoreError, .tooManyFiles)
        }
    }

    // MARK: - Manifest

    func testManifestRoundTripKeepsEveryRecordedField() throws {
        let root = try makeStoreTestRoot()
        let configRoot = root.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        let store = StoreManifestStore(appSupportRoot: root.appendingPathComponent("support"))
        let record = copy(
            baseRecord,
            installedPath: "plugins/datetime.lua",
            loaderEdit: StoreLoaderEdit(entrypointPath: "init.lua", line: "require(\"plugins.datetime\")"),
            installedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        try store.append(record, configRoot: configRoot, configID: "workspace")
        let loaded = try store.load(configRoot: configRoot, configID: "workspace")

        XCTAssertEqual(loaded.records, [record])
        XCTAssertEqual(loaded.configID, "workspace")
        XCTAssertEqual(loaded.configRoot, configRoot.standardizedFileURL.path)

        let otherRoot = root.appendingPathComponent("other")
        XCTAssertNotEqual(store.manifestURL(forConfigRoot: configRoot), store.manifestURL(forConfigRoot: otherRoot))
    }

    // MARK: - Helpers

    /// The record the manifest test copies and varies: copy() replaces
    /// installedPath, loaderEdit and installedAt.
    private var baseRecord: StoreInstallRecord {
        StoreInstallRecord(
            id: UUID(),
            entryID: "test-entry",
            kind: .plugin,
            name: "Test",
            author: "author",
            licence: .mit,
            licenceURL: "https://github.com/owner/repo/blob/v1.0.0/LICENSE",
            location: .configFile,
            installedPath: "",
            loaderEdit: nil,
            installedAt: Date(timeIntervalSince1970: 0)
        )
    }
}
