import Foundation
@testable import SketchyBarStudio
import XCTest

final class SafeFileReplacerTests: XCTestCase {
    func testContainedChildRejectsDotComponents() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioSafeFileReplacerTests", on: self)

        XCTAssertThrowsError(try SafeFileReplacer().containedChild(named: ".", of: root))
        XCTAssertThrowsError(try SafeFileReplacer().containedChild(named: "..", of: root))

        let child = try SafeFileReplacer().containedChild(named: "Profile", of: root)
        XCTAssertEqual(
            child.path,
            root.appendingPathComponent("Profile", isDirectory: true).standardizedFileURL.path
        )
    }

    func testInstallRollsBackWhenStagedMoveFails() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioSafeFileReplacerTests", on: self)
        let replacer = SafeFileReplacer(
            fileManager: StagedInstallMoveFailingFileManager(),
            appSupportRoot: root.appendingPathComponent("Application Support/SketchyBarStudio")
        )
        let destination = root.appendingPathComponent("dest", isDirectory: true)
        let originalFile = destination.appendingPathComponent("bar.lua")
        try writeTestFile("original\n", to: originalFile)
        let staging = root.appendingPathComponent(".studio-test-\(UUID().uuidString)", isDirectory: true)
        try writeTestFile("staged\n", to: staging.appendingPathComponent("bar.lua"))

        XCTAssertThrowsError(
            try replacer.install(
                stagedItem: staging,
                at: destination,
                keepDisplaced: false,
                displacedPrefix: ".rollback-"
            )
        )

        XCTAssertEqual(try String(contentsOf: originalFile, encoding: .utf8), "original\n")
        let siblings = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertFalse(siblings.contains { $0.lastPathComponent.hasPrefix(".rollback-") })
    }

    func testInstallKeepsDisplacedItemWhenRequested() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioSafeFileReplacerTests", on: self)
        let replacer = SafeFileReplacer(appSupportRoot: root.appendingPathComponent("Application Support/SketchyBarStudio"))
        let destination = root.appendingPathComponent("dest", isDirectory: true)
        try writeTestFile("original\n", to: destination.appendingPathComponent("bar.lua"))
        let staging = root.appendingPathComponent(".staged-\(UUID().uuidString)", isDirectory: true)
        try writeTestFile("staged\n", to: staging.appendingPathComponent("bar.lua"))

        try replacer.install(
            stagedItem: staging,
            at: destination,
            keepDisplaced: true,
            displacedPrefix: "backup-"
        )

        XCTAssertEqual(
            try String(contentsOf: destination.appendingPathComponent("bar.lua"), encoding: .utf8),
            "staged\n"
        )
        let siblings = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let backups = siblings.filter { $0.lastPathComponent.hasPrefix("backup-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(
            try String(contentsOf: backups[0].appendingPathComponent("bar.lua"), encoding: .utf8),
            "original\n"
        )
    }

    func testInstallRemovesDisplacedItemWhenNotKept() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioSafeFileReplacerTests", on: self)
        let replacer = SafeFileReplacer(appSupportRoot: root.appendingPathComponent("Application Support/SketchyBarStudio"))
        let destination = root.appendingPathComponent("dest", isDirectory: true)
        try writeTestFile("original\n", to: destination.appendingPathComponent("bar.lua"))
        let staging = root.appendingPathComponent(".staged-\(UUID().uuidString)", isDirectory: true)
        try writeTestFile("staged\n", to: staging.appendingPathComponent("bar.lua"))

        try replacer.install(
            stagedItem: staging,
            at: destination,
            keepDisplaced: false,
            displacedPrefix: "backup-"
        )

        XCTAssertEqual(
            try String(contentsOf: destination.appendingPathComponent("bar.lua"), encoding: .utf8),
            "staged\n"
        )
        let siblings = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertFalse(siblings.contains { $0.lastPathComponent.hasPrefix("backup-") })
    }
}

private final class StagedInstallMoveFailingFileManager: FileManager, @unchecked Sendable {
    private var hasFailedStagedMove = false

    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if !hasFailedStagedMove, srcURL.lastPathComponent.contains(".studio-test-") {
            hasFailedStagedMove = true
            throw CocoaError(.fileWriteUnknown)
        }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}