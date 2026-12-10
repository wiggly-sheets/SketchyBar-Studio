import Foundation
@testable import SketchyBarStudio
import XCTest

/// The test of the push and the restore against the real daemon.
final class LiveBarLiveDaemonTests: XCTestCase {

    // MARK: - The daemon of the machine

    /// The push changes the live bar and the restore puts it back.
    ///
    /// The test needs a running daemon: it is skipped when the daemon does
    /// not answer, and it never fails the build because of that.
    func testThePushAndTheRestorePutTheLiveBarBack() throws {
        let runner = SketchyBarRunner()
        guard runner.daemonIsRunning() else {
            throw XCTSkip("the daemon of SketchyBar is not running")
        }

        let alias = try XCTUnwrap(firstItemOfTheLiveBar())
        let live = try XCTUnwrap(runner.liveValues(of: alias))
        let padding = try XCTUnwrap(live["label.padding_left"])
        let changed = (Int(padding) ?? 0) + 1

        let root = try liveBarTestRoot()
        let store = LiveBarSnapshotStore(appSupportRoot: root.appendingPathComponent("support"))
        let plan = BarRenderPlan(
            defaults: [],
            bar: [],
            items: [
                BarRenderItemModel(alias: alias, properties: [
                    BarRenderProperty(key: "label.padding_left", value: String(changed))
                ])
            ],
            warnings: []
        )

        let outcome = LiveBarService.push(plan: plan, snapshotStore: store, runner: runner)
        XCTAssertTrue(outcome.failures.isEmpty, "\(outcome.failures)")
        XCTAssertEqual(outcome.pushedItems, 1)
        XCTAssertEqual(runner.liveValues(of: alias)?["label.padding_left"], String(changed))

        let restore = LiveBarService.restore(snapshotStore: store, runner: runner)
        XCTAssertTrue(restore.failures.isEmpty, "\(restore.failures)")
        XCTAssertEqual(runner.liveValues(of: alias)?["label.padding_left"], padding)
    }

    /// The name of the first item of the live bar.
    private func firstItemOfTheLiveBar() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["sketchybar", "--query", "bar"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let text = String(data: data, encoding: .utf8) ?? ""
        guard let start = text.range(of: "\"items\": [") else { return nil }
        guard let end = text.range(of: "]", range: start.upperBound..<text.endIndex) else { return nil }

        return text[start.upperBound..<end.lowerBound]
            .split(separator: ",")
            .compactMap { part -> String? in
                let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard name.hasPrefix("\""), name.hasSuffix("\"") else { return nil }
                return String(name.dropFirst().dropLast())
            }
            .first
    }
}
