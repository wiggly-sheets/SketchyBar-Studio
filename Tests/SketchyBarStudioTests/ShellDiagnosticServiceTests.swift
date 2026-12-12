import Foundation
@testable import SketchyBarStudio
import XCTest

final class ShellDiagnosticServiceTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = try makeTestDirectory(prefix: "ShellDiagnosticServiceTests", on: self)
    }

    func testDuplicateAliasInOneShellFileIsReportedOnce() throws {
        let file = tempDir.appendingPathComponent("sketchybarrc")
        let contents = """
        sketchybar --add item clock right
        sketchybar --add item clock left
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let diagnostics = ConfigValidator().validate(rootURL: tempDir)

        let duplicates = diagnostics.filter { $0.kind == .duplicateAlias }
        XCTAssertEqual(duplicates.count, 1)
        XCTAssertEqual(duplicates.first?.keyPath, "clock")
        XCTAssertEqual(duplicates.first?.severity, .error)
        XCTAssertEqual(
            Set(diagnostics.map(\.id)).count,
            diagnostics.count,
            "the diagnostics must not share an id"
        )
    }

    func testDetectsMissingLabelWhenItemIsSetWithoutAdd() throws {
        let file = tempDir.appendingPathComponent("sketchybarrc")
        let contents = """
        sketchybar --set clock label="10:00"
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let diagnostics = service.diagnose(file: file, root: tempDir)

        let missing = diagnostics.filter { $0.kind == .missingLabel }
        XCTAssertTrue(missing.contains { $0.keyPath == "clock" })
    }

    func testDetectsItemAddedWithoutPosition() throws {
        let file = tempDir.appendingPathComponent("sketchybarrc")
        let contents = """
        sketchybar --add item clock
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let diagnostics = service.diagnose(file: file, root: tempDir)

        let missing = diagnostics.filter { $0.kind == .missingLabel }
        XCTAssertTrue(missing.contains { $0.keyPath == "clock" })
    }

    func testDetectsMissingScriptFile() throws {
        let file = tempDir.appendingPathComponent("sketchybarrc")
        let contents = """
        sketchybar --add item clock right
        sketchybar --set clock script="nonexistent.sh"
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let diagnostics = service.diagnose(file: file, root: tempDir)

        let missingFile = diagnostics.filter { $0.kind == .missingFile }
        XCTAssertEqual(missingFile.count, 1)
        XCTAssertEqual(missingFile.first?.keyPath, "script")
    }

    func testIgnoresScriptWithDynamicPath() throws {
        let file = tempDir.appendingPathComponent("sketchybarrc")
        let contents = """
        sketchybar --add item clock right
        sketchybar --set clock script="$PLUGIN_DIR/clock.sh"
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let diagnostics = service.diagnose(file: file, root: tempDir)

        let missingFile = diagnostics.filter { $0.kind == .missingFile }
        XCTAssertEqual(missingFile.count, 0)
    }

    func testDetectsBrokenLoaderLine() throws {
        let file = tempDir.appendingPathComponent("sketchybarrc")
        let contents = """
        source nonexistent_items.sh
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let diagnostics = service.diagnose(file: file, root: tempDir)

        let brokenLoaders = diagnostics.filter { $0.kind == .brokenLoader }
        XCTAssertEqual(brokenLoaders.count, 1)
        XCTAssertEqual(brokenLoaders.first?.keyPath, "nonexistent_items.sh")
    }

    func testConfigDirLoaderResolvesAgainstConfigRoot() throws {
        // Changed from the old dynamic-path test: $CONFIG_DIR is a config
        // location variable LoaderTarget strips, and the graph resolves
        // the rest against the config root. One answer for both services:
        // a missing file under $CONFIG_DIR is broken, a present file is
        // not. Variables other than the config location ones stay
        // external and unreported.
        let file = tempDir.appendingPathComponent("sketchybarrc")
        let contents = """
        source "$CONFIG_DIR/items/clock.sh"
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let missing = service.diagnose(file: file, root: tempDir)
            .filter { $0.kind == .brokenLoader }
        XCTAssertEqual(missing.count, 1)
        XCTAssertEqual(missing.first?.keyPath, "$CONFIG_DIR/items/clock.sh")

        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("items"), withIntermediateDirectories: true)
        try "echo hi\n".write(
            to: tempDir.appendingPathComponent("items/clock.sh"), atomically: true, encoding: .utf8)

        let present = service.diagnose(file: file, root: tempDir)
        XCTAssertTrue(present.filter { $0.kind == .brokenLoader }.isEmpty)
    }

    func testQuotedAndBashLoaderLinesResolveAgainstConfigRoot() throws {
        // Quotes are stripped and the target resolves from the config
        // root, not from the loader file folder. The bash form is a
        // loader line too. A non-config variable stays unreported.
        let itemsDir = tempDir.appendingPathComponent("items")
        try FileManager.default.createDirectory(at: itemsDir, withIntermediateDirectories: true)
        let file = itemsDir.appendingPathComponent("loader.sh")
        let contents = """
        source "items/clock.sh"
        bash items/missing.sh
        source "$PLUGIN_DIR/never.sh"
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)
        try "echo hi\n".write(
            to: itemsDir.appendingPathComponent("clock.sh"), atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let broken = service.diagnose(file: file, root: tempDir)
            .filter { $0.kind == .brokenLoader }

        XCTAssertEqual(broken.count, 1)
        XCTAssertEqual(broken.first?.keyPath, "items/missing.sh")
    }

    func testLoaderTargetEscapingTheRootIsNotABrokenLoader() throws {
        let root = tempDir.appendingPathComponent("config")
        let file = root.appendingPathComponent("sketchybarrc")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "source items/../../outside.sh\n".write(to: file, atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let missing = service.diagnose(file: file, root: root)
            .filter { $0.kind == .brokenLoader }
        XCTAssertTrue(missing.isEmpty)

        try "echo outside\n".write(
            to: tempDir.appendingPathComponent("outside.sh"), atomically: true, encoding: .utf8)
        let existing = service.diagnose(file: file, root: root)
            .filter { $0.kind == .brokenLoader }
        XCTAssertTrue(existing.isEmpty)
    }

    func testBrokenLoaderLineNumberAccountsForCRLF() throws {
        let file = tempDir.appendingPathComponent("sketchybarrc")
        let contents = "# comment\r\n\r\nsource missing_items.sh\r\n"
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let broken = ShellDiagnosticService().diagnose(file: file, root: tempDir)
            .filter { $0.kind == .brokenLoader }

        XCTAssertEqual(broken.count, 1)
        XCTAssertEqual(broken.first?.line, 3)
    }

    func testDetectsNoSketchyBarCommand() throws {
        let file = tempDir.appendingPathComponent("helper.sh")
        let contents = """
        echo "Just a helper script"
        """
        try contents.write(to: file, atomically: true, encoding: .utf8)

        let service = ShellDiagnosticService()
        let diagnostics = service.diagnose(file: file, root: tempDir)

        let missing = diagnostics.filter { $0.kind == .missingLabel }
        XCTAssertTrue(missing.contains { $0.title == "No SketchyBar command" })
    }

    func testCrossFileDuplicateAliasWithConfigValidator() throws {
        let file1 = tempDir.appendingPathComponent("sketchybarrc")
        let contents1 = """
        sketchybar --add item battery right
        """
        try contents1.write(to: file1, atomically: true, encoding: .utf8)

        let file2 = tempDir.appendingPathComponent("items/battery.sh")
        let contents2 = """
        sketchybar --add item battery left
        """
        try FileManager.default.createDirectory(at: tempDir.appendingPathComponent("items"), withIntermediateDirectories: true)
        try contents2.write(to: file2, atomically: true, encoding: .utf8)

        let diagnostics = ConfigValidator().validate(rootURL: tempDir)

        let duplicates = diagnostics.filter { $0.kind == .duplicateAlias && $0.keyPath == "battery" }
        XCTAssertEqual(duplicates.count, 1)
    }

    func testItemClonerWorksWithShellConfig() throws {
        let contents = """
        sketchybar --add item clock right
        sketchybar --set clock label="10:00"
        """

        let cloner = ItemCloner()
        let alias = cloner.sourceAlias(in: contents)
        XCTAssertEqual(alias, "clock")

        let cloned = cloner.clonedContents(of: contents, newAlias: "clock_2")
        XCTAssertTrue(cloned.contains("--add item clock_2 right"))
    }

    func testDuplicateFinderFindsShellDuplicates() throws {
        let itemsDir = tempDir.appendingPathComponent("items")
        try FileManager.default.createDirectory(at: itemsDir, withIntermediateDirectories: true)

        let file1 = itemsDir.appendingPathComponent("item1.sh")
        let contents1 = """
        sketchybar --add item one right
        sketchybar --set one icon.font.size=12 label.color=0xffffffff
        """
        try contents1.write(to: file1, atomically: true, encoding: .utf8)

        let file2 = itemsDir.appendingPathComponent("item2.sh")
        let contents2 = """
        sketchybar --add item two right
        sketchybar --set two icon.font.size=12 label.color=0xffffffff
        """
        try contents2.write(to: file2, atomically: true, encoding: .utf8)

        let finder = DuplicateFinder()
        let pairs = finder.pairs(in: finder.signatures(in: tempDir), threshold: 0.8)

        XCTAssertFalse(pairs.isEmpty)
    }
}