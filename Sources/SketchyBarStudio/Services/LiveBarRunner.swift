import Foundation

/// The runner of the calls of the daemon of SketchyBar.
///
/// The tests use a runner of their own, so the cases that need a daemon
/// can be held on a machine without one.
protocol LiveBarRunning {
    /// True when the daemon of SketchyBar answers.
    func daemonIsRunning() -> Bool
    /// The live values of an item, keyed by their path, or nil when the
    /// item is not on the live bar.
    func liveValues(of alias: String) -> [String: String]?
    /// Runs a call and answers what the daemon said.
    func run(_ command: LiveBarCommand) -> LiveBarCommandResult
}

/// The runner that runs the real binary of the daemon.
struct SketchyBarRunner: LiveBarRunning {
    /// The time a call may take before it is stopped.
    static let timeout: TimeInterval = 10

    /// The name of the binary, as the app runs it.
    static let executableName = "sketchybar"

    func daemonIsRunning() -> Bool {
        let result = run(LiveBarCommand(arguments: ["--query", "bar"]))
        guard result.failureKind == nil else { return false }
        // The client of the daemon exits with the code of a success and
        // without an answer when the daemon does not run
        // (`src/sketchybar.c:88-90`), so an empty answer means that the
        // daemon is not there.
        return !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func liveValues(of alias: String) -> [String: String]? {
        let result = run(LiveBarCommand(arguments: ["--query", alias]))
        guard result.failureKind == nil else { return nil }
        let values = LiveBarQuery.values(in: result.output)
        return values.isEmpty ? nil : values
    }

    func run(_ command: LiveBarCommand) -> LiveBarCommandResult {
        guard let binary = StoreDependencyService.binURL(for: Self.executableName) else {
            return LiveBarCommandResult(output: "", failureKind: .binaryMissing)
        }
        // The app runs from Finder, where PATH does not hold the Homebrew
        // directories, so the binary is resolved explicitly before it runs.
        let outcome = ProcessRunner.run(executable: binary, arguments: command.arguments, timeout: Self.timeout)
        return Self.result(from: outcome)
    }

    /// The result of a call, read from the outcome of its process.
    ///
    /// A call whose output was not drained is a failure, not a success
    /// and not a refusal of the daemon: a child that holds a pipe open
    /// can hide the refusal of the daemon in the output that never
    /// arrived, so the failure is its own kind.
    static func result(from outcome: ProcessRunOutcome) -> LiveBarCommandResult {
        if let launchError = outcome.launchError {
            return LiveBarCommandResult(output: "", failureKind: .launchFailed(launchError))
        }
        if outcome.timedOut {
            return LiveBarCommandResult(output: "", failureKind: .timedOut(seconds: Self.timeout))
        }
        if !outcome.drained {
            return LiveBarCommandResult(output: "", failureKind: .undrained)
        }

        let text = String(data: outcome.stdout, encoding: .utf8) ?? ""
        let errorText = String(data: outcome.stderr, encoding: .utf8) ?? ""
        // The client of the daemon answers with the code of a failure when
        // the daemon refused the call (`src/sketchybar.c:88-95`), so a
        // refusal of the daemon outranks the code of the process.
        if let daemon = LiveBarCommandResult.failure(in: errorText)
            ?? LiveBarCommandResult.failure(in: text) {
            return LiveBarCommandResult(output: text, failureKind: .daemon(daemon))
        }
        if outcome.status != 0 {
            return LiveBarCommandResult(output: text, failureKind: .exited(code: outcome.status))
        }
        return LiveBarCommandResult(output: text)
    }
}
