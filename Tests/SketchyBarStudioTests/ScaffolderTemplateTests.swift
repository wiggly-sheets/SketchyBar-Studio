import AppKit
import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the item templates the scaffolder generates.
///
/// The script of a template runs its command in a substitution, the text of
/// the user is escaped, and the command of the template still runs.
final class ScaffolderTemplateTests: XCTestCase {

    private let scaffolder = ItemScaffolder()

    func testEveryScriptTemplateOfSbarLuaHoldsTheCommandInASubstitution() throws {
        var checked = 0
        for template in scaffolder.templates(for: .sbarLua) {
            guard template.kind == .script || template.kind == .appIcon else { continue }
            let contents = scaffolderContents(for: template, alias: "my_item")
            let script = try XCTUnwrap(scriptValue(in: contents), "\(template.id) has no script")

            XCTAssertTrue(
                script.contains("sketchybar --set my_item label=\"$("),
                "\(template.id) does not run its command in a substitution"
            )
            checked += 1
        }
        XCTAssertEqual(checked, 7, "the script templates changed")
    }

    func testTheCommandOfTheSbarLuaClockIsInsideTheSubstitution() throws {
        let template = try XCTUnwrap(scaffolder.templates(for: .sbarLua).first { $0.id == "clock" })
        let contents = scaffolderContents(for: template, alias: "clock")
        let script = try XCTUnwrap(scriptValue(in: contents))

        let open = try XCTUnwrap(script.range(of: "$("))
        let close = try XCTUnwrap(script.range(of: ")", range: open.upperBound..<script.endIndex))
        let command = unescapedLua(String(script[open.upperBound..<close.lowerBound]))

        XCTAssertEqual(command, "date '+%H:%M'")
    }

    func testTheShellStyleEscapesTheTextOfTheUser() throws {
        let template = try XCTUnwrap(scaffolder.templates(for: .shell).first { $0.id == "static" })

        let withLabel = scaffolder.fileContents(
            template: template,
            alias: "clock",
            position: "right",
            icon: "sf.text.bubble",
            label: "$(whoami)",
            updateFreq: 0
        )
        XCTAssertTrue(withLabel.contains("label=\"\\$(whoami)\""))
        XCTAssertFalse(hasUnescapedSubstitution(withLabel), "the label of the user must not run")

        let withIcon = scaffolder.fileContents(
            template: template,
            alias: "clock",
            position: "right",
            icon: "`whoami`",
            label: "hello",
            updateFreq: 0
        )
        XCTAssertTrue(withIcon.contains("icon=\"\\`whoami\\`\""))
        XCTAssertFalse(hasUnescapedSubstitution(withIcon), "the icon of the user must not run")
    }

    func testTheShellStyleRunsTheCommandOfTheTemplate() throws {
        let template = try XCTUnwrap(scaffolder.templates(for: .shell).first { $0.id == "clock" })
        let contents = scaffolder.fileContents(
            template: template,
            alias: "clock",
            position: "right",
            icon: "sf.clock",
            label: "",
            updateFreq: 60
        )

        XCTAssertTrue(contents.contains("label=\"$(date '+%H:%M')\""))
        XCTAssertTrue(hasUnescapedSubstitution(contents), "the command of the template must run")
    }

    // MARK: - Helpers

    private func scriptValue(in contents: String) -> String? {
        let item = SbarLuaItemParser.items(in: contents).first
        let rawValue = item?.values.first { $0.keyPath == "script" }?.rawValue
        return rawValue.map(SketchyBarValueRules.unquoted)
    }

    /// The text of a Lua string, without the escape of the quotes.
    private func unescapedLua(_ value: String) -> String {
        value.replacingOccurrences(of: "\\'", with: "'")
    }

    /// True when the text holds a command substitution that the shell would
    /// run.
    private func hasUnescapedSubstitution(_ text: String) -> Bool {
        var index = text.startIndex
        while let range = text.range(of: "$(", range: index..<text.endIndex) {
            if range.lowerBound == text.startIndex || text[text.index(before: range.lowerBound)] != "\\" {
                return true
            }
            index = range.upperBound
        }
        return false
    }
}
