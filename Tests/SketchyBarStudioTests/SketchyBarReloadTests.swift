import Foundation
@testable import SketchyBarStudio
import XCTest

/// The runner of the reload tests: it answers what the test hands it
/// and remembers the calls it received, so a test never runs the real
/// binary.
private final class SketchyBarReloadStubRunner: LiveBarRunning, @unchecked Sendable {
    /// The answer every call gets.
    private let result: LiveBarCommandResult
    /// The lock of the calls: a reload runs in the background.
    private let lock = NSLock()
    private var receivedCalls: [LiveBarCommand] = []

    init(result: LiveBarCommandResult) {
        self.result = result
    }

    /// The calls the runner received, safe to read while a reload runs.
    var calls: [LiveBarCommand] {
        lock.lock()
        defer { lock.unlock() }
        return receivedCalls
    }

    func daemonIsRunning() -> Bool { false }

    func liveValues(of alias: String) -> [String: String]? { nil }

    func run(_ command: LiveBarCommand) -> LiveBarCommandResult {
        lock.lock()
        receivedCalls.append(command)
        lock.unlock()
        return result
    }
}

@MainActor
final class SketchyBarReloadTests: XCTestCase {
    /// A successful reload runs `sketchybar --reload` once through the
    /// injected runner and reports the success.
    func testSuccessfulReloadReportsThatSketchyBarReloaded() async throws {
        let runner = SketchyBarReloadStubRunner(result: LiveBarCommandResult(output: ""))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitForReloadStatus("SketchyBar reloaded.", in: store)
        XCTAssertEqual(runner.calls, [LiveBarCommand(arguments: ["--reload"])])
    }

    /// The refusal of the runner for a missing binary takes the old
    /// wording of the store again.
    func testMissingBinaryReportsTheOldBinaryWording() async throws {
        let runner = SketchyBarReloadStubRunner(result: LiveBarCommandResult(
            output: "",
            failure: "The SketchyBar binary was not found. Install SketchyBar with Homebrew, then try again."
        ))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitForReloadStatus(
            "Could not run sketchybar --reload: the SketchyBar binary was not found. Install SketchyBar with Homebrew, then try again.",
            in: store
        )
    }

    /// The refusal of the runner for a binary that would not start
    /// shows the launch error after the old prefix, without the
    /// wording of the runner around it.
    func testBinaryThatWouldNotStartReportsTheLaunchError() async throws {
        let runner = SketchyBarReloadStubRunner(result: LiveBarCommandResult(
            output: "",
            failure: "The binary of SketchyBar could not be run: The operation could not be completed."
        ))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitForReloadStatus(
            "Could not run sketchybar --reload: The operation could not be completed.",
            in: store
        )
    }

    /// The timeout sentence of the runner is the sentence the store
    /// showed before, now with the timeout of the runner.
    func testTimedOutReloadReportsTheTimeoutSentence() async throws {
        let failure = "sketchybar --reload did not finish within \(Int(SketchyBarRunner.timeout)) seconds and was stopped."
        let runner = SketchyBarReloadStubRunner(result: LiveBarCommandResult(output: "", failure: failure))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitForReloadStatus(failure, in: store)
    }

    /// The exit code sentence of the runner is the sentence the store
    /// showed before.
    func testFailedReloadReportsTheExitCodeSentence() async throws {
        let runner = SketchyBarReloadStubRunner(result: LiveBarCommandResult(
            output: "",
            failure: "sketchybar --reload exited with code 3."
        ))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitForReloadStatus("sketchybar --reload exited with code 3.", in: store)
    }

    /// Any other refusal of the runner, a `[!]` of the daemon above
    /// all, is shown after the old `Could not run ...` prefix.
    func testDaemonRefusalReportsAfterTheCouldNotRunPrefix() async throws {
        let runner = SketchyBarReloadStubRunner(result: LiveBarCommandResult(
            output: "",
            failure: "syntax error in init.lua"
        ))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitForReloadStatus(
            "Could not run sketchybar --reload: syntax error in init.lua",
            in: store
        )
    }

    /// A store on a config of its own, with the runner of the test.
    private func makeReloadStore(runner: SketchyBarReloadStubRunner) throws -> SketchyBarStore {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioReloadTests", on: self)
        try writeTestFile("width = 10\n", to: root.appendingPathComponent("items/first.lua"))
        return try makeTestStore(configRoot: root, liveBarRunner: runner)
    }

    /// Waits for the status of the reload, so the test never guesses a
    /// time. The deadline turns a missing status into a failure
    /// instead of a hang.
    private func waitForReloadStatus(_ expected: String, in store: SketchyBarStore) async throws {
        let deadline = Date().addingTimeInterval(10)
        while store.statusMessage != expected {
            if Date() >= deadline {
                XCTFail("timed out waiting for the reload status '\(expected)', got '\(store.statusMessage)'")
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
