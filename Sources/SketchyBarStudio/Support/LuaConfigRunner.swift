import Foundation
import CLua

/// Runs the Lua of a config in a sandbox and reads what it declares.
///
/// The runner resolves the values a parser cannot: a colour that comes
/// from a table, a font that a local function builds, a name that an
/// expression computes. It runs the Lua of the config in the app, with
/// the app's rights, and it never writes to the config.
///
/// The sandbox is a GUARD, NOT A SECURITY BOUNDARY. The rules below cut
/// the ways a config can reach the machine (a shell, a write, a C
/// module), and they keep a broken config from taking the app with it,
/// but a determined script can still find a way out of a Lua sandbox.
/// The config is the config of the user, so this is a guard against
/// accidents and not against an attacker.
enum LuaConfigRunner {
    /// The memory the sandbox may use. A run that needs more fails with a
    /// Lua error instead of taking the machine with it.
    static let memoryLimitBytes = 64 * 1024 * 1024

    /// The time one run may take. A run that needs longer fails with a
    /// Lua error instead of hanging the app.
    static let timeoutSeconds: Double = 2.0

    /// One property of the config, with the value the daemon would get.
    struct ResolvedProperty: Hashable {
        /// The key path of the property, such as `icon.font.size`.
        let key: String
        /// The Lua type of the value: `string`, `number` or `boolean`.
        let type: String
        /// The text of the value, the way the daemon receives it.
        let text: String
    }

    /// One item of the config.
    struct ResolvedItem: Hashable {
        /// The name of the item, such as `clock`.
        let alias: String
        /// The type of the item, such as `item` or `bracket`.
        let type: String
        /// The trailing argument of the add command: the width of a graph
        /// and of a slider, the diameter of a ring, the members of a
        /// bracket.
        let argument: String?
        /// The file that declared the item, relative to the root of the
        /// config, such as `items/left/apple.lua`.
        let file: String
        /// The number of the declaration inside that file. The shim counts
        /// the calls of `sbar.add` of the file, and so does the parser of
        /// the app, so the number and the file name the same declaration
        /// on both sides.
        let index: Int
        /// The properties of the item, in the order of the load.
        let properties: [ResolvedProperty]
    }

    /// Everything a run resolved.
    struct ResolvedConfig: Hashable {
        /// The items of the bar, in the order they were added.
        let items: [ResolvedItem]
        /// The properties of the default item.
        let defaults: [ResolvedProperty]
        /// The properties of the bar.
        let bar: [ResolvedProperty]
        /// The properties of every `sbar.bar` declaration, in call order.
        /// Empty when the shim wrote none (an older result).
        let bars: [[ResolvedProperty]]
        /// The problems of the run.
        let warnings: [String]
        /// The name of the file that was run, such as `init.lua`. The
        /// daemon runs the config file through the shell, so the file the
        /// preview runs is a guess, and the user has to know which file it
        /// was.
        let entrypoint: String
    }

    /// Why a run failed.
    enum Failure: Error, CustomStringConvertible {
        /// The state of Lua could not be created.
        case cannotStart
        /// The config failed.
        case failed(String)
        /// The config ran longer than the deadline.
        case timedOut(String)
        /// The result of the run could not be read.
        case unreadable(String)

        var description: String {
            switch self {
            case .cannotStart:
                return "the Lua interpreter could not start"
            case .failed(let message):
                return message
            case .timedOut(let message):
                return message
            case .unreadable(let message):
                return message
            }
        }

        /// True when the failure is a timeout. Timeout failures are cached
        /// to avoid hammering the sandbox on every keystroke.
        var isTimeout: Bool {
            if case .timedOut = self { return true }
            return false
        }
    }

    /// The file that starts the config.
    ///
    /// SketchyBar runs the config file through the shell
    /// (`exec_config_file`, `src/hotload.c`), so the kernel honours the
    /// shebang of the file: a `#!/usr/bin/env lua` `sketchybarrc` runs
    /// under Lua. The runner cannot run a shell script, so it runs the
    /// `sketchybarrc` when that file is Lua, and the `init.lua` of the
    /// config otherwise.
    ///
    /// It is nil when the config has no Lua entrypoint. A shell config
    /// cannot be resolved this way, and the parser path stays for it.
    static func entrypoint(in root: URL) -> URL? {
        for name in ConfigEntrypoints.luaNamesInPriorityOrder {
            let url = root.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            // A `.lua` file is Lua whatever its contents, so an
            // unreadable `init.lua` stays the entrypoint, as before;
            // an unreadable extensionless file reads as empty and
            // therefore not Lua.
            let contents = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if LuaSourceDetection.isLuaFile(at: url, contents: contents) {
                return url
            }
        }

        return nil
    }

    /// Serializes the runs, because a run changes the working directory of
    /// the whole process.
    private static let runLock = NSLock()

    /// Runs the config and reads what it declares.
    ///
    /// The run never writes: it reads the files of the config and it
    /// reads the files the config reads.
    static func resolve(configRoot root: URL, entrypoint: URL) throws -> ResolvedConfig {
        // Every run changes the working directory of the process, so two
        // runs never overlap: their restores would interleave and leave the
        // app in the root of a config.
        runLock.lock()
        defer { runLock.unlock() }

        // The daemon runs the config with the directory of the config as
        // the working directory (`exec_config_file`, `src/hotload.c`), so
        // a relative path of the config means the same thing in the
        // preview as in the daemon.
        let workingDirectory = FileManager.default.currentDirectoryPath
        guard FileManager.default.changeCurrentDirectoryPath(root.path) else {
            throw Failure.failed("the working directory could not be changed to \(root.path)")
        }
        defer { FileManager.default.changeCurrentDirectoryPath(workingDirectory) }

        guard let state = clua_create(memoryLimitBytes, timeoutSeconds) else {
            throw Failure.cannotStart
        }
        defer { clua_destroy(state) }

        var error = [CChar](repeating: 0, count: 4096)

        root.path.withCString { rootPointer in
            "CLUA_ROOT".withCString { namePointer in
                clua_set_global_string(state, namePointer, rootPointer)
            }
        }
        LuaSketchyBarShim.source.withCString { sourcePointer in
            "CLUA_SHIM".withCString { namePointer in
                clua_set_global_string(state, namePointer, sourcePointer)
            }
        }

        let sandbox = LuaConfigSandbox.source.withCString { sourcePointer in
            "=sandbox".withCString { chunkPointer in
                clua_run_string(state, sourcePointer, chunkPointer, &error, error.count)
            }
        }
        guard sandbox == 0 else {
            throw Failure.failed(message(of: error))
        }

        // The entrypoint is the file that is being run, so the items it
        // declares belong to it.
        entrypoint.lastPathComponent.withCString { namePointer in
            clua_set_global_string(state, "__CLUA_MODULE__", namePointer)
        }

        let run = entrypoint.path.withCString { pathPointer in
            "=config".withCString { chunkPointer in
                clua_run_file(state, pathPointer, chunkPointer, &error, error.count)
            }
        }
        guard run == 0 else {
            if clua_timed_out(state) != 0 {
                throw Failure.timedOut(message(of: error))
            }
            throw Failure.failed(message(of: error))
        }

        let finished = "__CLUA_RESULT__ = __CLUA_SHIM__.result()".withCString { sourcePointer in
            "=result".withCString { chunkPointer in
                clua_run_string(state, sourcePointer, chunkPointer, &error, error.count)
            }
        }
        guard finished == 0 else {
            throw Failure.failed(message(of: error))
        }

        guard let json = "__CLUA_RESULT__".withCString({ namePointer in
            clua_global_string(state, namePointer)
        }) else {
            throw Failure.unreadable("the Lua config produced no result")
        }

        return try decode(String(cString: json), configRoot: root, entrypoint: entrypoint)
    }

    /// The message of a failed run.
    private static func message(of error: [CChar]) -> String {
        let text = String(cString: error)
        return text.isEmpty ? "the Lua config failed" : text
    }

    /// Reads the JSON document of the shim.
    ///
    /// The shim writes every field of an item and of a property, so a
    /// missing or mistyped field is a broken result, not a value to
    /// invent: an invented alias, type or index would name a declaration
    /// that never happened. Only two kept defaults stay, both fields the
    /// shim itself may leave empty: `argument` is null for most items
    /// (kept as nil), and `file` is "" when the shim does not know the
    /// module that declared the item (kept as a present empty string;
    /// a missing `file` still fails).
    static func decode(_ json: String, configRoot: URL, entrypoint: URL) throws -> ResolvedConfig {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data),
              let document = root as? [String: Any] else {
            throw Failure.unreadable("the result of the Lua config is not a JSON document")
        }

        guard let rawItems = document["items"] as? [[String: Any]] else {
            throw Failure.unreadable("the result of the Lua config is malformed: items has no valid value")
        }
        // The types the shim emits: it refuses every other `sbar.add`.
        let supportedTypes: Set<String> = ["item", "alias", "space", "event", "slider", "graph", "bracket"]
        var items: [ResolvedItem] = []
        for (position, entry) in rawItems.enumerated() {
            let path = "items[\(position)]"
            let alias = try requiredString(in: entry, key: "alias", path: path, allowEmpty: false)
            let type = try requiredString(in: entry, key: "type", path: path, allowEmpty: false)
            guard supportedTypes.contains(type) else {
                throw Failure.unreadable("the result of the Lua config is malformed: \(path).type has no valid value")
            }
            let argument: String?
            if let rawArgument = entry["argument"] {
                if rawArgument is NSNull {
                    argument = nil
                } else if let text = rawArgument as? String {
                    argument = text
                } else {
                    throw Failure.unreadable("the result of the Lua config is malformed: \(path).argument has no valid value")
                }
            } else {
                argument = nil
            }
            let file = try requiredString(in: entry, key: "file", path: path, allowEmpty: true)
            guard let index = entry["index"] as? Int, index >= 0 else {
                throw Failure.unreadable("the result of the Lua config is malformed: \(path).index has no valid value")
            }
            items.append(ResolvedItem(
                alias: alias,
                type: type,
                argument: argument,
                file: file,
                index: index,
                properties: try properties(of: entry["properties"], path: "\(path).properties")
            ))
        }

        var warnings = try requiredStringList(document["warnings"], path: "warnings")
        warnings += readWarnings(for: try requiredStringList(document["reads"], path: "reads"), in: configRoot)

        return ResolvedConfig(
            items: items,
            defaults: try properties(of: document["defaults"], path: "defaults"),
            bar: try properties(of: document["bar"], path: "bar"),
            bars: ((document["bars"] as? [Any]) ?? []).map { (try? properties(of: $0, path: "bars")) ?? [] },
            warnings: warnings,
            entrypoint: entrypoint.lastPathComponent
        )
    }

    /// A string field the shim always writes, with the field path in the
    /// error when the value is absent, mistyped, or unexpectedly empty.
    private static func requiredString(
        in entry: [String: Any],
        key: String,
        path: String,
        allowEmpty: Bool
    ) throws -> String {
        guard let value = entry[key] as? String, allowEmpty || !value.isEmpty else {
            throw Failure.unreadable("the result of the Lua config is malformed: \(path).\(key) has no valid value")
        }
        return value
    }

    /// A list of strings the shim always writes.
    private static func requiredStringList(_ value: Any?, path: String) throws -> [String] {
        guard let list = value as? [String] else {
            throw Failure.unreadable("the result of the Lua config is malformed: \(path) has no valid value")
        }
        return list
    }

    /// The warning of every file the config opened outside of the config
    /// root.
    ///
    /// The file is not refused: the daemon reads the same files with the
    /// same rights, and the config is the file of the user. The warning
    /// tells the user what the config read.
    private static func readWarnings(for paths: [String], in root: URL) -> [String] {
        var seen: Set<String> = []
        return paths.compactMap { path in
            guard !isInsideRoot(path, root: root) else { return nil }
            let absolute = absolutePath(of: path, in: root)
            guard seen.insert(absolute).inserted else { return nil }
            return "The config opened the file '\(absolute)' for reading, and the file is outside the config root."
        }
    }

    /// True when a path is inside the config root, root itself included.
    ///
    /// The root can be a symlink into a dotfiles repository, and the config
    /// can use the other name of the same directory, so the real path of
    /// the file and the real path of the root count as well. Delegates to
    /// the canonical containment checks in ConfigPath, plus the equality
    /// cases those strict checks leave out.
    private static func isInsideRoot(_ path: String, root: URL) -> Bool {
        let file = fileURL(of: path, in: root)
        return ConfigPath.isInside(file, root: root)
            || ConfigPath.isResolvedInside(file, root: root)
            || file.standardizedFileURL.path == root.standardizedFileURL.path
            || file.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path
    }

    /// The absolute path of a path of the config.
    ///
    /// The run works in the config root, so a relative path of the config
    /// starts there.
    private static func absolutePath(of path: String, in root: URL) -> String {
        fileURL(of: path, in: root).standardizedFileURL.path
    }

    /// The absolute file url of a path of the config: a relative path
    /// starts in the config root, an absolute path stands as written.
    private static func fileURL(of path: String, in root: URL) -> URL {
        URL(fileURLWithPath: path.hasPrefix("/") ? path : root.path + "/" + path)
    }

    /// The properties of a JSON list. The shim writes key, type and value
    /// of every property, so a missing field fails with its path instead
    /// of inventing a key or a type; an empty `value` stays valid, since
    /// a property may hold an empty string.
    private static func properties(of value: Any?, path: String) throws -> [ResolvedProperty] {
        guard let entries = value as? [[String: Any]] else {
            throw Failure.unreadable("the result of the Lua config is malformed: \(path) has no valid value")
        }
        return try entries.enumerated().map { position, entry in
            let propertyPath = "\(path)[\(position)]"
            let key = try requiredString(in: entry, key: "key", path: propertyPath, allowEmpty: false)
            let type = try requiredString(in: entry, key: "type", path: propertyPath, allowEmpty: false)
            var text = try requiredString(in: entry, key: "value", path: propertyPath, allowEmpty: true)
            if type == "boolean" {
                // SbarLua sends "on" and "off"; the app writes "true" and
                // "false", so the two paths say the same thing.
                text = SketchyBarBoolean.normalized(text) ?? text
            }
            return ResolvedProperty(key: key, type: type, text: text)
        }
    }
}

/// The sandbox of the Lua config resolver.
///
/// The rules live in Lua, because they are easier to read and to change
/// here than in C.
///
/// The rules are:
///
/// * the globals a config must not use are gone: `os.execute`, `os.exit`,
///   `os.remove`, `os.rename`, `io.popen`, `dofile`, `loadfile`, `load`
///   and `package.loadlib`;
/// * the `debug` library is gone, so the config cannot switch off the
///   deadline of the run, and `require("debug")` finds it neither;
/// * `package.cpath` is empty and the C searchers of `package` are gone,
///   so no C module can load — in particular the installed
///   `sketchybar.so` of SbarLua is never loaded;
/// * `package.path` holds the root of the config, so
///   `require("items.left.apple")` resolves inside the config;
/// * `io.open` only reads: every mode but `r` and `rb` is refused, and
///   `io.output`, `io.tmpfile` and `os.tmpname` cannot create a file;
/// * the `sketchybar` module is the shim of the app, never the real one;
/// * `require` fails softly: a module that errors is a warning and an
///   empty table, so the rest of the config still loads.
enum LuaConfigSandbox {
    /// The Lua source of the sandbox.
    static let source: String = ##"""
    -- The sandbox of the Lua config resolver.
    --
    -- THIS IS A GUARD, NOT A SECURITY BOUNDARY. See the Swift file for
    -- the whole story.

    local root = CLUA_ROOT

    -- The shim of the sketchybar module is ours. It is loaded before the
    -- loader of Lua is taken away.
    local shim = assert(load(CLUA_SHIM, "@sketchybar"))()

    -- The globals a config must not use are gone.
    os.execute = nil
    os.exit = nil
    os.remove = nil
    os.rename = nil
    io.popen = nil
    dofile = nil
    loadfile = nil
    load = nil
    package.loadlib = nil

    -- The debug library is gone: it could switch off the deadline hook.
    -- The library is in the loaded modules as well, so `require("debug")`
    -- must not find it either: the loader of Lua finds a module in
    -- `package.loaded` first.
    debug = nil
    package.loaded["debug"] = false
    package.preload["debug"] = nil

    -- No C module can load. The path is empty and the C searchers of the
    -- package are gone, so a module that appends to the path cannot load
    -- one either.
    package.cpath = ""
    package.searchers[3] = nil
    package.searchers[4] = nil

    -- The modules of the config are the only modules.
    package.path = root .. "/?.lua;" .. root .. "/?/init.lua"

    -- io.open only reads.
    local raw_open = io.open
    io.open = function(path, mode)
      if mode == nil then mode = "r" end
      if mode ~= "r" and mode ~= "rb" then
        return nil, "the preview only reads files"
      end
      shim.reads[#shim.reads + 1] = tostring(path)
      return raw_open(path, mode)
    end

    -- io.output with a file name would create the file, so only the file
    -- handle form works.
    local raw_output = io.output
    io.output = function(target)
      if target == nil then return raw_output() end
      if type(target) == "string" then
        return nil, "the preview only reads files"
      end
      return raw_output(target)
    end

    -- io.tmpfile creates a file, and os.tmpname may create one.
    io.tmpfile = nil
    os.tmpname = nil

    -- The sketchybar module is the shim.
    package.preload["sketchybar"] = function() return shim end
    package.loaded["sketchybar"] = shim
    _G.__CLUA_SHIM__ = shim

    -- A module that fails does not stop the config: it is a warning and
    -- an empty table. The deadline of the sandbox is the exception: it
    -- aborts the whole run, so it is never a soft failure.
    local timeoutMarker = "the Lua config ran for more than"
    local raw_require = require

    -- The path of a module relative to the root of the config, the way the
    -- sidebar names a file. The path of the package is the root of the
    -- config, so a module is a file of the config or a folder with an
    -- init.lua in it.
    local function relativePathOf(name)
      local plain = string.gsub(name, "^%./", "")
      local slashed = string.gsub(plain, "%.", "/")
      local candidate = slashed .. ".lua"
      local handle = raw_open(root .. "/" .. candidate, "rb")
      if handle then
        handle:close()
        return candidate
      end
      local folder = slashed .. "/init.lua"
      handle = raw_open(root .. "/" .. folder, "rb")
      if handle then
        handle:close()
        return folder
      end
      return candidate
    end

    -- The shim records the file that declares every item, so the draft of
    -- a file can be put on the item that the file declared. The global
    -- holds the file that is being loaded.
    require = function(name)
      package.cpath = ""
      local previous = _G.__CLUA_MODULE__
      _G.__CLUA_MODULE__ = relativePathOf(name)
      local ok, result = pcall(raw_require, name)
      _G.__CLUA_MODULE__ = previous
      if ok then return result end
      local message = tostring(result)
      if message:find(timeoutMarker, 1, true) then
        error(result, 0)
      end
      shim.warnings[#shim.warnings + 1] = "The module '" .. tostring(name)
        .. "' could not be loaded: " .. message
      return {}
    end
    """##
}
