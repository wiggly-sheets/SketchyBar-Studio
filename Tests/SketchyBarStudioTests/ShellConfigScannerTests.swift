import Foundation
@testable import SketchyBarStudio
import XCTest

final class ShellConfigScannerTests: XCTestCase {
    func testShellScannerSeesKeyAfterSingleQuotedBackslashValue() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioShellScannerTests", on: self)
        let fileURL = root.appendingPathComponent("label.sh")
        try writeTestFile(#"LABEL='C:\' DRAWING=on"# + "\n", to: fileURL)

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["LABEL", "DRAWING"])
        XCTAssertEqual(values.first?.draftValue, "C:\\")
        // A boolean option is shown in its canonical form, as the Lua scanner does.
        XCTAssertEqual(values.last?.draftValue, "true")
    }
}
