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

    // MARK: - Client

    func testPluginFetchUsesThePinnedRawURL() async throws {
        let entry = makeEntry(repository: "owner/repo", path: "items/clock.lua", ref: "v1.0.0")
        let transport = URLCheckingTransport(
            expected: "https://raw.githubusercontent.com/owner/repo/v1.0.0/items/clock.lua",
            payload: Data("print(1)\n".utf8)
        )

        let data = try await StoreClient(transport: transport).fetchPluginFile(entry)

        XCTAssertEqual(data, Data("print(1)\n".utf8))
    }

    func testMissingLicenceRefusesBeforeAnyFetch() async {
        let transport = FailingTransport()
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
        let transport = StubTransport(payload: Data(repeating: 0, count: 8))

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
        let client = StoreClient(transport: StubTransport())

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

        XCTAssertThrowsError(try StoreClient(transport: StubTransport()).extractArchive(data, treePath: "")) { error in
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
        XCTAssertThrowsError(try StoreClient(transport: StubTransport()).extractArchive(data, treePath: "")) { error in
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

        XCTAssertThrowsError(try StoreClient(transport: StubTransport()).extractArchive(data, treePath: "")) { error in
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
            try StoreClient(transport: StubTransport(), fileLimit: 2).extractArchive(data, treePath: "")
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
        let record = makeRecord(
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

    private struct StubTransport: StoreTransport {
        var payload = Data()
        var failure: StoreError?

        func fetch(_ url: URL, limit: Int) async throws -> Data {
            if let failure { throw failure }
            return payload
        }
    }

    private struct FailingTransport: StoreTransport {
        func fetch(_ url: URL, limit: Int) async throws -> Data {
            throw StoreError.offline("the test must not fetch")
        }
    }

    private struct URLCheckingTransport: StoreTransport {
        let expected: String
        let payload: Data

        func fetch(_ url: URL, limit: Int) async throws -> Data {
            guard url.absoluteString == expected else {
                throw StoreError.invalidEntry("unexpected URL \(url.absoluteString)")
            }
            return payload
        }
    }

    private func makeRecord(
        installedPath: String,
        loaderEdit: StoreLoaderEdit?,
        installedAt: Date
    ) -> StoreInstallRecord {
        StoreInstallRecord(
            id: UUID(),
            entryID: "test-entry",
            kind: .plugin,
            name: "Test",
            author: "author",
            licence: .mit,
            licenceURL: "https://github.com/owner/repo/blob/v1.0.0/LICENSE",
            location: .configFile,
            installedPath: installedPath,
            loaderEdit: loaderEdit,
            installedAt: installedAt
        )
    }
}
