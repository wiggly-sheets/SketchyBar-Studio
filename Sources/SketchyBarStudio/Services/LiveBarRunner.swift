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

/// What one run of a process came back with.
struct ProcessRunOutcome: Equatable, Sendable {
    /// The code of the process, or -1 when it never started or never ended.
    let status: Int32
    /// Everything the process wrote to its standard output.
    let stdout: Data
    /// Everything the process wrote to its standard error. On a launch
    /// failure this holds the error message of the launch.
    let stderr: Data
    /// True when the process ran past the timeout and was stopped.
    let timedOut: Bool
    /// False when a child the process left behind still held a pipe open
    /// at the end of the bounded drain, so the output may be missing.
    let drained: Bool
    /// The error of the launch, when the process could not start.
    let launchError: String?
}

/// Runs a process to its end, with a timeout and both pipes drained.
///
/// This is the one place that drives a `Process`: the pipes are read on
/// background queues while the process runs, a process past the timeout
/// is terminated and then killed, and the drain after the end is bounded,
/// so a child that holds a pipe open cannot hang the caller.
enum ProcessRunner {
    static func run(
        executable: URL,
        arguments: [String],
        workingDirectory: URL? = nil,
        timeout: TimeInterval
    ) -> ProcessRunOutcome {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        // The handler is set before the process starts: a process that ends
        // right away must not leave the semaphore unsignalled.
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        do {
            try process.run()
        } catch {
            return ProcessRunOutcome(
                status: -1,
                stdout: Data(),
                stderr: Data(error.localizedDescription.utf8),
                timedOut: false,
                drained: true,
                launchError: error.localizedDescription
            )
        }

        // The pipes are read while the process runs: output that does not
        // fit into the buffer of a pipe would wait for a reader that is
        // not there, and the process would wait with it.
        let outputBox = ProcessDataBox()
        let errorBox = ProcessDataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            outputBox.finish(outputPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            errorBox.finish(errorPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }

        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 1) == .timedOut {
                // The child ignores the signal, so it is killed.
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 1)
            }
        }
        // The drain is bounded: a child that the process left behind can
        // hold a pipe open, and the caller must not wait for it forever.
        let drained = group.wait(timeout: .now() + 2) == .success
        let status: Int32 = process.isRunning ? -1 : process.terminationStatus
        return ProcessRunOutcome(
            status: status,
            stdout: outputBox.value() ?? Data(),
            stderr: errorBox.value() ?? Data(),
            timedOut: timedOut,
            drained: drained,
            launchError: nil
        )
    }
}

/// A thread-safe box for the output of a process.
///
/// The readers run on two queues. A process that stops and leaves a child
/// holding the pipe open must not make the caller read a value the reader
/// is still writing, and the caller must not wait forever for the drain.
private final class ProcessDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var finished = false

    func finish(_ value: Data) {
        lock.lock()
        data = value
        finished = true
        lock.unlock()
    }

    /// The data when the reader finished, otherwise nil.
    func value() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return finished ? data : nil
    }
}
