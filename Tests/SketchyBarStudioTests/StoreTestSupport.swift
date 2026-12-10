import Foundation
@testable import SketchyBarStudio
import XCTest

// Shared helpers of the store tests.

/// A store of the test, with the folders it writes to.
struct ModelFixture {
    let root: URL
    let configRoot: URL
    let supportRoot: URL
    @MainActor let makeModel: (RecordingTransport, StoreClient?, StoreDependencyService?, UserDefaults?) -> StoreModel

    @MainActor
    func model(
        transport: RecordingTransport,
        client: StoreClient? = nil,
        dependencyService: StoreDependencyService? = nil,
        userDefaults: UserDefaults? = nil
    ) -> StoreModel {
        makeModel(transport, client, dependencyService, userDefaults)
    }
}

/// The transport of the store tests: it answers the routes of the test
/// and remembers what it was asked for.
final class RecordingTransport: StoreTransport, @unchecked Sendable {
    enum Reply {
        case data(Data)
        case error(StoreError)
    }

    private let lock = NSLock()
    private let routes: [String: Reply]
    private let fallback: Reply
    private var calls: [String: Int] = [:]
    private var order: [String] = []

    init(routes: [String: Reply] = [:], fallback: Reply = .error(.notFound)) {
        self.routes = routes
        self.fallback = fallback
    }

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        switch record(url) {
        case .data(let data):
            return data
        case .error(let error):
            throw error
        }
    }

    private func record(_ url: URL) -> Reply {
        lock.lock()
        defer { lock.unlock() }
        let key = url.absoluteString
        calls[key, default: 0] += 1
        order.append(key)
        return routes[key] ?? fallback
    }

    func count(_ url: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return calls[url] ?? 0
    }

    func requestedURLs() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return order
    }
}

extension XCTestCase {
    /// A model on a config of the test.
    @MainActor
    func makeModelFixture() throws -> ModelFixture {
        let root = try makeStoreTestRoot()
        let configRoot = root.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        try Data("require(\"bar\")\n".utf8).write(to: configRoot.appendingPathComponent("init.lua"))
        let supportRoot = root.appendingPathComponent("support")
        return ModelFixture(root: root, configRoot: configRoot, supportRoot: supportRoot) { transport, client, dependencyService, userDefaults in
            StoreModel(
                configRoot: configRoot,
                configID: "workspace",
                appSupportRoot: supportRoot,
                client: client ?? StoreClient(transport: transport),
                dependencyService: dependencyService ?? StoreDependencyService(),
                userDefaults: userDefaults ?? .standard
            )
        }
    }

    /// The raw URL of a path of an entry, at its pinned ref.
    func rawURL(_ path: String, _ entry: StoreEntry) -> String {
        "https://raw.githubusercontent.com/\(entry.repository)/\(entry.ref)/\(path)"
    }

    /// An entry of the test.
    func makeEntry(
        id: String = "test-entry",
        kind: StoreEntryKind = .plugin,
        name: String = "Test",
        repository: String = "owner/repo",
        path: String = "items/datetime.lua",
        files: [String] = [],
        ref: String = "v1.0.0",
        licence: StoreLicence? = .mit,
        dependencies: [StoreDependency] = []
    ) -> StoreEntry {
        StoreEntry(
            id: id,
            kind: kind,
            name: name,
            author: "author",
            repository: repository,
            path: path,
            files: files,
            ref: ref,
            licence: licence,
            licenceURL: licence == nil ? "" : "https://github.com/\(repository)/blob/\(ref)/LICENSE",
            summary: "summary",
            tags: [],
            dependencies: dependencies
        )
    }

    /// An install service on a config of the test.
    func makeInstallFixture() throws -> (StoreInstallService, URL, URL) {
        let root = try makeStoreTestRoot()
        let configRoot = root.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        try Data("require(\"bar\")\n".utf8).write(to: configRoot.appendingPathComponent("init.lua"))
        let supportRoot = root.appendingPathComponent("support")
        return (StoreInstallService(appSupportRoot: supportRoot), configRoot, supportRoot)
    }

    /// A folder of the test, removed when the test ends.
    ///
    /// It is not named `makeTestRoot` because other test files already
    /// declare their own private helper with that name.
    func makeStoreTestRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    func decodeManifest(at url: URL) throws -> StoreManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(StoreManifest.self, from: Data(contentsOf: url))
    }

    func encode(_ manifest: StoreManifest, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: url, options: .atomic)
    }

    func copy(_ record: StoreInstallRecord, installedPath: String) -> StoreInstallRecord {
        StoreInstallRecord(
            id: record.id,
            entryID: record.entryID,
            kind: record.kind,
            name: record.name,
            author: record.author,
            licence: record.licence,
            licenceURL: record.licenceURL,
            location: record.location,
            installedPath: installedPath,
            loaderEdit: record.loaderEdit,
            installedAt: record.installedAt
        )
    }

    /// A tar archive of the test, built with the system tar.
    func tarData(
        in root: URL,
        files: [String: String] = [:],
        links: [String: String] = [:],
        members: [String],
        transform: String? = nil,
        preserveAbsolute: Bool = false
    ) throws -> Data {
        let stage = root.appendingPathComponent("stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        for (path, contents) in files {
            let url = stage.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
        }
        for (path, destination) in links {
            let url = stage.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
        }

        let archive = root.appendingPathComponent("fixture-\(UUID().uuidString).tgz")
        var arguments = ["-czf", archive.path]
        if preserveAbsolute { arguments.append("-P") }
        if let transform { arguments.append(contentsOf: ["-s", transform]) }
        arguments.append(contentsOf: ["-C", stage.path] + members)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = arguments
        let stderr = Pipe()
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(
            process.terminationStatus,
            0,
            String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        )
        return try Data(contentsOf: archive)
    }
}
