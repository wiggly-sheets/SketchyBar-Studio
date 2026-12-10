import Foundation
@testable import SketchyBarStudio
import XCTest

// Shared helpers of the live-bar push tests.

/// The runner of the tests: it answers like a daemon would, without
/// one.
final class FakeRunner: LiveBarRunning, @unchecked Sendable {
    /// The live values the runner holds, keyed by the alias.
    var values: [String: [String: String]] = [:]
    /// The raw answers of the runner, keyed by the alias.
    ///
    /// An answer that is given this way is read by the reader of the
    /// app, so a broken answer can be held on a machine without a
    /// daemon.
    var replies: [String: String] = [:]
    /// The aliases the runner refuses to set.
    var refusedAliases: Set<String> = []
    /// True when the daemon answers.
    var isRunning = true
    /// The calls the runner received, safe to read from the test while a
    /// push runs in the background.
    var calls: [LiveBarCommand] {
        lock.lock()
        defer { lock.unlock() }
        return receivedCalls
    }
    /// The items the runner was asked about, safe to read from the test.
    var queries: [String] {
        lock.lock()
        defer { lock.unlock() }
        return askedItems
    }
    /// The number of queries that have answered.
    var finishedQueries: Int {
        lock.lock()
        defer { lock.unlock() }
        return answers
    }
    /// The time every call takes, in the order of the calls.
    var delays: [TimeInterval] = []
    /// The time every query takes, in the order of the queries.
    ///
    /// A query that is slow stands for a daemon that needs a while,
    /// so two previews can be in flight at the same time.
    var queryDelays: [TimeInterval] = []
    /// The calls of the runner, in the order they came in.
    private var receivedCalls: [LiveBarCommand] = []
    /// The items the runner was asked about, in the order of the asks.
    private var askedItems: [String] = []
    /// The number of queries that have answered.
    private var answers = 0
    /// The lock of the runner: a push runs in the background.
    private let lock = NSLock()

    /// Sets the live values of an item.
    func setValues(_ values: [String: String], for alias: String) {
        lock.lock()
        defer { lock.unlock() }
        self.values[alias] = values
    }

    /// Forgets the items the runner was asked about.
    func forgetQueries() {
        lock.lock()
        defer { lock.unlock() }
        askedItems = []
    }

    /// Forgets the calls the runner received.
    func forgetCalls() {
        lock.lock()
        defer { lock.unlock() }
        receivedCalls = []
    }

    func daemonIsRunning() -> Bool { isRunning }

    func liveValues(of alias: String) -> [String: String]? {
        lock.lock()
        let index = askedItems.count
        askedItems.append(alias)
        lock.unlock()
        if index < queryDelays.count {
            Thread.sleep(forTimeInterval: queryDelays[index])
        }
        lock.lock()
        let reply = replies[alias]
        let known = values[alias]
        answers += 1
        lock.unlock()
        if let reply {
            let parsed = LiveBarQuery.values(in: reply)
            return parsed.isEmpty ? nil : parsed
        }
        return known
    }

    func run(_ command: LiveBarCommand) -> LiveBarCommandResult {
        lock.lock()
        let index = receivedCalls.count
        receivedCalls.append(command)
        let delay = index < delays.count ? delays[index] : 0
        lock.unlock()
        // A call that is slow stands for a daemon that needs a while,
        // so two pushes can follow each other.
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }

        lock.lock()
        defer { lock.unlock() }
        guard command.arguments.first == "--set", command.arguments.count > 1 else {
            return LiveBarCommandResult(output: "")
        }
        let alias = command.arguments[1]
        guard !refusedAliases.contains(alias) else {
            return LiveBarCommandResult(output: "", failure: "Item not found '\(alias)'")
        }
        return LiveBarCommandResult(output: "")
    }
}

/// A counter that several threads can use.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        count += 1
    }
}

extension XCTestCase {
    /// Waits for a state the app publishes, so the test never guesses a
    /// time.
    ///
    /// The store publishes on the main actor from a detached task, so the
    /// wait polls a short interval. The deadline turns a missing change
    /// into a failure instead of a hang.
    @MainActor
    func waitUntil(_ what: String,
                           timeout: TimeInterval = 10,
                           file: StaticString = #filePath,
                           line: UInt = #line,
                           _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for \(what)", file: file, line: line)
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// Watches a condition over a settle window.
    ///
    /// The main-actor hop of a background preview has no completion signal
    /// of its own, so the condition must hold on every poll of the window.
    @MainActor
    func settle(_ what: String,
                        for duration: TimeInterval = 0.5,
                        file: StaticString = #filePath,
                        line: UInt = #line,
                        _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline {
            if !condition() {
                XCTFail("\(what) stopped holding while the work settled", file: file, line: line)
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// The defaults of the test, in a suite of their own.
    func makeDefaults() throws -> UserDefaults {        let name = "LiveBarPushTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    /// A store with a config of its own.
    ///
    /// The config of the store is the live config of SketchyBar for the
    /// test, so the push is allowed. The runner and the file of the
    /// snapshot are the ones of the test, so the test never reaches the
    /// daemon of the user and never writes the snapshot of the user.
    @MainActor
    func makeStore(defaults: UserDefaults,
                           runner: FakeRunner = FakeRunner(),
                           liveConfigURL: URL? = nil,
                           liveBarDebounceInterval: TimeInterval = 0.6) throws -> SketchyBarStore {
        let root = try liveBarTestRoot()
        let configRoot = root.appendingPathComponent("config")
        try liveBarWrite("""
        sbar.add("item", "clock", {
            position = "right",
            label = "10:00",
        })
        """, to: configRoot.appendingPathComponent("items/clock.lua"))

        let libraryURL = root.appendingPathComponent("config-library.json")
        let store = SketchyBarStore(configRoot: configRoot,
                                    libraryURL: libraryURL,
                                    defaults: defaults,
                                    liveBarRunner: runner,
                                    liveBarSnapshotStore: LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support")),
                                    liveSketchyBarConfigURL: liveConfigURL ?? configRoot,
                                    liveBarDebounceInterval: liveBarDebounceInterval)
        store.reload()
        return store
    }

    /// A folder of the test.
    func liveBarTestRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SketchyBarStudioLiveBarPushTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func liveBarWrite(_ contents: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The bytes of every file under a folder.
    func liveBarSnapshot(of root: URL) throws -> [String: Data] {
        guard let enumerator = FileManager.default.enumerator(at: root,
                                                               includingPropertiesForKeys: [.isRegularFileKey]) else {
            return [:]
        }
        var states: [String: Data] = [:]
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            states[url.path] = try Data(contentsOf: url)
        }
        return states
    }
}
