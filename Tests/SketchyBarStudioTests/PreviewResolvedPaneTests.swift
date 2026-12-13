import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the preview pane that shows the resolved config.
///
/// The pane shows the config a real Lua interpreter resolved: the values
/// are the values of the config, the types are the types of the config and
/// the order is the order of the load, which is the order of the daemon.
/// The unsaved draft of the app is applied on top of the resolved config.
final class PreviewResolvedPaneTests: LiveValuesTestCase {
    // MARK: - The fixtures

    /// The request of a render of a fixture.
    private func request(of root: URL, drafts: [String: String] = [:]) -> BarRenderRequest {
        BarRenderRequest(files: files(of: root, drafts: drafts),
                         root: root,
                         displayWidthPoints: 480,
                         displayHeightPoints: 25)
    }

    /// The plan the pane shows for a fixture.
    private func plan(of root: URL, drafts: [String: String] = [:]) -> BarRenderPlan {
        BarRendererService.plan(for: request(of: root, drafts: drafts))
    }

    /// A copy of a fixture in a temporary directory.
    ///
    /// The tests that follow a change of a file of the config change the
    /// copy, so the fixture of the tree is never touched.
    private func copyOfFixture(_ name: String) throws -> URL {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("SketchyBarStudioResolvedPaneTests")
            .appendingPathComponent(UUID().uuidString)
        let root = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture(name), to: root)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: parent)
        }
        return root
    }

    // MARK: - The resolved config

    /// Every item of the resolved config knows the file that declared it
    /// and the number of the declaration inside that file.
    func testEveryItemKnowsTheFileThatDeclaredIt() throws {
        let plan = self.plan(of: fixture("lua-resolve"))

        let clock = try XCTUnwrap(plan.items.first { $0.alias == "clock" })
        XCTAssertEqual(clock.origin?.file, "items.lua")
        XCTAssertEqual(clock.origin?.index, 0)

        let extra = try XCTUnwrap(plan.items.first { $0.alias == "extra" })
        XCTAssertEqual(extra.origin?.file, "extra.lua")
        XCTAssertEqual(extra.origin?.index, 0)
    }

    // MARK: - The draft on top of the resolved config

    /// The draft of the second file lands on the item of the second file.
    ///
    /// The two files of the fixture declare one item each, so a draft that
    /// lands on the wrong item is a draft that lands on the item of
    /// another file.
    func testTheDraftOfTheSecondFileLandsOnTheSecondItem() throws {
        let root = fixture("lua-draft-two-files")
        let draft = """
        sbar.add("item", "second", {
        \tposition = "right",
        \tlabel = { string = "drafted" },
        })
        """

        let plan = self.plan(of: root, drafts: ["second.lua": draft])

        XCTAssertEqual(planValue(plan, "second", "label.string"), "drafted",
                       "the draft belongs to the item of the second file")
        XCTAssertEqual(planValue(plan, "first", "label.string"), "first",
                       "the draft of the second file must not land on the item of the first file")
    }

    /// The draft of the second item of a file lands on the second item.
    ///
    /// The file of the fixture declares two items, so a draft that lands on
    /// the wrong item is a draft that lands on the first one.
    func testTheDraftOfTheSecondItemLandsOnTheSecondItem() throws {
        let root = fixture("lua-draft-two-items")
        let draft = """
        sbar.add("item", "one", {
        \tposition = "left",
        \tlabel = { string = "one" },
        })

        sbar.add("item", "two", {
        \tposition = "right",
        \tlabel = { string = "drafted" },
        })
        """

        let plan = self.plan(of: root, drafts: ["items.lua": draft])

        XCTAssertEqual(planValue(plan, "two", "label.string"), "drafted",
                       "the draft belongs to the second item of the file")
        XCTAssertEqual(planValue(plan, "one", "label.string"), "one",
                       "the draft of the second item must not land on the first one")
    }

    /// A draft that is an expression keeps the value of the resolved config,
    /// and the pane says so.
    ///
    /// The app cannot run the draft, so it cannot read the value of an
    /// expression. The value of the resolved config is the value of the
    /// config on the disk, and the user is told that the edit is not
    /// shown.
    func testADraftThatIsAnExpressionKeepsTheResolvedValue() throws {
        let root = fixture("lua-draft-expression")
        let draft = """
        sbar.add("item", "clock", {
        \tposition = "right",
        \tlabel = { string = "10:00" },
        \ticon = { color = colors.red },
        })
        """

        let plan = self.plan(of: root, drafts: ["items.lua": draft])

        XCTAssertEqual(planValue(plan, "clock", "icon.color"), "0xff00ff00",
                       "the value of the resolved config has to stay")
        XCTAssertTrue(plan.warnings.contains { $0.contains("is an expression") },
                      "the pane has to say that the edit is not shown")
        XCTAssertTrue(plan.warnings.contains { $0.contains("cannot show your edit") },
                      "the pane has to say that the edit is not shown")
    }

    /// A value the draft adds that the app cannot read is reported too.
    ///
    /// The app cannot run the draft, so it cannot read an expression. The
    /// resolved config has no value for that key, so the pane cannot show
    /// the edit and has to say so instead of dropping it without a word.
    func testADraftThatAddsAnUnreadableValueIsReported() throws {
        let root = fixture("lua-draft-two-items")
        let draft = """
        sbar.add("item", "one", {
        \tposition = "left",
        \tlabel = { string = "one" },
        })

        sbar.add("item", "two", {
        \tposition = "right",
        \tlabel = { string = "two" },
        \ticon = { color = colors.red },
        })
        """

        let plan = self.plan(of: root, drafts: ["items.lua": draft])

        XCTAssertTrue(plan.warnings.contains { $0.contains("'icon.color'") },
                      "the pane has to name the value it cannot show")
        XCTAssertNil(planValue(plan, "two", "icon.color"),
                     "the app cannot read the expression, so the preview cannot show the value")
    }

    /// A draft of an item that the resolved config does not have is
    /// reported.
    ///
    /// The item was typed after the config was resolved, so the preview
    /// cannot show it. The user has to know that the item is missing.
    func testADraftOfAnItemTheResolverDidNotProduceIsReported() throws {
        let root = fixture("lua-draft-two-items")
        let draft = """
        sbar.add("item", "one", {
        \tposition = "left",
        \tlabel = { string = "one" },
        })

        sbar.add("item", "two", {
        \tposition = "right",
        \tlabel = { string = "two" },
        })

        sbar.add("item", "three", {
        \tposition = "center",
        \tlabel = { string = "three" },
        })
        """

        let plan = self.plan(of: root, drafts: ["items.lua": draft])

        XCTAssertEqual(aliases(plan), ["one", "two"],
                       "the item the resolver did not produce cannot be shown")
        XCTAssertTrue(plan.warnings.contains { $0.contains("'three'") },
                      "the pane has to name the item the preview cannot show")
    }

    /// A file that declares its items in a loop does not line up.
    ///
    /// The calls of the file run twice, so the number of a declaration of
    /// the file is not the number of the calls of the file. The name of the
    /// item names the declaration then, so the draft lands on the item it
    /// belongs to and on no other one.
    func testADraftOfAFileThatDeclaresItsItemsInALoadLandsOnTheRightItem() throws {
        let root = fixture("lua-draft-loop")
        let draft = """
        for index = 1, 2 do
        \tsbar.add("item", "looped", {
        \t\tposition = "left",
        \t\tlabel = { string = "loop" },
        \t})
        end

        sbar.add("item", "last", {
        \tposition = "right",
        \tlabel = { string = "drafted" },
        })
        """

        let plan = self.plan(of: root, drafts: ["items.lua": draft])

        XCTAssertEqual(planValue(plan, "last", "label.string"), "drafted",
                       "the draft belongs to the item 'last'")
        XCTAssertEqual(planValue(plan, "looped", "label.string"), "loop",
                       "the draft must not land on the item of the loop")
    }

    /// A file of the config that changed on disk is resolved again.
    ///
    /// The resolution is only reused while the files on disk are the same,
    /// so an edit of the config on disk reaches the bar.
    func testAFileThatChangedOnDiskIsResolvedAgain() throws {
        let root = try copyOfFixture("lua-resolve")

        XCTAssertEqual(planValue(self.plan(of: root), "clock", "label.string"),
                       "10:00 Liga SFMono Nerd Font")

        let settings = root.appendingPathComponent("settings.lua")
        let text = try String(contentsOf: settings, encoding: .utf8)
        try text
            .replacingOccurrences(of: "Liga SFMono Nerd Font", with: "A Shorter Font")
            .write(to: settings, atomically: true, encoding: .utf8)

        XCTAssertEqual(planValue(self.plan(of: root), "clock", "label.string"),
                       "10:00 A Shorter Font",
                       "a file that changed on disk has to be resolved again")
    }

    // MARK: - The fallback

    /// A shell config keeps the path of the parser, and the pane says why.
    ///
    /// The config has no Lua entrypoint, so the parser is the only path
    /// for it. The values on the bar are the values the parser can read,
    /// and the pane has to say that instead of showing them as the values
    /// of the config.
    func testAShellConfigKeepsThePathOfTheParser() throws {
        let root = fixture("lua-shell")
        let plan = self.plan(of: root)

        XCTAssertEqual(aliases(plan), ["shell"],
                       "the parser reads the item of the shell config")
        XCTAssertEqual(planValue(plan, "shell", "label"), "shell")
        XCTAssertTrue(plan.warnings.contains { $0.contains("not resolved with Lua") },
                      "the pane has to say that the config was not resolved")
        XCTAssertTrue(plan.warnings.contains { $0.contains("no Lua entrypoint") },
                      "the pane has to name the reason the config was not resolved")
    }

    /// A config that is not open is rendered in the order of its files when
    /// it cannot be resolved with Lua, and the pane says so.
    ///
    /// A config that a Lua interpreter resolves is rendered in the order of
    /// the load, which is the order of the daemon, so the warning is not
    /// shown for it.
    @MainActor
    func testTheOrderWarningIsOnlyForAConfigThatCannotBeResolved() throws {
        let store = try makeTestStore(configRoot: fixture("lua-resolve"))

        let loadOrderRoot = fixture("lua-load-order")
        store.addConfig(name: "LoadOrder", path: loadOrderRoot.path, selectAfterAdd: false)
        let loadOrder = try XCTUnwrap(store.configs.first { $0.name == "LoadOrder" })

        XCTAssertFalse(store.barRenderWarnings(for: .config(loadOrder.id))
            .contains { $0.contains("file order") },
                       "a config that a Lua interpreter resolves is rendered in the order of the load")

        let shellRoot = fixture("lua-shell")
        store.addConfig(name: "Shell", path: shellRoot.path, selectAfterAdd: false)
        let shell = try XCTUnwrap(store.configs.first { $0.name == "Shell" })

        // The config of the shell has no Lua entrypoint, so the parser
        // reads it and the items follow the order of the files.
        XCTAssertTrue(store.barRenderWarnings(for: .config(shell.id))
            .contains { $0.contains("file order") },
                      "a config that cannot be resolved with Lua is rendered in file order")
    }

    // MARK: - The live values

    /// The render draws the resolved config, and not the plan of the
    /// parser.
    ///
    /// The fixture of the test declares a graph and a bracket. The parser
    /// of the app reads no type of item, so the plan of the parser holds
    /// the plain items only. The render holds the graph and the bracket,
    /// so it draws the resolved config.
    func testTheRenderDrawsTheResolvedConfig() async throws {
        let result = try await BarRendererService.shared.render(request(of: fixture("lua-item-types")))

        XCTAssertNotNil(result.itemRects["cpu"], "the graph of the config must be in the render")
        XCTAssertNotNil(result.itemRects["group"], "the bracket of the config must be in the render")
    }

    /// The value of a script is not overwritten by the resolved config.
    ///
    /// The script of the item of the fixture moves the item to the right of
    /// the bar. The resolved config puts the item on the left, so the item
    /// is on the right of the bar only when the value of the script wins.
    func testTheValueOfTheScriptIsNotOverwrittenByTheResolvedPlan() async throws {
        let root = fixture("lua-live-values")

        let result = try await BarRendererService.shared.render(request(of: root))
        let rect = try XCTUnwrap(result.itemRects["clock"], "the item must have a rectangle")
        let frame = try XCTUnwrap(result.barFrame, "the bar must have a frame")

        XCTAssertGreaterThan(rect.midX, frame.midX,
                             "the value of the script has to win over the value of the resolved config")
    }

    // MARK: - Several bars

    /// A config with a top bar and a bottom bar renders both bars; the
    /// result carries one image per bar declaration, in declaration
    /// order, and the bottom bar's frame sits below the top bar's frame
    /// on the display. The item is drawn on both bars, at the place each
    /// bar's layout puts it.
    func testTwoBarDeclarationsRenderStacked() async throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("SketchyBarStudioDualBarTests")
            .appendingPathComponent(UUID().uuidString)
        let root = parent.appendingPathComponent("dual-bar", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: parent)
        }
        try #"\n        sbar = require("sketchybar")\n        sbar.bar({ position = "top", height = 25 })\n        sbar.bar({ position = "bottom", height = 25 })\n        sbar.add("item", "clock", { position = "left", label = { string = "12:00" } })\n        "#.write(to: root.appendingPathComponent("init.lua"), atomically: true, encoding: .utf8)

        let request = BarRenderRequest(files: files(of: root),
                                       root: root,
                                       displayWidthPoints: 480,
                                       displayHeightPoints: 100)
        let result = try await BarRendererService.shared.render(request)

        XCTAssertEqual(result.bars.count, 2, "both bar declarations must render")
        let top = try XCTUnwrap(result.bars.first)
        let bottom = try XCTUnwrap(result.bars.last)
        let topFrame = try XCTUnwrap(top.frame)
        let bottomFrame = try XCTUnwrap(bottom.frame)
        XCTAssertEqual(topFrame.origin.y, 0, accuracy: 0.001)
        XCTAssertEqual(bottomFrame.origin.y, 75, accuracy: 0.001)
        XCTAssertEqual(topFrame.height, 25, accuracy: 0.001)
        XCTAssertEqual(bottomFrame.height, 25, accuracy: 0.001)
        XCTAssertGreaterThan(top.image.height, 0)
        XCTAssertGreaterThan(bottom.image.height, 0)
        XCTAssertNotNil(top.relativeRects["clock"], "the item must be laid out on the top bar")
        XCTAssertNotNil(bottom.relativeRects["clock"], "the item must be laid out on the bottom bar")
    }

    /// A bar on the left of the display is vertical: its frame is taller
    /// than it is wide, so the simulation pane scrolls it sideways
    /// content instead of squashing it into a strip.
    func testVerticalBarHasATallFrame() async throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("SketchyBarStudioVerticalBarTests")
            .appendingPathComponent(UUID().uuidString)
        let root = parent.appendingPathComponent("vertical-bar", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: parent)
        }
        try #"\n        sbar = require("sketchybar")\n        sbar.bar({ position = "left", height = 25 })\n        sbar.add("item", "clock", { position = "top", label = { string = "12:00" } })\n        "#.write(to: root.appendingPathComponent("init.lua"), atomically: true, encoding: .utf8)

        let request = BarRenderRequest(files: files(of: root),
                                       root: root,
                                       displayWidthPoints: 480,
                                       displayHeightPoints: 100)
        let result = try await BarRendererService.shared.render(request)

        let bar = try XCTUnwrap(result.bars.first)
        let frame = try XCTUnwrap(bar.frame)
        XCTAssertGreaterThan(frame.height, frame.width)
        XCTAssertEqual(frame.height, 100, accuracy: 0.001)
    }
}
