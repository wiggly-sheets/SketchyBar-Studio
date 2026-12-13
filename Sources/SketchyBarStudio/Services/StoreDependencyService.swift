import Foundation

/// Whether the app may install a dependency without asking.
enum StoreDependencyPolicy: String, CaseIterable, Sendable, Identifiable {
    case never
    case ask
    case automatic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: return "Never"
        case .ask: return "Ask"
        case .automatic: return "Automatic"
        }
    }
}

/// Whether a dependency is available on this machine.
enum StoreDependencyPresence: Equatable, Sendable {
    /// The dependency was found.
    case present
    /// The dependency is not installed and can be checked.
    case missing
    /// brew is not on PATH, so a formula/cask dep cannot be checked.
    case unknownBecauseBrewAbsent
    /// fontconfig is not on PATH, so a font dep cannot be checked.
    case unknownBecauseFontconfigAbsent
    /// The `which`/`command -v` probe could not run for another reason.
    case unknown(String)
}

/// The result of an attempted install of a single dependency.
struct StoreDependencyInstallResult: Equatable, Sendable {
    let name: String
    let status: StoreDependencyPresence
    /// Nonzero when the install ran but did not succeed.
    let exitCode: Int32?
    let error: String?
}

/// Runs a command and waits for it. Tests provide a mock.
protocol CommandRunner: Sendable {
    /// The executable is looked up by name first.
    func run(_ command: String, _ args: [String]) async -> CommandOutcome
}

/// How a command failed, when it failed.
///
/// The kind travels beside the output text, so a caller never has to
/// rebuild the meaning of a failure from a sentence in the output.
enum CommandFailureKind: Equatable, Sendable {
    /// The command ran past its timeout and was stopped.
    case timedOut(seconds: TimeInterval)
    /// The command left a child process holding its output open, so
    /// the output may be missing.
    case undrained
    /// The binary exists, but the process would not start.
    case launchFailed(String)
    /// The command ended with a nonzero code.
    case exited(code: Int32)

    /// The sentence for a caller that only shows text, when the kind
    /// has one. An exit code has no sentence of its own: the output
    /// text and the code carry it.
    var sentence: String? {
        switch self {
        case .timedOut(let seconds):
            return "The command did not finish within \(Int(seconds)) seconds."
        case .undrained:
            return "The command left a child process holding its output open."
        case .launchFailed(let reason):
            return reason
        case .exited:
            return nil
        }
    }
}

struct CommandOutcome: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
    /// How the command failed, when it failed. Nil when the runner
    /// reports no typed failure: a test stub that only holds the
    /// output text, or a command that ended well.
    let failureKind: CommandFailureKind?

    init(status: Int32, stdout: String, stderr: String, failureKind: CommandFailureKind? = nil) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.failureKind = failureKind
    }
}

/// Runs a command and streams its output.
protocol StreamingCommandRunner: Sendable {
    func runStreaming(_ command: String, _ args: [String], output: @escaping @Sendable (String) async -> Void) async -> CommandOutcome
}

/// Checks and installs the external dependencies of Store entries.
struct StoreDependencyService {
    static let shared = StoreDependencyService()

    /// The search paths used when a caller gives none.
    static let defaultBinSearchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]

    /// Search paths for executable lookups.
    let binSearchPaths: [String]

    /// The environment used by executable lookups. When nil, the process
    /// environment is used.
    let pathEnvironment: [String: String]?

    private let runner: CommandRunner
    private let streamingRunner: StreamingCommandRunner?

    init(
        runner: CommandRunner? = nil,
        streamingRunner: StreamingCommandRunner? = nil,
        binSearchPaths: [String] = StoreDependencyService.defaultBinSearchPaths,
        pathEnvironment: [String: String]? = nil
    ) {
        self.runner = runner ?? RealCommandRunner()
        self.streamingRunner = streamingRunner
        self.binSearchPaths = binSearchPaths
        self.pathEnvironment = pathEnvironment
    }

    // MARK: - Presence

    /// Checks each dependency and returns one result per input, in order.
    ///
    /// The task group yields the results in completion order, so the index
    /// travels with the result. A caller reads the results side by side with
    /// its dependencies, and a reordered result would name the wrong state of
    /// the wrong dependency.
    func check(_ deps: [StoreDependency]) async -> [StoreDependencyPresence] {
        await withTaskGroup(of: (Int, StoreDependencyPresence).self) { group in
            for (index, dep) in deps.enumerated() {
                group.addTask {
                    (index, await presence(of: dep))
                }
            }
            var results = [StoreDependencyPresence?](repeating: nil, count: deps.count)
            for await (index, presence) in group {
                results[index] = presence
            }
            return results.map { $0 ?? .unknown("The dependency could not be checked.") }
        }
    }

    func presence(of dep: StoreDependency) async -> StoreDependencyPresence {
        switch dep.kind {
        case .formula, .cask:
            return await brewPresence(name: dep.name)
        case .command:
            return commandPresence(name: dep.name)
        case .font:
            return await fontPresence(name: dep.name)
        case .sketchybar:
            return commandPresence(name: "sketchybar")
        }
    }

    private func brewPresence(name: String) async -> StoreDependencyPresence {
        guard let brew = resolveBinary(named: "brew") else {
            return .unknownBecauseBrewAbsent
        }
        // `brew list <name>` reports 0 when the formula/cask is installed.
        let list = await runner.run(brew.lastPathComponent, ["list", "--versions", name])
        return list.status == 0 ? .present : .missing
    }

    private func commandPresence(name: String) -> StoreDependencyPresence {
        if resolveBinary(named: name) != nil {
            return .present
        }
        return .missing
    }

    private func fontPresence(name: String) async -> StoreDependencyPresence {
        guard let fcList = resolveBinary(named: "fc-list") else {
            return .unknownBecauseFontconfigAbsent
        }
        let outcome = await runner.run(fcList.lastPathComponent, [":spacing:lang=en", name])
        return outcome.status == 0 ? .present : .missing
    }

    /// Finds an executable with this service's search paths and environment.
    private func resolveBinary(named name: String) -> URL? {
        Self.binURL(for: name, searchPaths: binSearchPaths, pathEnvironment: pathEnvironment)
    }

    static func binURL(
        for name: String,
        searchPaths: [String] = defaultBinSearchPaths,
        pathEnvironment: [String: String]? = nil
    ) -> URL? {
        resolveURL(for: name, pathEnvironment: pathEnvironment)
            ?? fixedURL(for: name, searchPaths: searchPaths)
    }

    /// Scans PATH for an executable.
    static func resolveURL(for name: String, pathEnvironment: [String: String]? = nil) -> URL? {
        let path = pathEnvironment?["PATH"] ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in path.split(separator: ":") {
            let url = URL(fileURLWithPath: String(dir)).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    /// Scans only the fixed search paths, never PATH.
    static func fixedURL(for name: String, searchPaths: [String] = defaultBinSearchPaths) -> URL? {
        for dir in searchPaths {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    // MARK: - Install

    /// Installs one dependency using brew. The argument array is built here,
    /// never a shell string, and never with sudo or extra flags.
    func install(_ dep: StoreDependency, output: @escaping @Sendable (String) async -> Void) async -> StoreDependencyInstallResult {
        switch dep.kind {
        case .formula, .cask:
            break
        case .command, .font, .sketchybar:
            return StoreDependencyInstallResult(
                name: dep.name,
                status: .missing,
                exitCode: nil,
                error: "Dependency '\(dep.name)' is not a brew formula/cask."
            )
        }

        guard let brew = resolveBinary(named: "brew") else {
            return StoreDependencyInstallResult(
                name: dep.name,
                status: .unknownBecauseBrewAbsent,
                exitCode: nil,
                error: "Homebrew is not installed; cannot install '\(dep.name)'."
            )
        }

        var arguments: [String] = [brew.path, "install"]
        if dep.kind == .cask {
            arguments.append("--cask")
        }
        arguments.append(dep.name)

        await output("Installing \(dep.name) with: " + arguments.joined(separator: " "))
        let brewExec = brew.lastPathComponent
        let args = Array(arguments.dropFirst())
        let outcome: CommandOutcome
        if let streaming = streamingRunner {
            outcome = await streaming.runStreaming(brewExec, args, output: { @Sendable line in
                await output(line)
            })
        } else {
            // The runner reads the pipes on a background queue and waits
            // with a timeout there, so a long brew install does not block
            // the thread that started it.
            outcome = await self.runner.run(brewExec, args)
        }

        let status: StoreDependencyPresence
        if outcome.status == 0 {
            status = .present
        } else {
            status = .missing
        }
        // The output text carries the sentence where the runner wrote
        // one; a typed kind without output text still names its failure.
        let err = outcome.stderr.isEmpty ? outcome.failureKind?.sentence : outcome.stderr
        return StoreDependencyInstallResult(
            name: dep.name,
            status: status,
            exitCode: outcome.status,
            error: err
        )
    }

}

/// Default command runner that execs the system shell binaries.
struct RealCommandRunner: CommandRunner, Sendable {
    func run(_ command: String, _ args: [String]) async -> CommandOutcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: self.runBlocking(command, args))
            }
        }
    }

    /// Blocking variant used for the synchronous presence probes and the
    /// fallback install path when no streaming runner is injected.
    ///
    /// The shared `ProcessRunner` drains the pipes while the command runs
    /// and stops a command that runs past the timeout, so a stuck
    /// dependency install cannot block the app for good. A launch failure
    /// comes back as status -1 with the error as the stderr, as before.
    /// The outcome also carries the failure as a typed kind, read from
    /// the outcome of the process; the sentences in the stderr stay for
    /// the callers that print the output text.
    func runBlocking(_ command: String, _ args: [String], timeout: TimeInterval = 900) -> CommandOutcome {
        let executable = StoreDependencyService.binURL(for: command) ?? URL(fileURLWithPath: command)
        let outcome = ProcessRunner.run(executable: executable, arguments: args, timeout: timeout)
        var stderrText = String(decoding: outcome.stderr, as: UTF8.self)
        if outcome.timedOut {
            stderrText += "\nThe command did not finish within \(Int(timeout)) seconds."
        } else if !outcome.drained {
            stderrText += "\nThe command left a child process holding its output open."
        }
        return CommandOutcome(status: outcome.status,
                              stdout: String(decoding: outcome.stdout, as: UTF8.self),
                              stderr: stderrText,
                              failureKind: Self.failureKind(of: outcome, timeout: timeout))
    }

    /// The kind of the failure, read from the outcome of the process.
    ///
    /// The precedence is the one of the runner of the live bar: a
    /// launch that failed, then a timeout, then output that did not
    /// finish arriving, then a nonzero code. A command that ended
    /// well has no kind.
    static func failureKind(of outcome: ProcessRunOutcome, timeout: TimeInterval) -> CommandFailureKind? {
        if let launchError = outcome.launchError {
            return .launchFailed(launchError)
        }
        if outcome.timedOut {
            return .timedOut(seconds: timeout)
        }
        if !outcome.drained {
            return .undrained
        }
        if outcome.status != 0 {
            return .exited(code: outcome.status)
        }
        return nil
    }
}
