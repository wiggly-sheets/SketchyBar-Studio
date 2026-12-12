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
        guard result.failure == nil else { return false }
        // The client of the daemon exits with the code of a success and
        // without an answer when the daemon does not run
        // (`src/sketchybar.c:88-90`), so an empty answer means that the
        // daemon is not there.
        return !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func liveValues(of alias: String) -> [String: String]? {
        let result = run(LiveBarCommand(arguments: ["--query", alias]))
        guard result.failure == nil else { return nil }
        let values = LiveBarQuery.values(in: result.output)
        return values.isEmpty ? nil : values
    }

    func run(_ command: LiveBarCommand) -> LiveBarCommandResult {
        guard let binary = StoreDependencyService.binURL(for: Self.executableName) else {
            return LiveBarCommandResult(
                output: "",
                failure: "The SketchyBar binary was not found. Install SketchyBar with Homebrew, then try again."
            )
        }
        let process = Process()
        // The app runs from Finder, where PATH does not hold the Homebrew
        // directories, so the binary is resolved explicitly before it runs.
        process.executableURL = binary
        process.arguments = command.arguments

        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        // The handler is set before the process starts: a process that ends
        // right away must not leave the semaphore unsignalled
        // (`src/sketchybar.c:88-95` exits as soon as the daemon does not
        // answer).
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        do {
            try process.run()
        } catch {
            return LiveBarCommandResult(
                output: "",
                failure: "The binary of SketchyBar could not be run: \(error.localizedDescription)"
            )
        }

        // The pipes are read while the call runs: the answer of a query of
        // a big bar does not fit into the buffer of a pipe, and the daemon
        // would wait for a reader that is not there.
        let outputBox = DataBox()
        let errorBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            outputBox.data = output.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            errorBox.data = errors.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        if finished.wait(timeout: .now() + Self.timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 1) == .timedOut {
                // The child ignores the signal, so it is killed.
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 1)
            }
            // The wait is bounded: a child that holds the pipe open must
            // not hang the app.
            _ = group.wait(timeout: .now() + 1)
            return LiveBarCommandResult(
                output: "",
                failure: "sketchybar \(command.arguments.joined(separator: " ")) did not finish within \(Int(Self.timeout)) seconds and was stopped."
            )
        }
        group.wait()

        let text = String(data: outputBox.data, encoding: .utf8) ?? ""
        let errorText = String(data: errorBox.data, encoding: .utf8) ?? ""
        // The client of the daemon answers with the code of a failure when
        // the daemon refused the call (`src/sketchybar.c:88-95`), so the
        // code of the process says how the call went.
        if process.terminationStatus != 0 {
            let reason = LiveBarCommandResult.failure(in: errorText)
                ?? LiveBarCommandResult.failure(in: text)
                ?? "sketchybar \(command.arguments.joined(separator: " ")) exited with code \(process.terminationStatus)."
            return LiveBarCommandResult(output: text, failure: reason)
        }
        return LiveBarCommandResult(output: text,
                                    failure: LiveBarCommandResult.failure(in: errorText)
                                        ?? LiveBarCommandResult.failure(in: text))
    }
}

/// A box of data that a background queue fills.
private final class DataBox: @unchecked Sendable {
    var data = Data()
}
