import Foundation
@testable import SketchyBarStudio
import XCTest

@MainActor
final class SketchyBarReloadTests: XCTestCase {
    /// A successful reload runs `sketchybar --reload` once through the
    /// injected runner and reports the success.
    func testSuccessfulReloadReportsThatSketchyBarReloaded() async throws {
        let runner = FakeRunner()
        runner.isRunning = false
        runner.cannedResult = LiveBarCommandResult(output: "")
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitUntil("the reload status 'SketchyBar reloaded.'") { store.statusMessage == "SketchyBar reloaded." }
        XCTAssertEqual(runner.calls, [LiveBarCommand(arguments: ["--reload"])])
    }

    /// The refusal of the runner for a missing binary takes the old
    /// wording of the store again.
    func testMissingBinaryReportsTheOldBinaryWording() async throws {
        let runner = FakeRunner()
        runner.isRunning = false
        runner.cannedResult = LiveBarCommandResult(output: "", failureKind: .binaryMissing)
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitUntil("the reload status 'Could not run sketchybar --reload: the SketchyBar binary was not found. Install SketchyBar with Homebrew, then try again.'") {
            store.statusMessage == "Could not run sketchybar --reload: the SketchyBar binary was not found. Install SketchyBar with Homebrew, then try again."
        }
    }

    /// The refusal of the runner for a binary that would not start
    /// shows the launch error after the old prefix, without the
    /// wording of the runner around it.
    func testBinaryThatWouldNotStartReportsTheLaunchError() async throws {
        let runner = FakeRunner()
        runner.isRunning = false
        runner.cannedResult = LiveBarCommandResult(
            output: "",
            failureKind: .launchFailed("The operation could not be completed.")
        )
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitUntil("the reload status 'Could not run sketchybar --reload: The operation could not be completed.'") {
            store.statusMessage == "Could not run sketchybar --reload: The operation could not be completed."
        }
    }

    /// The timeout sentence of the runner is the sentence the store
    /// showed before, now with the timeout of the runner.
    func testTimedOutReloadReportsTheTimeoutSentence() async throws {
        let failure = "sketchybar --reload did not finish within \(Int(SketchyBarRunner.timeout)) seconds and was stopped."
        let runner = FakeRunner()
        runner.isRunning = false
        runner.cannedResult = LiveBarCommandResult(output: "", failureKind: .timedOut(seconds: SketchyBarRunner.timeout))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitUntil("the reload status '\(failure)'") { store.statusMessage == failure }
    }

    /// The exit code sentence of the runner is the sentence the store
    /// showed before.
    func testFailedReloadReportsTheExitCodeSentence() async throws {
        let runner = FakeRunner()
        runner.isRunning = false
        runner.cannedResult = LiveBarCommandResult(output: "", failureKind: .exited(code: 3))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitUntil("the reload status 'sketchybar --reload exited with code 3.'") { store.statusMessage == "sketchybar --reload exited with code 3." }
    }

    /// Any other refusal of the runner, a `[!]` of the daemon above
    /// all, is shown after the old `Could not run ...` prefix.
    func testDaemonRefusalReportsAfterTheCouldNotRunPrefix() async throws {
        let runner = FakeRunner()
        runner.isRunning = false
        runner.cannedResult = LiveBarCommandResult(output: "", failureKind: .daemon("syntax error in init.lua"))
        let store = try makeReloadStore(runner: runner)

        store.applySketchyBarReload()

        try await waitUntil("the reload status 'Could not run sketchybar --reload: syntax error in init.lua'") {
            store.statusMessage == "Could not run sketchybar --reload: syntax error in init.lua"
        }
    }

    /// A store on a config of its own, with the runner of the test.
    private func makeReloadStore(runner: FakeRunner) throws -> SketchyBarStore {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioReloadTests", on: self)
        try writeTestFile("width = 10\n", to: root.appendingPathComponent("items/first.lua"))
        return try makeTestStore(configRoot: root, liveBarRunner: runner)
    }

}
