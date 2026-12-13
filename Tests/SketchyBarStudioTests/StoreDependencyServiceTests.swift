import Foundation
@testable import SketchyBarStudio
import XCTest

private final class MockCommandRunner: CommandRunner, StreamingCommandRunner, @unchecked Sendable {
    struct Stub {
        let command: String
        let args: [String]
        let outcome: CommandOutcome
    }
    private let lock = NSLock()
    private var stubs: [Stub] = []
    private(set) var calls: [(String, [String])] = []

    func addStub(_ command: String, _ args: [String], _ outcome: CommandOutcome) {
        lock.lock()
        defer { lock.unlock() }
        stubs.append(Stub(command: command, args: args, outcome: outcome))
    }

    private func match(_ command: String, _ args: [String]) -> CommandOutcome? {
        lock.lock()
        defer { lock.unlock() }
        for (index, stub) in stubs.enumerated() {
            if stub.command == command && stub.args == args {
                calls.append((command, args))
                let outcome = stub.outcome
                stubs.remove(at: index)
                return outcome
            }
        }
        return nil
    }

    func run(_ command: String, _ args: [String]) async -> CommandOutcome {
        if let outcome = match(command, args) {
            return outcome
        }
        return CommandOutcome(status: -1, stdout: "", stderr: "no stub for \(command) \(args)")
    }

    func runStreaming(_ command: String, _ args: [String], output: @escaping @Sendable (String) async -> Void) async -> CommandOutcome {
        if let outcome = match(command, args) {
            if !outcome.stdout.isEmpty {
                await output(outcome.stdout)
            }
            return outcome
        }
        return CommandOutcome(status: -1, stdout: "", stderr: "no stub for \(command) \(args)")
    }
}

final class StoreDependencyServiceTests: XCTestCase {

    // MARK: - Presence checks

    /// A fresh directory that holds an executable named `name`.
    ///
    /// The lookup of a test points at the directory, so the result does not
    /// depend on the packages that are installed on the machine.
    private func makeExecutableDirectory(named name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sketchybar-studio-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let executable = directory.appendingPathComponent(name)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return directory
    }

    func testFormulaPresenceFollowsBrew() async {
        let present = MockCommandRunner()
        present.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 0, stdout: "jq 1.7\n", stderr: ""))
        let dep = StoreDependency(kind: .formula, name: "jq", required: true)
        let presentState = await StoreDependencyService(runner: present).presence(of: dep)
        XCTAssertEqual(presentState, .present)

        let missing = MockCommandRunner()
        missing.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 1, stdout: "", stderr: "Error: No available formula with the name \"jq\"\n"))
        let missingState = await StoreDependencyService(runner: missing).presence(of: dep)
        XCTAssertEqual(missingState, .missing)
    }

    func testPresenceIsUnknownWhenTheLookupToolIsAbsent() async {
        let environment = ["PATH": "/usr/bin:/bin"]
        // The fixed Homebrew directories are empty too, so brew is absent
        // even when the machine has a real Homebrew.
        let withoutBrew = StoreDependencyService(runner: MockCommandRunner(), binSearchPaths: [], pathEnvironment: environment)
        let formula = StoreDependency(kind: .formula, name: "jq", required: true)
        let formulaState = await withoutBrew.presence(of: formula)
        XCTAssertEqual(formulaState, .unknownBecauseBrewAbsent)

        let withoutFontconfig = StoreDependencyService(runner: MockCommandRunner(), binSearchPaths: [], pathEnvironment: environment)
        let font = StoreDependency(kind: .font, name: "sf-symbols", required: false)
        let fontState = await withoutFontconfig.presence(of: font)
        XCTAssertEqual(fontState, .unknownBecauseFontconfigAbsent)
    }

    func testCommandPresencePresent() async throws {
        let directory = try makeExecutableDirectory(named: "sketchybar")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let service = StoreDependencyService(
            runner: MockCommandRunner(),
            binSearchPaths: [],
            pathEnvironment: ["PATH": directory.path]
        )
        let dep = StoreDependency(kind: .command, name: "sketchybar", required: true)
        // commandPresence checks binURL first, then runs "command -v"
        let presence = await service.presence(of: dep)
        XCTAssertEqual(presence, .present)
    }

    func testCommandPresenceMissing() async {
        let mock = MockCommandRunner()
        // commandPresence will run "command -v nonexistentcmd"
        mock.addStub("/bin/sh", ["-c", "command -v nonexistentcmd"], CommandOutcome(status: 1, stdout: "", stderr: ""))
        let service = StoreDependencyService(runner: mock, binSearchPaths: [])
        let dep = StoreDependency(kind: .command, name: "nonexistentcmd", required: true)
        let presence = await service.presence(of: dep)
        XCTAssertEqual(presence, .missing)
    }

    func testFontPresenceFollowsFontconfig() async {
        let mock = MockCommandRunner()
        mock.addStub("fc-list", [":spacing:lang=en", "sf-symbols"], CommandOutcome(status: 0, stdout: "/path/to/font.ttf: SF Symbols\n", stderr: ""))
        let service = StoreDependencyService(runner: mock)
        let dep = StoreDependency(kind: .font, name: "sf-symbols", required: false)
        let presence = await service.presence(of: dep)
        XCTAssertEqual(presence, .present)
    }

    // MARK: - Install argument array

    func testInstallBuildsTheBrewArguments() async {
        let formula = MockCommandRunner()
        formula.addStub("brew", ["install", "jq"], CommandOutcome(status: 0, stdout: "==> Installing jq\n", stderr: ""))
        let formulaResult = await StoreDependencyService(runner: formula, streamingRunner: formula)
            .install(StoreDependency(kind: .formula, name: "jq", required: true)) { _ in }
        XCTAssertEqual(formulaResult.status, .present)
        XCTAssertEqual(formulaResult.exitCode, 0)

        let cask = MockCommandRunner()
        cask.addStub("brew", ["install", "--cask", "font-sf-mono"], CommandOutcome(status: 0, stdout: "==> Installing font-sf-mono\n", stderr: ""))
        let caskResult = await StoreDependencyService(runner: cask, streamingRunner: cask)
            .install(StoreDependency(kind: .cask, name: "font-sf-mono", required: false)) { _ in }
        XCTAssertEqual(caskResult.status, .present)
        XCTAssertEqual(caskResult.exitCode, 0)
    }

    func testInstallRefusesNonBrewDependency() async {
        let service = StoreDependencyService(
            runner: MockCommandRunner(),
            pathEnvironment: ["PATH": "/fake/brew/bin"]
        )
        let dep = StoreDependency(kind: .command, name: "somecmd", required: true)
        let result = await service.install(dep) { _ in }
        XCTAssertEqual(result.status, .missing)
        XCTAssertEqual(result.error, "Dependency 'somecmd' is not a brew formula/cask.")
    }

    func testInstallRefusesWhenBrewAbsent() async {
        // The fixed Homebrew directories are empty too, so brew is absent.
        let service = StoreDependencyService(
            runner: MockCommandRunner(),
            binSearchPaths: [],
            pathEnvironment: ["PATH": "/usr/bin:/bin"]
        )
        let dep = StoreDependency(kind: .formula, name: "jq", required: true)
        let result = await service.install(dep) { _ in }
        XCTAssertEqual(result.status, .unknownBecauseBrewAbsent)
        XCTAssertEqual(result.error, "Homebrew is not installed; cannot install 'jq'.")
    }

    // MARK: - Policy gating via StoreModel

    @MainActor
    func testDependencyPoliciesThatDoNotInstallBlockMissingRequired() async throws {
        for policy in [StoreDependencyPolicy.never, .ask] {
            let mockRunner = MockCommandRunner()
            // Simulate missing jq via brew list returning nonzero
            mockRunner.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 1, stdout: "", stderr: ""))
            mockRunner.addStub("brew", ["list", "--versions", "sketchybar"], CommandOutcome(status: 0, stdout: "sketchybar 1.0\n", stderr: ""))

            let transport = RecordingTransport(routes: [
                rawURL("items/main.lua", makeEntry(id: "dep-test", path: "items/main.lua", dependencies: [
                    StoreDependency(kind: .formula, name: "jq", required: true)
                ])): .data(Data("print(1)\n".utf8))
            ])
            let client = StoreClient(transport: transport)
            let fixture = try makeModelFixture()
            let userDefaults = try makeDefaults("test-policy-\(policy.rawValue)")
            let model = fixture.model(transport: transport,
                                      client: client,
                                      dependencyService: StoreDependencyService(runner: mockRunner),
                                      userDefaults: userDefaults)
            userDefaults.set(policy.rawValue, forKey: "store.dependencyPolicy")

            let entry = makeEntry(id: "dep-test", path: "items/main.lua", dependencies: [
                StoreDependency(kind: .formula, name: "jq", required: true)
            ])
            await model.inspect(entry)
            model.beginInstall(entry)
            await model.install(entry)

            XCTAssertTrue(model.errorMessage.contains("Required dependencies missing"),
                          "\(policy): \(model.errorMessage)")
        }
    }

    @MainActor
    func testDependencyPolicyAutomaticAttemptsInstall() async throws {
        let mockRunner = MockCommandRunner()
        mockRunner.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 1, stdout: "", stderr: ""))
        mockRunner.addStub("brew", ["install", "jq"], CommandOutcome(status: 0, stdout: "==> Installing jq\n", stderr: ""))
        mockRunner.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 0, stdout: "jq 1.7\n", stderr: ""))
        mockRunner.addStub("brew", ["list", "--versions", "sketchybar"], CommandOutcome(status: 0, stdout: "sketchybar 1.0\n", stderr: ""))

        let transport = RecordingTransport(routes: [
            rawURL("items/main.lua", makeEntry(id: "dep-test", path: "items/main.lua", dependencies: [
                StoreDependency(kind: .formula, name: "jq", required: true)
            ])): .data(Data("print(1)\n".utf8))
        ])
        let client = StoreClient(transport: transport)
        let fixture = try makeModelFixture()
        let userDefaults = try makeDefaults("test-auto")
        let model = fixture.model(transport: transport, client: client, dependencyService: StoreDependencyService(runner: mockRunner, streamingRunner: mockRunner), userDefaults: userDefaults)
        userDefaults.set(StoreDependencyPolicy.automatic.rawValue, forKey: "store.dependencyPolicy")

        let entry = makeEntry(id: "dep-test", path: "items/main.lua", dependencies: [
            StoreDependency(kind: .formula, name: "jq", required: true)
        ])
        await model.inspect(entry)
        model.beginInstall(entry)
        await model.install(entry)

        XCTAssertEqual(model.errorMessage, "")
        XCTAssertTrue(model.statusMessage.contains("Installed"))
    }

    // MARK: - Post-check unresolved state

    @MainActor
    func testPostCheckUnresolvedShowsResolveCandidate() async throws {
        let mockRunner = MockCommandRunner()
        mockRunner.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 1, stdout: "", stderr: ""))
        mockRunner.addStub("brew", ["install", "jq"], CommandOutcome(status: 0, stdout: "==> Installing jq\n", stderr: ""))
        // Post-check: brew list still fails (simulating brew not picking up install)
        mockRunner.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 1, stdout: "", stderr: ""))

        let transport = RecordingTransport(routes: [
            rawURL("items/main.lua", makeEntry(id: "dep-test", path: "items/main.lua", dependencies: [
                StoreDependency(kind: .formula, name: "jq", required: true)
            ])): .data(Data("print(1)\n".utf8))
        ])
        let client = StoreClient(transport: transport)
        let fixture = try makeModelFixture()
        let userDefaults = try makeDefaults("test-post")
        let model = fixture.model(transport: transport, client: client, dependencyService: StoreDependencyService(runner: mockRunner, streamingRunner: mockRunner), userDefaults: userDefaults)
        userDefaults.set(StoreDependencyPolicy.automatic.rawValue, forKey: "store.dependencyPolicy")

        let entry = makeEntry(id: "dep-test", path: "items/main.lua", dependencies: [
            StoreDependency(kind: .formula, name: "jq", required: true)
        ])
        await model.inspect(entry)
        model.beginInstall(entry)
        await model.install(entry)

        XCTAssertNotNil(model.resolveCandidate)
        XCTAssertEqual(model.resolveCandidate?.missingDependencies.count, 1)
        XCTAssertEqual(model.resolveCandidate?.missingDependencies.first?.name, "jq")
    }

    @MainActor
    func testResolveRetryClearsCandidate() async throws {
        let mockRunner = MockCommandRunner()
        mockRunner.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 1, stdout: "", stderr: ""))
        mockRunner.addStub("brew", ["install", "jq"], CommandOutcome(status: 0, stdout: "==> Installing jq\n", stderr: ""))
        // Post-check first time: still missing
        mockRunner.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 1, stdout: "", stderr: ""))
        // Resolve re-check: now present
        mockRunner.addStub("brew", ["list", "--versions", "jq"], CommandOutcome(status: 0, stdout: "jq 1.7\n", stderr: ""))

        let transport = RecordingTransport(routes: [
            rawURL("items/main.lua", makeEntry(id: "dep-test", path: "items/main.lua", dependencies: [
                StoreDependency(kind: .formula, name: "jq", required: true)
            ])): .data(Data("print(1)\n".utf8))
        ])
        let client = StoreClient(transport: transport)
        let fixture = try makeModelFixture()
        let userDefaults = try makeDefaults("test-resolve")
        let model = fixture.model(transport: transport, client: client, dependencyService: StoreDependencyService(runner: mockRunner, streamingRunner: mockRunner), userDefaults: userDefaults)
        userDefaults.set(StoreDependencyPolicy.automatic.rawValue, forKey: "store.dependencyPolicy")

        let entry = makeEntry(id: "dep-test", path: "items/main.lua", dependencies: [
            StoreDependency(kind: .formula, name: "jq", required: true)
        ])
        await model.inspect(entry)
        model.beginInstall(entry)
        await model.install(entry)

        XCTAssertNotNil(model.resolveCandidate)

        // Call resolve manually
        await model.resolve(model.resolveCandidate!)

        XCTAssertNil(model.resolveCandidate)
    }

    // MARK: - Shared process runner

    func testSharedRunnerReturnsStatusAndBothPipes() {
        let outcome = ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf out; printf err >&2; exit 3"],
            timeout: 10
        )
        XCTAssertEqual(outcome.status, 3)
        XCTAssertEqual(String(decoding: outcome.stdout, as: UTF8.self), "out")
        XCTAssertEqual(String(decoding: outcome.stderr, as: UTF8.self), "err")
        XCTAssertFalse(outcome.timedOut)
        XCTAssertTrue(outcome.drained)
        XCTAssertNil(outcome.launchError)
    }

    func testSharedRunnerStopsAProcessPastItsTimeout() {
        let outcome = ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["10"],
            timeout: 0.2
        )
        XCTAssertTrue(outcome.timedOut)
        XCTAssertTrue(outcome.drained)
        XCTAssertNil(outcome.launchError)
    }

    func testSharedRunnerReportsALaunchFailure() {
        let outcome = ProcessRunner.run(
            executable: URL(fileURLWithPath: "/nonexistent/sketchybar-studio-test"),
            arguments: [],
            timeout: 10
        )
        XCTAssertEqual(outcome.status, -1)
        XCTAssertNotNil(outcome.launchError)
        XCTAssertFalse(outcome.timedOut)
    }

    func testRealCommandRunnerWordsATimeoutInTheOldSentence() {
        let outcome = RealCommandRunner().runBlocking("/bin/sleep", ["10"], timeout: 0.5)
        XCTAssertTrue(outcome.stderr.contains("The command did not finish within"),
                      outcome.stderr)
        XCTAssertEqual(outcome.failureKind, .timedOut(seconds: 0.5))
    }

    /// The runner carries the failure of a command that would not start
    /// as a typed launch failure, not only as output text.
    func testRealCommandRunnerCarriesALaunchFailureAsAKind() {
        let outcome = RealCommandRunner().runBlocking("/nonexistent/sketchybar-studio-test", [], timeout: 10)
        guard case .launchFailed = outcome.failureKind else {
            return XCTFail("expected a launch failure, got \(String(describing: outcome.failureKind))")
        }
        XCTAssertEqual(outcome.status, -1)
    }

    /// The kind of a command outcome follows the precedence of the
    /// shared runner: undrained output outranks the exit code, and a
    /// command that ended well has no kind.
    func testTheFailureKindOfACommandOutcome() {
        func outcome(status: Int32 = 0, timedOut: Bool = false, drained: Bool = true, launchError: String? = nil) -> CommandFailureKind? {
            RealCommandRunner.failureKind(
                of: ProcessRunOutcome(status: status, stdout: Data(), stderr: Data(),
                                      timedOut: timedOut, drained: drained, launchError: launchError),
                timeout: 12)
        }
        XCTAssertEqual(outcome(launchError: "no such file"), .launchFailed("no such file"))
        XCTAssertEqual(outcome(timedOut: true), .timedOut(seconds: 12))
        XCTAssertEqual(outcome(status: 3, drained: false), .undrained)
        XCTAssertEqual(outcome(status: 3), .exited(code: 3))
        XCTAssertNil(outcome())
    }

    /// An install whose runner reports a typed failure without output
    /// text still reports the sentence of the kind.
    func testInstallReportsTheSentenceOfATypedFailureWithoutOutput() async {
        let mock = MockCommandRunner()
        mock.addStub("brew", ["install", "jq"], CommandOutcome(status: -1, stdout: "", stderr: "", failureKind: .timedOut(seconds: 900)))
        let result = await StoreDependencyService(runner: mock, streamingRunner: mock)
            .install(StoreDependency(kind: .formula, name: "jq", required: true)) { _ in }
        XCTAssertEqual(result.status, .missing)
        XCTAssertEqual(result.error, "The command did not finish within 900 seconds.")
    }
}
