import Foundation
@testable import SketchyBarStudio

/// Runs a tool of a test through the shared runner of the app.
///
/// `ProcessRunner` is the one place that drives a `Process`: it drains
/// both pipes while the tool runs and stops it past the timeout. The
/// tests use this copy so no test file drives a `Process` itself.
@discardableResult
func runTestProcess(
    executable: URL,
    arguments: [String],
    workingDirectory: URL? = nil,
    timeout: TimeInterval = SketchyBarRunner.timeout
) -> ProcessRunOutcome {
    ProcessRunner.run(
        executable: executable,
        arguments: arguments,
        workingDirectory: workingDirectory,
        timeout: timeout
    )
}

/// The outcome of `sketchybar --query bar` against the live daemon.
private func sketchyBarQueryBarOutcome() -> ProcessRunOutcome {
    runTestProcess(
        executable: URL(fileURLWithPath: "/usr/bin/env"),
        arguments: ["sketchybar", "--query", "bar"]
    )
}

/// The reply of `sketchybar --query bar`, or nil when the daemon of
/// SketchyBar does not answer.
func liveBarReply() -> String? {
    let outcome = sketchyBarQueryBarOutcome()
    guard outcome.status == 0 else { return nil }
    let text = String(data: outcome.stdout, encoding: .utf8) ?? ""
    return text.isEmpty ? nil : text
}

/// The name of the first item of the live bar.
func firstLiveBarItemName() -> String? {
    let outcome = sketchyBarQueryBarOutcome()
    let text = String(data: outcome.stdout, encoding: .utf8) ?? ""
    return liveBarItemNames(in: text).first
}

/// The names of the items of the live bar.
///
/// The reply of the daemon holds the items in a list of names
/// (`src/bar_manager.c:1121-1126`). `LiveBarQuery.values(in:)` cannot
/// read this list: its reader throws the members of an array away, so
/// the one parser of the list lives here.
func liveBarItemNames(in reply: String) -> [String] {
    guard let start = reply.range(of: "\"items\": [") else { return [] }
    guard let end = reply.range(of: "]", range: start.upperBound..<reply.endIndex) else { return [] }

    return reply[start.upperBound..<end.lowerBound]
        .split(separator: ",")
        .compactMap { part in
            let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.hasPrefix("\""), name.hasSuffix("\"") else { return nil }
            return String(name.dropFirst().dropLast())
        }
}
