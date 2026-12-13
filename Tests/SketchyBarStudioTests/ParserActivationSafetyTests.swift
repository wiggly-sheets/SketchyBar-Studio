import Foundation
@testable import SketchyBarStudio
import XCTest

final class ParserActivationSafetyTests: XCTestCase {
    func testLuaScannerFindsEveryAssignmentOnCompactLine() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/battery.lua")
        try writeTestFile(
            #"sbar.add("item", "battery", { position = "right", drawing = true })"# + "\n",
            to: fileURL
        )

        let values = LuaConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["position", "drawing"])
        XCTAssertEqual(values.map(\.draftValue), ["right", "true"])
    }

    func testLuaScannerKeepsEscapedQuotesInsideTheValue() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/quote.lua")
        try writeTestFile(
            #"local item = { label = "say \"hello\"", drawing = true }"# + "\n",
            to: fileURL
        )

        let values = LuaConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["label", "drawing"])
        XCTAssertEqual(values.first?.draftValue, #"say \"hello\""#)
    }

    func testLuaSaveRewritesOnlyChangedValues() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/quote.lua")
        let source = #"local item = { label = "say \"hello\"", drawing = true }"# + "\n"
        try writeTestFile(source, to: fileURL)
        let scanner = LuaConfigScanner()
        var values = scanner.scan(fileURL: fileURL)
        let drawingIndex = try XCTUnwrap(values.firstIndex { $0.keyPath == "drawing" })
        values[drawingIndex].draftValue = "false"

        try scanner.save(values: values, to: fileURL, rootURL: root)

        XCTAssertEqual(
            try String(contentsOf: fileURL, encoding: .utf8),
            #"local item = { label = "say \"hello\"", drawing = false }"# + "\n"
        )
    }

    func testLuaSavePreservesQuoteStyleAndExistingEscapesWhenEditingAString() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/quote.lua")
        try writeTestFile(#"label = "say \"hello\" at C:\\tmp""# + "\n", to: fileURL)
        let scanner = LuaConfigScanner()
        var values = scanner.scan(fileURL: fileURL)
        values[0].draftValue = #"say \"bye\" at D:\\work"#

        try scanner.save(values: values, to: fileURL, rootURL: root)

        XCTAssertEqual(
            try String(contentsOf: fileURL, encoding: .utf8),
            #"label = "say \"bye\" at D:\\work""# + "\n"
        )
    }

    func testLuaSaveRejectsSourceChangedSinceScan() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/position.lua")
        try writeTestFile(#"position = "right""# + "\n", to: fileURL)
        let scanner = LuaConfigScanner()
        var values = scanner.scan(fileURL: fileURL)
        values[0].draftValue = "left"
        let externallyEditedSource = "-- changed elsewhere\n" + #"position = "right""# + "\n"
        try writeTestFile(externallyEditedSource, to: fileURL)

        XCTAssertThrowsError(try scanner.save(values: values, to: fileURL, rootURL: root)) { error in
            guard case ConfigSourceSaveError.sourceChanged(let changedURL) = error else {
                return XCTFail("Expected a source-changed conflict, got \(error)")
            }
            XCTAssertEqual(changedURL.standardizedFileURL, fileURL.standardizedFileURL)
        }
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), externallyEditedSource)
    }

    func testShellScannerKeepsEscapedQuotesAndBackslashesInsideTheValue() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/label.sh")
        try writeTestFile(
            #"LABEL="say \"hello\" at C:\\tmp" DRAWING=on"# + "\n",
            to: fileURL
        )

        let values = ShellConfigScanner().scan(fileURL: fileURL)

        XCTAssertEqual(values.map(\.keyPath), ["LABEL", "DRAWING"])
        XCTAssertEqual(values.first?.draftValue, #"say \"hello\" at C:\\tmp"#)
    }

    func testShellSaveRewritesOnlyChangedValues() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/label.sh")
        let source = #"LABEL="say \"hello\" at C:\\tmp" DRAWING=on"# + "\n"
        try writeTestFile(source, to: fileURL)
        let scanner = ShellConfigScanner()
        var values = scanner.scan(fileURL: fileURL)
        let drawingIndex = try XCTUnwrap(values.firstIndex { $0.keyPath == "DRAWING" })
        values[drawingIndex].draftValue = "off"

        try scanner.save(values: values, to: fileURL, rootURL: root)

        XCTAssertEqual(
            try String(contentsOf: fileURL, encoding: .utf8),
            #"LABEL="say \"hello\" at C:\\tmp" DRAWING=false"# + "\n"
        )
    }

    func testShellSaveKeepsSingleQuotesWhenEditing() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/path.sh")
        try writeTestFile(#"LABEL='C:\tmp'"# + "\n", to: fileURL)
        let scanner = ShellConfigScanner()
        var values = scanner.scan(fileURL: fileURL)
        values[0].draftValue = #"D:\work"#

        try scanner.save(values: values, to: fileURL, rootURL: root)

        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), #"LABEL='D:\work'"# + "\n")
    }

    func testShellSaveRejectsSourceChangedSinceScan() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/position.sh")
        try writeTestFile("POSITION=right\n", to: fileURL)
        let scanner = ShellConfigScanner()
        var values = scanner.scan(fileURL: fileURL)
        values[0].draftValue = "left"
        let externallyEditedSource = "# changed elsewhere\nPOSITION=right\n"
        try writeTestFile(externallyEditedSource, to: fileURL)

        XCTAssertThrowsError(try scanner.save(values: values, to: fileURL, rootURL: root)) { error in
            guard case ConfigSourceSaveError.sourceChanged(let changedURL) = error else {
                return XCTFail("Expected a source-changed conflict, got \(error)")
            }
            XCTAssertEqual(changedURL.standardizedFileURL, fileURL.standardizedFileURL)
        }
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), externallyEditedSource)
    }

    func testActivationLookupRequiresAnAnchoredExactLoaderTarget() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/battery.lua")
        try writeTestFile("drawing = true\n", to: fileURL)
        try writeTestFile(
            #"require("items.battery.extra")"# + "\n" +
                #"print('require("items.battery")')"# + "\n" +
                #"if enabled then require("items.battery") end"# + "\n" +
                #"require("items.battery")"# + "\n",
            to: root.appendingPathComponent("init.lua")
        )

        let reference = ConfigActivationService().reference(for: fileURL, rootURL: root)

        XCTAssertEqual(reference?.lineNumber, 4)
    }

    func testActivationLookupDoesNotTreatArbitraryShellScriptsAsEntrypoints() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/battery.lua")
        try writeTestFile("drawing = true\n", to: fileURL)
        try writeTestFile(
            #"source "$CONFIG_DIR/items/battery.lua""# + "\n",
            to: root.appendingPathComponent("scripts/unrelated-helper.sh")
        )

        let reference = ConfigActivationService().reference(for: fileURL, rootURL: root)

        XCTAssertNil(reference)
    }

    func testActivationLookupFollowsHomeAndUppercaseConfigDir() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/battery.lua")
        try writeTestFile("drawing = true\n", to: fileURL)
        let entrypointURL = root.appendingPathComponent("sketchybarrc")
        let service = ConfigActivationService()

        try writeTestFile(#"source "$HOME/.config/sketchybar/items/battery.lua""# + "\n", to: entrypointURL)
        XCTAssertEqual(service.reference(for: fileURL, rootURL: root)?.lineNumber, 1)

        try writeTestFile(#"source "$CONFIG_DIR/items/battery.lua""# + "\n", to: entrypointURL)
        XCTAssertEqual(service.reference(for: fileURL, rootURL: root)?.lineNumber, 1)
    }

    func testDirectionalReorderSwapsLoaderReferencesWithoutMovingSetupCode() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        try writeTestFile("drawing = true\n", to: firstURL)
        try writeTestFile("drawing = true\n", to: secondURL)
        let entrypointURL = root.appendingPathComponent("init.lua")
        try writeTestFile(
            #"require("items.first")"# + "\n" +
                "local shared_setting = true\n" +
                #"require("items.second")"# + "\n",
            to: entrypointURL
        )
        let service = ConfigActivationService()
        let secondReference = try XCTUnwrap(service.reference(for: secondURL, rootURL: root))
        let secondFile = ConfigFile(
            url: secondURL,
            rootURL: root,
            kind: .lua,
            values: [],
            activationReference: secondReference
        )

        try service.moveReference(for: secondFile, direction: .up)

        XCTAssertEqual(
            try String(contentsOf: entrypointURL, encoding: .utf8),
            #"require("items.second")"# + "\n" +
                "local shared_setting = true\n" +
                #"require("items.first")"# + "\n"
        )
    }

    func testBatchReorderUsesLoaderSlotsAndPreservesInterveningCode() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        let thirdURL = root.appendingPathComponent("items/third.lua")
        for url in [firstURL, secondURL, thirdURL] {
            try writeTestFile("drawing = true\n", to: url)
        }
        let entrypointURL = root.appendingPathComponent("init.lua")
        let originalSource = #"require("items.first")"# + "\n" +
            "local shared_setting = true\n" +
            #"require("items.second")"# + "\n" +
            "-- keep this comment in place\n" +
            #"require("items.third")"# + "\n"
        try writeTestFile(originalSource, to: entrypointURL)
        let service = ConfigActivationService()
        let references = service.references(for: [firstURL, secondURL, thirdURL], rootURL: root)
        let files = try [firstURL, secondURL, thirdURL].map { url in
            ConfigFile(
                url: url,
                rootURL: root,
                kind: .lua,
                values: [],
                activationReference: try XCTUnwrap(references[url.path])
            )
        }

        try service.moveReferences(in: files, to: [files[2].id, files[0].id, files[1].id])

        XCTAssertEqual(
            try String(contentsOf: entrypointURL, encoding: .utf8),
            #"require("items.third")"# + "\n" +
                "local shared_setting = true\n" +
                #"require("items.first")"# + "\n" +
                "-- keep this comment in place\n" +
                #"require("items.second")"# + "\n"
        )
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("backups/.sketchybar-studio/init.lua"), encoding: .utf8),
            originalSource
        )
    }

    func testTheLanguageOfTheLoaderPicksTheFileOfTheSameLanguage() throws {
        let luaRoot = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        try writeTestFile(#"require("items.a")"# + "\n", to: luaRoot.appendingPathComponent("init.lua"))
        let luaFile = luaRoot.appendingPathComponent("items/a.lua")
        let shellFile = luaRoot.appendingPathComponent("items/a.sh")
        try writeTestFile("return {}\n", to: luaFile)
        try writeTestFile("sketchybar --add item a right\n", to: shellFile)

        let luaReferences = ConfigActivationService().references(for: [luaFile, shellFile], rootURL: luaRoot)
        XCTAssertNotNil(luaReferences[luaFile.path], "a Lua require must reach the Lua file")
        XCTAssertNil(luaReferences[shellFile.path], "a Lua require must not reach the shell file")

        let shellRoot = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        try writeTestFile(#"source "items/a""# + "\n", to: shellRoot.appendingPathComponent("sketchybarrc"))
        let shellLua = shellRoot.appendingPathComponent("items/a.lua")
        let shellScript = shellRoot.appendingPathComponent("items/a.sh")
        try writeTestFile("return {}\n", to: shellLua)
        try writeTestFile("sketchybar --add item a right\n", to: shellScript)

        let shellReferences = ConfigActivationService().references(for: [shellLua, shellScript], rootURL: shellRoot)
        XCTAssertNil(shellReferences[shellLua.path], "a shell source must not reach the Lua file")
        XCTAssertNotNil(shellReferences[shellScript.path], "a shell source must reach the shell file")
    }

    func testActivationLookupCountsCRLFAndLoneCRLineEndings() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/battery.lua")
        try writeTestFile("drawing = true\n", to: fileURL)
        try writeTestFile(
            "-- first\r\n" + #"require("items.battery")"# + "\r",
            to: root.appendingPathComponent("init.lua")
        )

        let reference = ConfigActivationService().reference(for: fileURL, rootURL: root)

        XCTAssertEqual(reference?.lineNumber, 2)
    }

    func testReorderPreservesCRLFAndLoneCREndings() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let firstURL = root.appendingPathComponent("items/first.lua")
        let secondURL = root.appendingPathComponent("items/second.lua")
        try writeTestFile("drawing = true\n", to: firstURL)
        try writeTestFile("drawing = true\n", to: secondURL)
        let entrypointURL = root.appendingPathComponent("init.lua")
        let service = ConfigActivationService()

        try writeTestFile(
            #"require("items.first")"# + "\r\n" + #"require("items.second")"# + "\r\n",
            to: entrypointURL
        )
        let crlfFile = ConfigFile(
            url: secondURL,
            rootURL: root,
            kind: .lua,
            values: [],
            activationReference: try XCTUnwrap(service.reference(for: secondURL, rootURL: root))
        )
        try service.moveReference(for: crlfFile, direction: .up)
        XCTAssertEqual(
            try String(contentsOf: entrypointURL, encoding: .utf8),
            #"require("items.second")"# + "\r\n" + #"require("items.first")"# + "\r\n"
        )

        try writeTestFile(
            #"require("items.first")"# + "\r" + #"require("items.second")"# + "\r",
            to: entrypointURL
        )
        let crFile = ConfigFile(
            url: secondURL,
            rootURL: root,
            kind: .lua,
            values: [],
            activationReference: try XCTUnwrap(service.reference(for: secondURL, rootURL: root))
        )
        try service.moveReference(for: crFile, direction: .up)
        XCTAssertEqual(
            try String(contentsOf: entrypointURL, encoding: .utf8),
            #"require("items.second")"# + "\r" + #"require("items.first")"# + "\r"
        )
    }

    func testExtensionlessCRLFLuaIsDetectedByTheDetectorAndTheHighlighter() {
        let lua = "-- clock\r\nrequire(\"items.clock\")\r\n"
        let rcURL = URL(fileURLWithPath: "/tmp/sketchybarrc")

        XCTAssertTrue(LuaSourceDetection.isLua(lua))
        XCTAssertTrue(LuaSourceDetection.isLuaFile(at: rcURL, contents: lua))
        XCTAssertEqual(SourceSyntaxHighlighter.language(for: rcURL, contents: lua), .lua)

        let shell = "# clock\r\nsketchybar --set clock label=a\r\n"
        XCTAssertFalse(LuaSourceDetection.isLua(shell))
        XCTAssertFalse(LuaSourceDetection.isLuaFile(at: rcURL, contents: shell))
        XCTAssertEqual(SourceSyntaxHighlighter.language(for: rcURL, contents: shell), .shell)
    }

    func testActivationLookupFindsLoaderInExtensionlessCRLFLuaEntrypoint() throws {
        let root = try makeTestDirectory(prefix: "SketchyBarStudioParserTests", on: self)
        let fileURL = root.appendingPathComponent("items/battery.lua")
        try writeTestFile("drawing = true\n", to: fileURL)
        try writeTestFile(
            "-- first\r\n" + #"require("items.battery")"# + "\r\n",
            to: root.appendingPathComponent("sketchybarrc")
        )

        let reference = ConfigActivationService().reference(for: fileURL, rootURL: root)

        XCTAssertEqual(reference?.lineNumber, 2)
        XCTAssertEqual(reference?.isActive, true)
    }

    func testLuaEscapesConsumeOnlyTheirDigitCount() {
        // A hex escape takes exactly two digits; the rest is literal text.
        XCTAssertTrue(SketchyBarValueRules.hasValidLuaEscapes(#"\x414"#))
        XCTAssertTrue(SketchyBarValueRules.hasValidLuaEscapes(#"\x41"#))
        XCTAssertFalse(SketchyBarValueRules.hasValidLuaEscapes(#"\x4"#))
        XCTAssertFalse(SketchyBarValueRules.hasValidLuaEscapes(#"\x4G"#))

        // A decimal escape takes up to three digits; the rest is literal.
        XCTAssertTrue(SketchyBarValueRules.hasValidLuaEscapes(#"\1234"#))
        XCTAssertTrue(SketchyBarValueRules.hasValidLuaEscapes(#"\25"#))
        XCTAssertFalse(SketchyBarValueRules.hasValidLuaEscapes(#"\256"#))
        XCTAssertFalse(SketchyBarValueRules.hasValidLuaEscapes(#"\9994"#))
    }
}
