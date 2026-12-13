import Foundation
@testable import SketchyBarStudio
import XCTest

final class ConfigDiscoveryTests: XCTestCase {
    // MARK: - Discovery

    func testDiscoverResolvesSymlinksAndReportsEachOriginalOnce() throws {
        let home = try makeHome()
        let realFolder = home.appendingPathComponent("dotfiles/sketchybar-real")
        try writeTestFile("-- config\n", to: realFolder.appendingPathComponent("sketchybarrc"))
        let link = home.appendingPathComponent(".config/sketchybar")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realFolder)

        let otherFolder = home.appendingPathComponent(".dotfiles/sketchybar-alt")
        try writeTestFile("-- config\n", to: otherFolder.appendingPathComponent(".sketchybarrc"))

        let found = ConfigDiscovery.discover(homeDirectory: home, xdgConfigHome: nil)

        XCTAssertEqual(found.count, 2)
        let viaLink = found.first { $0.url == realFolder.resolvingSymlinksInPath().standardizedFileURL }
        XCTAssertNotNil(viaLink)
        XCTAssertEqual(viaLink?.foundVia, link)
        XCTAssertTrue(found.contains { $0.url == otherFolder.resolvingSymlinksInPath().standardizedFileURL })
    }

    func testDiscoverFindsNothingInAnEmptyHome() throws {
        let home = try makeHome()
        XCTAssertTrue(ConfigDiscovery.discover(homeDirectory: home, xdgConfigHome: nil).isEmpty)
    }

    // MARK: - First-launch decision

    func testFirstLaunchAdoptsTheSingleFreshConfig() throws {
        let home = try makeHome()
        let folder = home.appendingPathComponent("dotfiles/sketchybar")
        try writeTestFile("-- config\n", to: folder.appendingPathComponent("init.lua"))
        let found = ConfigDiscovery.discover(homeDirectory: home, xdgConfigHome: nil)

        let action = ConfigDiscovery.firstLaunchAction(found: found, currentRoot: home.appendingPathComponent(".config/sketchybar"))

        XCTAssertEqual(action, .adopt(folder.resolvingSymlinksInPath().standardizedFileURL))
    }

    func testFirstLaunchPromptsWhenSeveralConfigsAreFresh() throws {
        let home = try makeHome()
        try writeTestFile("-- config\n", to: home.appendingPathComponent(".config/sketchybar/init.lua"))
        try writeTestFile("-- config\n", to: home.appendingPathComponent("dotfiles/sketchybar/sketchybarrc"))
        let found = ConfigDiscovery.discover(homeDirectory: home, xdgConfigHome: nil)

        let action = ConfigDiscovery.firstLaunchAction(found: found, currentRoot: home.appendingPathComponent("elsewhere"))

        guard case .prompt(let configs) = action else {
            XCTFail("Expected prompt, got \(action)")
            return
        }
        XCTAssertEqual(configs.count, 2)
    }

    func testFirstLaunchDoesNothingWhenOnlyTheCurrentConfigExists() throws {
        let home = try makeHome()
        let folder = home.appendingPathComponent(".config/sketchybar")
        try writeTestFile("-- config\n", to: folder.appendingPathComponent("init.lua"))
        let found = ConfigDiscovery.discover(homeDirectory: home, xdgConfigHome: nil)

        XCTAssertEqual(ConfigDiscovery.firstLaunchAction(found: found, currentRoot: folder), .none)
    }

    // MARK: - Helpers

    private func makeHome() throws -> URL {
        let testRoot = try makeTestDirectory(prefix: "SketchyBarStudioConfigDiscoveryTests", on: self)
        let home = testRoot.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }
}
