import Foundation
@testable import SketchyBarStudio
import XCTest

final class StoreSetupTests: XCTestCase {
    // MARK: - Setup install and uninstall

    func testSetupInstallCreatesANewProfileAndLeavesTheConfigAlone() throws {
        let (service, configRoot, supportRoot) = try makeInstallFixture()
        let tree = try makeSetupTree()
        let entry = makeEntry(kind: .setup, name: "Islands", path: "", ref: "v1.0.0")

        let first = try service.installSetup(entry, tree: tree, configRoot: configRoot, configID: "workspace")
        let second = try service.installSetup(entry, tree: tree, configRoot: configRoot, configID: "workspace")

        XCTAssertNil(first.loader)
        XCTAssertNotEqual(first.installedURL, second.installedURL)
        XCTAssertEqual(first.installedURL.deletingLastPathComponent().lastPathComponent, "workspace")
        XCTAssertEqual(
            try String(contentsOf: first.installedURL.appendingPathComponent("bar.lua"), encoding: .utf8),
            "bar = true\n"
        )
        XCTAssertEqual(
            try String(contentsOf: configRoot.appendingPathComponent("init.lua"), encoding: .utf8),
            "require(\"bar\")\n"
        )
        XCTAssertEqual(try service.records(configRoot: configRoot, configID: "workspace").count, 2)

        let removed = try service.uninstall(recordID: first.record.id, configRoot: configRoot, configID: "workspace")

        XCTAssertEqual(removed, [first.installedURL.standardizedFileURL])
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.installedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.installedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: supportRoot.appendingPathComponent("Profiles").path))
    }

    func testUninstallRefusesATamperedProfilePath() throws {
        let (service, configRoot, supportRoot) = try makeInstallFixture()
        let tree = try makeSetupTree()
        let outside = configRoot.deletingLastPathComponent().appendingPathComponent("outside-profile")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("keep\n".utf8).write(to: outside.appendingPathComponent("keep.txt"))

        let outcome = try service.installSetup(
            makeEntry(kind: .setup, name: "Islands", path: "", ref: "v1.0.0"),
            tree: tree,
            configRoot: configRoot,
            configID: "workspace"
        )

        let manifestStore = StoreManifestStore(appSupportRoot: supportRoot)
        let manifestURL = manifestStore.manifestURL(forConfigRoot: configRoot)
        var manifest = try decodeManifest(at: manifestURL)
        manifest.records[0] = copy(outcome.record, installedPath: outside.path)
        try encode(manifest, to: manifestURL)

        XCTAssertThrowsError(
            try service.uninstall(recordID: outcome.record.id, configRoot: configRoot, configID: "workspace")
        ) { error in
            guard case StoreInstallError.manifestTampered = error else {
                return XCTFail("expected manifestTampered, got \(error)")
            }
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.appendingPathComponent("keep.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.installedURL.path))
    }

    // MARK: - README

    func testReadmeResolutionPrefersEntryDirectoryThenRoot() async throws {
        let entry = makeEntry(kind: .setup, path: "sub", ref: "v1.0.0")
        let transport = RecordingTransport(routes: [
            rawURL("readme.md", entry): .data(Data("# Readme\n".utf8))
        ])

        let result = try XCTUnwrapLoaded(
            await StoreClient(transport: transport).readme(for: entry)
        )

        XCTAssertTrue(result.text.hasPrefix("# Readme"))
        XCTAssertEqual(
            transport.requestedURLs(),
            [rawURL("sub/README.md", entry), rawURL("README.md", entry), rawURL("readme.md", entry)]
        )
    }

    func testReadmeResolutionFallsBackToExtensionlessREADME() async throws {
        let entry = makeEntry(path: "items/datetime.lua")
        let transport = RecordingTransport(routes: [
            rawURL("README", entry): .data(Data("plain\n".utf8))
        ])

        let loaded = try XCTUnwrapLoaded(await StoreClient(transport: transport).readme(for: entry))

        XCTAssertEqual(loaded.text, "plain\n")
        XCTAssertEqual(loaded.url.absoluteString, rawURL("README", entry))
        XCTAssertEqual(transport.requestedURLs().count, 4)
    }

    func testReadmeSizeCapIsEnforced() async {
        let entry = makeEntry()
        let oversized = Data(repeating: 0x41, count: StoreClient.maxReadmeBytes + 1)
        let transport = RecordingTransport(routes: [
            rawURL("items/README.md", entry): .data(oversized)
        ])

        let result = await StoreClient(transport: transport).readme(for: entry)

        XCTAssertEqual(result, .unavailable(url: rawURL("items/README.md", entry)))
    }

    func testReadmeFailureYieldsUnavailableWithSourceURL() async {
        let entry = makeEntry()
        let transport = RecordingTransport()

        let result = await StoreClient(transport: transport).readme(for: entry)

        guard case .unavailable(let url) = result else {
            return XCTFail("expected unavailable, got \(result)")
        }
        XCTAssertTrue(url.hasPrefix(rawURL("", entry)))
        XCTAssertTrue(url.hasSuffix("/README"))
    }

    func testReadmeIsCachedPerEntryAndRef() async {
        let entry = makeEntry()
        let transport = RecordingTransport(routes: [
            rawURL("items/README.md", entry): .data(Data("# Cached\n".utf8))
        ])
        let client = StoreClient(transport: transport)

        _ = await client.readme(for: entry)
        _ = await client.readme(for: entry)
        XCTAssertEqual(transport.count(rawURL("items/README.md", entry)), 1)

        let otherRef = makeEntry(ref: "v2.0.0")
        _ = await client.readme(for: otherRef)
        XCTAssertEqual(transport.count(rawURL("items/README.md", otherRef)), 1)
        XCTAssertEqual(transport.count(rawURL("items/README.md", entry)), 1)
    }

    func testMarkdownParseFailureFallsBackToPlainText() {
        struct BrokenMarkdown: Error {}

        let result = StoreMarkdown.rendered("# Title") { _ in
            throw BrokenMarkdown()
        }

        XCTAssertEqual(String(result.characters), "# Title")
    }

    // MARK: - Setup staging

    @MainActor
    func testSetupStagingIsReusedOnInstall() async throws {
        let fixture = try makeModelFixture()
        let entry = makeEntry(kind: .setup, name: "Islands", path: "", ref: "v1.0.0")
        let transport = RecordingTransport(routes: [
            rawURL("README.md", entry): .data(Data("# Islands\n".utf8)),
            entry.archiveURLString: .data(try tarData(
                in: fixture.root,
                files: ["pkg/bar.lua": "bar\n"],
                members: ["pkg"]
            ))
        ])
        let model = fixture.model(transport: transport, client: nil, dependencyService: nil, userDefaults: nil)
        model.selectedID = entry.id

        await model.inspect(entry)

        guard case .staged(let files, let total) = model.setup else {
            return XCTFail("expected a staged tree, got \(model.setup)")
        }
        XCTAssertEqual(files.map(\.path), ["bar.lua"])
        XCTAssertEqual(total, Int64("bar\n".utf8.count))
        let stagingRoot = try XCTUnwrap(model.stagedTree).workingDirectory

        await model.install(entry)

        XCTAssertEqual(transport.count(entry.archiveURLString), 1)
        XCTAssertNil(model.stagedTree)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagingRoot.path))
        XCTAssertEqual(model.records.count, 1)
    }

    @MainActor
    func testStagingIsDiscardedWhenSelectionChanges() async throws {
        let fixture = try makeModelFixture()
        let entry = makeEntry(kind: .setup, name: "Islands", path: "", ref: "v1.0.0")
        let transport = RecordingTransport(routes: [
            entry.archiveURLString: .data(try tarData(
                in: fixture.root,
                files: ["pkg/bar.lua": "bar\n"],
                members: ["pkg"]
            ))
        ])
        let model = fixture.model(transport: transport, client: nil, dependencyService: nil, userDefaults: nil)
        model.selectedID = entry.id

        await model.inspect(entry)
        let stagingRoot = try XCTUnwrap(model.stagedTree).workingDirectory

        model.selectedID = StoreCatalogue.entries.first { $0.kind == .plugin }?.id
        model.loadSelectedPreview()

        XCTAssertFalse(FileManager.default.fileExists(atPath: stagingRoot.path))
        XCTAssertNil(model.stagedTree)
        XCTAssertEqual(model.setup, .idle)
    }

    @MainActor
    func testOversizedArchiveIsRefusedAtStaging() async throws {
        let fixture = try makeModelFixture()
        let entry = makeEntry(kind: .setup, name: "Islands", path: "", ref: "v1.0.0")
        let transport = RecordingTransport(routes: [
            entry.archiveURLString: .data(Data(repeating: 0, count: 128))
        ])
        let model = fixture.model(
            transport: transport,
            client: StoreClient(transport: transport, downloadLimit: 32),
            dependencyService: nil,
            userDefaults: nil
        )
        model.selectedID = entry.id

        await model.inspect(entry)

        guard case .failed(let message) = model.setup else {
            return XCTFail("expected a refusal, got \(model.setup)")
        }
        XCTAssertTrue(message.contains("20 MB"), message)
        XCTAssertNil(model.stagedTree)
    }

    // MARK: - Helpers

    private func XCTUnwrapLoaded(
        _ result: StoreReadmeResult,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> StoreReadme {
        guard case .loaded(let readme) = result else {
            XCTFail("expected a loaded README, got \(result)", file: file, line: line)
            throw StoreError.notFound
        }
        return readme
    }

    private func makeSetupTree() throws -> URL {
        let root = try makeStoreTestRoot()
        let tree = root.appendingPathComponent("tree")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        try Data("bar = true\n".utf8).write(to: tree.appendingPathComponent("bar.lua"))
        try Data("colors = {}\n".utf8).write(to: tree.appendingPathComponent("colors.lua"))
        return tree
    }
}
