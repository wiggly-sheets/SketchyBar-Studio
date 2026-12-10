import Foundation
import XCTest

/// Writes text to a file, creating its folder first.
///
/// The shared copy of the helper each suite used to declare privately.
func writeTestFile(_ contents: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try contents.write(to: url, atomically: true, encoding: .utf8)
}

/// A fresh folder under the temporary directory, removed when the test ends.
///
/// The folder is a named folder with a UUID folder inside it, so a run never
/// shares a path with another. Pass the test case so it can register the
/// removal: `try makeTestDirectory(prefix: "MyTests", on: self)`.
func makeTestDirectory(prefix: String, on testCase: XCTestCase) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(prefix)
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    testCase.addTeardownBlock {
        try? FileManager.default.removeItem(at: url)
    }
    return url
}
