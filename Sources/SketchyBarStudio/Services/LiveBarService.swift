import Foundation

/// One property of an item, with the value the live bar gets.
struct LiveBarProperty: Equatable, Sendable {
    /// The name of the property, such as `label` or `background.color`.
    let key: String
    /// The value of the property, such as `10:00`.
    let value: String
}

/// One item of the live bar, with the properties the push sets on it.
struct LiveBarItem: Equatable, Sendable {
    /// The name of the item, such as `clock`.
    let alias: String
    /// The properties the push sets on the item.
    let properties: [LiveBarProperty]
}

/// One call of the binary of the daemon.
///
/// The arguments are the arguments of the call, without the name of the
/// binary. The transport of SketchyBar is NUL separated
/// (`src/sketchybar.c:73-86`), so a value with a space survives it and
/// needs no quoting: the value is one argument of the process.
struct LiveBarCommand: Equatable, Sendable {
    /// The arguments of the call.
    let arguments: [String]

    /// The call the way a user reads it.
    var displayText: String {
        (["sketchybar"] + arguments)
            .map { $0.contains(" ") ? "\"\($0)\"" : $0 }
            .joined(separator: " ")
    }

    /// The call that sets the properties of an item.
    static func set(alias: String, properties: [LiveBarProperty]) -> LiveBarCommand {
        LiveBarCommand(arguments: ["--set", alias] + properties.map { "\($0.key)=\($0.value)" })
    }

    /// The call that sets the properties of the bar.
    ///
    /// The daemon wants the plain name of a property of the bar: the
    /// `bar.` prefix of the app is not a name the daemon knows, and the
    /// daemon would ignore it (`src/message.c:449-463`,
    /// `src/message.c:680-692`).
    static func setBar(properties: [LiveBarProperty]) -> LiveBarCommand {
        LiveBarCommand(arguments: ["--bar"] + properties.map {
            "\(LiveBarService.barLeaf(of: $0.key))=\($0.value)"
        })
    }
}

/// The answer of the daemon to a call.
struct LiveBarCommandResult: Equatable {
    /// Everything the daemon wrote.
    let output: String
    /// The refusal of the daemon, when it refused.
    ///
    /// The daemon writes a refusal as `[!] …` after a timestamp
    /// (`src/misc/helpers.h:83-103`), and the client hands it back with
    /// the exit code of a success, so the text is what says it.
    let failure: String?

    init(output: String, failure: String? = nil) {
        self.output = output
        self.failure = failure
    }

    /// The refusal of a text of the daemon, when the text holds one.
    ///
    /// The daemon writes a refusal as `[!] …` and the refusal always
    /// starts the answer of the daemon (`src/misc/helpers.h:103-120`,
    /// `src/sketchybar.c:88-95`), so an answer that only holds `[!]` in a
    /// value is not a refusal.
    static func failure(in output: String) -> String? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("[!]") else { return nil }
        let reason = text.dropFirst(3)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "the daemon refused the call" : trimmed
    }
}

/// The runner of the calls of the daemon of SketchyBar.
///
/// The tests use a runner of their own, so the cases that need a daemon
/// can be held on a machine without one.
protocol LiveBarRunning {
    /// True when the daemon of SketchyBar answers.
    func daemonIsRunning() -> Bool
    /// The live values of an item, keyed by their path, or nil when the
    /// item is not on the live bar.
    func liveValues(of alias: String) -> [String: String]?
    /// Runs a call and answers what the daemon said.
    func run(_ command: LiveBarCommand) -> LiveBarCommandResult
}

/// The runner that runs the real binary of the daemon.
struct SketchyBarRunner: LiveBarRunning {
    /// The time a call may take before it is stopped.
    static let timeout: TimeInterval = 10

    /// The name of the binary, as the app runs it.
    static let executableName = "sketchybar"

    func daemonIsRunning() -> Bool {
        let result = run(LiveBarCommand(arguments: ["--query", "bar"]))
        guard result.failure == nil else { return false }
        // The client of the daemon exits with the code of a success and
        // without an answer when the daemon does not run
        // (`src/sketchybar.c:88-90`), so an empty answer means that the
        // daemon is not there.
        return !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func liveValues(of alias: String) -> [String: String]? {
        let result = run(LiveBarCommand(arguments: ["--query", alias]))
        guard result.failure == nil else { return nil }
        let values = LiveBarQuery.values(in: result.output)
        return values.isEmpty ? nil : values
    }

    func run(_ command: LiveBarCommand) -> LiveBarCommandResult {
        guard let binary = StoreDependencyService.binURL(for: Self.executableName) else {
            return LiveBarCommandResult(
                output: "",
                failure: "The SketchyBar binary was not found. Install SketchyBar with Homebrew, then try again."
            )
        }
        let process = Process()
        // The app runs from Finder, where PATH does not hold the Homebrew
        // directories, so the binary is resolved explicitly before it runs.
        process.executableURL = binary
        process.arguments = command.arguments

        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        // The handler is set before the process starts: a process that ends
        // right away must not leave the semaphore unsignalled
        // (`src/sketchybar.c:88-95` exits as soon as the daemon does not
        // answer).
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        do {
            try process.run()
        } catch {
            return LiveBarCommandResult(
                output: "",
                failure: "The binary of SketchyBar could not be run: \(error.localizedDescription)"
            )
        }

        // The pipes are read while the call runs: the answer of a query of
        // a big bar does not fit into the buffer of a pipe, and the daemon
        // would wait for a reader that is not there.
        let outputBox = DataBox()
        let errorBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            outputBox.data = output.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            errorBox.data = errors.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        if finished.wait(timeout: .now() + Self.timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 1) == .timedOut {
                // The child ignores the signal, so it is killed.
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 1)
            }
            // The wait is bounded: a child that holds the pipe open must
            // not hang the app.
            _ = group.wait(timeout: .now() + 1)
            return LiveBarCommandResult(
                output: "",
                failure: "sketchybar \(command.arguments.joined(separator: " ")) did not finish within \(Int(Self.timeout)) seconds and was stopped."
            )
        }
        group.wait()

        let text = String(data: outputBox.data, encoding: .utf8) ?? ""
        let errorText = String(data: errorBox.data, encoding: .utf8) ?? ""
        // The client of the daemon answers with the code of a failure when
        // the daemon refused the call (`src/sketchybar.c:88-95`), so the
        // code of the process says how the call went.
        if process.terminationStatus != 0 {
            let reason = LiveBarCommandResult.failure(in: errorText)
                ?? LiveBarCommandResult.failure(in: text)
                ?? "sketchybar \(command.arguments.joined(separator: " ")) exited with code \(process.terminationStatus)."
            return LiveBarCommandResult(output: text, failure: reason)
        }
        return LiveBarCommandResult(output: text,
                                    failure: LiveBarCommandResult.failure(in: errorText)
                                        ?? LiveBarCommandResult.failure(in: text))
    }
}

/// A box of data that a background queue fills.
private final class DataBox: @unchecked Sendable {
    var data = Data()
}

/// The snapshot of the live bar.
///
/// The snapshot holds the live value of every property a push changed, so
/// the Restore can put them back. A script is never in the snapshot: a
/// script belongs to the config, not to the running bar.
struct LiveBarSnapshot: Codable, Equatable {
    /// One property of the live bar, with the value it had before the
    /// first push.
    struct Property: Codable, Equatable {
        /// The item the property belongs to. It is empty for a property
        /// of the bar.
        let alias: String
        /// The name of the property, such as `label`.
        let key: String
        /// The value the property had.
        let value: String
    }

    /// The moment the snapshot was taken.
    let createdAt: Date
    /// The properties of the snapshot.
    var properties: [Property]

    init(createdAt: Date = .now, properties: [Property] = []) {
        self.createdAt = createdAt
        self.properties = properties
    }

    /// True when the snapshot holds a value for the property.
    func holds(alias: String, key: String) -> Bool {
        properties.contains { $0.alias == alias && $0.key == key }
    }

    /// The snapshot without the properties that must never reach the
    /// daemon.
    ///
    /// The snapshot is written without a script, and it is read back
    /// through this, so a script can never reach the file. A name the
    /// daemon reads as a regular expression is taken out as well: the
    /// daemon would set every item that matches it
    /// (`src/message.c:628-631`), so a snapshot that was edited by hand
    /// must not make the Restore touch every item of the bar.
    var safeForRestore: LiveBarSnapshot {
        LiveBarSnapshot(
            createdAt: createdAt,
            properties: properties.filter {
                !LiveBarService.neverPushedKeys.contains($0.key.lowercased())
                    && !LiveBarService.isRegexAlias($0.alias)
            }
        )
    }
}

/// The push of the previewed bar to the running SketchyBar.
enum LiveBarService {
    /// The properties that are never pushed.
    ///
    /// A script of the preview belongs to the config and not to the
    /// running bar, and a pushed script would run against the real bar.
    static let neverPushedKeys: Set<String> = ["script", "click_script"]

    /// The bar properties the automatic modes may push.
    ///
    /// `drawing` and `blur_radius` do not change the shape of the bar of
    /// the user, so the automatic modes may push them. Every other
    /// property of the bar changes the bar itself, so it is pushed only
    /// by the explicit action of the user.
    static let safeBarLeaves: Set<String> = ["drawing", "blur_radius"]

    /// The leaves of a text of an item, such as `label.color`.
    private static let textLeaves: Set<String> = [
        "color", "highlight", "highlight_color", "drawing", "align",
        "x_offset", "y_offset", "padding_left", "padding_right",
        "font", "width", "scroll_duration"
    ]

    /// The leaves of the background of an item.
    private static let backgroundLeaves: Set<String> = [
        "color", "border_color", "border_width", "height", "corner_radius",
        "padding_left", "padding_right", "x_offset", "y_offset", "clip", "drawing"
    ]

    /// The properties of the bar that the live bar can take.
    ///
    /// `clip` is not in it: the daemon refuses it (`src/message.c:449-450`).
    /// `position` is not in it: the position of the bar is structure and
    /// not a value, so it is never pushed.
    static let barLeaves: Set<String> = [
        "topmost", "sticky", "show_in_fullscreen", "blur_radius",
        "margin", "y_offset", "drawing", "color", "border_color", "border_width",
        "height", "corner_radius", "padding_left", "padding_right", "x_offset"
    ]

    /// The keys whose value the daemon reads as a boolean and that have a
    /// value of their own beside the boolean one.
    ///
    /// `topmost` has the level `window` and `updates` has `when_shown`.
    private static let booleanKeys: Set<String> = ["topmost", "updates"]

    /// True when the daemon reads the alias as a regular expression.
    ///
    /// The daemon treats a name that starts and ends with a slash as a
    /// regular expression and sets every item that matches it
    /// (`src/message.c:628-631`), so such an alias is never pushed.
    static func isRegexAlias(_ alias: String) -> Bool {
        alias.count > 1 && alias.hasPrefix("/") && alias.hasSuffix("/")
    }

    /// The path of the live bar a property of an item is read from.
    ///
    /// The path is nil when the live bar does not hold the property in a
    /// way that can be read back. Such a property is not pushed: a
    /// property that cannot be put back must not be changed.
    ///
    /// The position of an item has no path: the position is structure and
    /// not a value, so it is never pushed.
    static func livePath(of key: String) -> String? {
        let name = key.lowercased()
        if name == "label" { return "label.value" }
        if name == "icon" { return "icon.value" }

        guard let dot = name.firstIndex(of: ".") else {
            switch name {
            case "width": return "geometry.width"
            case "drawing": return "geometry.drawing"
            case "scroll_texts": return "geometry.scroll_texts"
            case "line_break": return "geometry.line_break"
            case "y_offset": return "geometry.y_offset"
            case "padding_left": return "geometry.padding_left"
            case "padding_right": return "geometry.padding_right"
            case "updates": return "scripting.updates"
            case "update_freq": return "scripting.update_freq"
            default: return nil
            }
        }

        let domain = String(name[..<dot])
        let leaf = String(name[name.index(after: dot)...])
        switch domain {
        case "label", "icon":
            return textLeaves.contains(leaf) ? "\(domain).\(leaf)" : nil
        case "background":
            return backgroundLeaves.contains(leaf) ? "geometry.background.\(leaf)" : nil
        default:
            return nil
        }
    }

    /// The name of a property of the bar, without its prefix.
    static func barLeaf(of key: String) -> String {
        var name = key.lowercased()
        if name.hasPrefix("bar.") { name = String(name.dropFirst(4)) }
        return name
    }

    /// True when the automatic modes may push the property of the bar.
    static func isSafeBarProperty(_ key: String) -> Bool {
        safeBarLeaves.contains(barLeaf(of: key))
    }

    /// True when the property of the bar changes the bar of the user.
    ///
    /// Such a property is pushed only by the explicit action of the user.
    static func isDestructiveBarProperty(_ key: String) -> Bool {
        barLeaves.contains(barLeaf(of: key)) && !isSafeBarProperty(key)
    }

    /// The path of the live bar a property of the bar is read from.
    ///
    /// The daemon writes the settings of the bar flat: the background of
    /// the bar is written with the keys of the bar itself and not under a
    /// `background` of its own (`src/bar_manager.c:1096-1119`,
    /// `src/background.c:261-297`), so the path of a property of the bar
    /// is its plain name. The item nests its background under its
    /// geometry (`src/bar_item.c:1049`), so the path of an item is not
    /// the same.
    static func liveBarPath(of key: String) -> String? {
        let name = barLeaf(of: key)
        guard barLeaves.contains(name) else { return nil }
        return name
    }

    /// True when the live value is the value of the config.
    ///
    /// The daemon writes a boolean as `on` or `off`
    /// (`src/misc/helpers.h:83-86`) and the config writes it as `true` or
    /// `false`, so both sides are read the way the daemon reads them
    /// (`src/misc/helpers.h:278-290`).
    static func sameValue(key: String, planned: String, live: String) -> Bool {
        let name = key.lowercased()
        let leaf = name.split(separator: ".").last.map(String.init) ?? name
        if booleanKeys.contains(leaf) || SketchyBarBoolean.isBooleanKey(name) {
            return normalisedBoolean(planned, leaf: leaf) == normalisedBoolean(live, leaf: leaf)
        }
        return planned == live
    }

    /// The value of a boolean, the way the daemon reads it.
    private static func normalisedBoolean(_ value: String, leaf: String) -> String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch leaf {
        case "topmost" where text == "window":
            // The bar level of `topmost` is a value of its own
            // (`src/message.c:409-418`).
            return "true"
        case "updates" where text == "when_shown":
            return "when_shown"
        default:
            return SketchyBarBoolean.normalized(text) ?? text
        }
    }

    /// True when a live value can be put back with a call.
    ///
    /// The query of an item does not say which popup an item was in, so a
    /// position of `popup` cannot be put back and is left alone.
    static func canRestore(key: String, value: String) -> Bool {
        if key.lowercased() == "position" && value.lowercased() == "popup" { return false }
        return true
    }

    /// The items of a plan that the live bar can take.
    ///
    /// A file may declare several items, so the push is per declared item
    /// and never per file. A script is never pushed, the position of an
    /// item is never pushed, and a property whose live value cannot be
    /// read back is not pushed either.
    static func liveItems(of plan: BarRenderPlan) -> (items: [LiveBarItem], notes: [String]) {
        var items: [LiveBarItem] = []
        var notes: [String] = []
        var unreadable = 0
        var positions = 0
        var popups = 0
        var regexes = 0

        for item in plan.items {
            guard !item.alias.isEmpty else {
                notes.append("An item of the preview has no name, so it cannot be pushed to the live bar.")
                continue
            }
            if isRegexAlias(item.alias) {
                regexes += 1
                continue
            }
            var properties: [LiveBarProperty] = []
            for property in item.properties {
                let key = property.key.lowercased()
                if neverPushedKeys.contains(key) { continue }
                let isPosition = key == "position" || key.hasSuffix(".position")
                if isPosition {
                    if property.value.trimmingCharacters(in: .whitespacesAndNewlines)
                        .lowercased().hasPrefix("popup") {
                        // A position that starts with `popup` puts the item
                        // into the popup of another item
                        // (`src/bar_item.c:1276-1289`).
                        popups += 1
                    } else {
                        // The position of an item is structure and not a
                        // value: pushing it would move the item off the bar
                        // (`src/bar_item.c:468-496`).
                        positions += 1
                    }
                    continue
                }
                guard livePath(of: property.key) != nil else {
                    unreadable += 1
                    continue
                }
                properties.append(LiveBarProperty(key: property.key, value: property.value))
            }
            guard !properties.isEmpty else { continue }
            items.append(LiveBarItem(alias: item.alias, properties: properties))
        }

        if positions > 0 {
            notes.append("\(positions) positions of the preview are structure and not values, so they were not pushed.")
        }
        if popups > 0 {
            notes.append("\(popups) positions of the preview start with 'popup' and would put an item into a popup, so they were not pushed.")
        }
        if regexes > 0 {
            notes.append("\(regexes) items of the preview have a name the daemon reads as a regular expression, so they were not pushed.")
        }
        if unreadable > 0 {
            notes.append("\(unreadable) properties of the preview cannot be read back from the live bar, so they were not pushed.")
        }
        return (items, notes)
    }

    /// The properties of the bar that the automatic modes may push.
    ///
    /// The properties that change the bar of the user are not here: they
    /// are pushed only by the explicit action of the user.
    static func liveBarProperties(of plan: BarRenderPlan) -> [LiveBarProperty] {
        plan.bar.compactMap { property in
            guard isSafeBarProperty(property.key) else { return nil }
            guard liveBarPath(of: property.key) != nil else { return nil }
            return LiveBarProperty(key: property.key, value: property.value)
        }
    }

    /// The properties of the bar that change the bar of the user.
    ///
    /// They are pushed only by the explicit action of the user, and only
    /// after the user saw what changes.
    static func destructiveBarProperties(of plan: BarRenderPlan) -> [LiveBarProperty] {
        plan.bar.compactMap { property in
            guard isDestructiveBarProperty(property.key) else { return nil }
            guard liveBarPath(of: property.key) != nil else { return nil }
            return LiveBarProperty(key: property.key, value: property.value)
        }
    }

    /// What a push did.
    struct PushOutcome: Equatable {
        /// The number of items that were pushed.
        var pushedItems: Int = 0
        /// The number of properties that were pushed.
        var pushedProperties: Int = 0
        /// The messages about what the push left out.
        var notes: [String] = []
        /// The failures of the push.
        var failures: [String] = []
        /// True when the daemon of SketchyBar does not answer.
        var daemonIsMissing: Bool = false
        /// The values of the items after the push.
        ///
        /// The next push only looks at the items whose values differ from
        /// these, so a push does not ask the daemon about every item of
        /// the config.
        var known: [String: [String: String]] = [:]

        /// The message of the push, for the user.
        var message: String {
            var text = "Pushed \(pushedItems) items and \(pushedProperties) properties to the live SketchyBar."
            if !notes.isEmpty { text += " " + notes.joined(separator: " ") }
            if !failures.isEmpty {
                text += " " + failures.joined(separator: " ")
                text += " The Restore button puts the live bar back."
            }
            return text
        }
    }

    /// What a restore did.
    struct RestoreOutcome: Equatable {
        /// The number of properties that were put back.
        var restoredProperties: Int = 0
        /// The messages about what could not be put back.
        var failures: [String] = []
        /// True when the daemon of SketchyBar does not answer.
        var daemonIsMissing: Bool = false
        /// False when there was no snapshot to put back.
        var hasSnapshot: Bool = true

        /// The message of the restore, for the user.
        var message: String {
            guard hasSnapshot else { return "There is no snapshot of the live bar, so there is nothing to put back." }
            if daemonIsMissing {
                return "SketchyBar is not running, so the live bar cannot be reached and nothing was put back."
            }
            var text = "Put \(restoredProperties) properties of the live SketchyBar back."
            if !failures.isEmpty { text += " " + failures.joined(separator: " ") }
            return text
        }
    }

    /// What a push would change.
    struct LiveBarChange {
        /// The items with the properties that really change.
        var items: [LiveBarItem] = []
        /// The properties of the bar that really change.
        var bar: [LiveBarProperty] = []
        /// The value the live bar had for every property that changes.
        var previous: [LiveBarSnapshot.Property] = []
        /// The values of the items the live bar already has.
        ///
        /// The next push only looks at the items whose values differ from
        /// these, so a push does not ask the daemon about every item of
        /// the config.
        var known: [String: [String: String]] = [:]
        /// The messages about what the push leaves out.
        var notes: [String] = []
    }

    /// Works out what a push of the plan would change.
    ///
    /// The live values are read from the daemon, so only the properties
    /// that really change are pushed. The `known` values are the values of
    /// the last push: the items whose values did not change are not read
    /// from the daemon again.
    static func change(of plan: BarRenderPlan,
                       runner: LiveBarRunning,
                       known: [String: [String: String]] = [:]) -> LiveBarChange {
        var change = LiveBarChange()
        let (items, notes) = liveItems(of: plan)
        change.notes += notes

        // The bar. Only the properties that the automatic modes may push
        // are here.
        let barProperties = liveBarProperties(of: plan)
        if !barProperties.isEmpty, let live = runner.liveValues(of: "bar") {
            for property in barProperties {
                guard let path = liveBarPath(of: property.key), let current = live[path] else { continue }
                guard !sameValue(key: property.key, planned: property.value, live: current) else { continue }
                change.bar.append(property)
                change.previous.append(LiveBarSnapshot.Property(alias: "", key: property.key, value: current))
            }
        }

        // The items. Only the items whose values changed are read from the
        // daemon, so a push costs one call per changed item.
        //
        // A plan can hold an alias more than once: a file that declares
        // the item and a later run that sets it are two entries with the
        // same alias, and the daemon keeps the value it is pushed last.
        // The known values hold one entry per alias, so the decision is
        // made per alias from the merged planned values: the values of
        // every entry, with the last value of a property winning. When
        // the merged values equal the known ones, no entry of the alias
        // is pushed. When they differ, every entry is pushed in file
        // order, and each entry is checked against the values the
        // entries before it leave behind, not against the live bar
        // alone: an earlier entry must not be pushed on its own when
        // the live bar already has the last value.
        let plannedByAlias = plannedValues(of: items)
        let aliasesToPush = Set(plannedByAlias.filter { alias, planned in
            guard let previous = known[alias] else { return true }
            return planned.contains { previous[$0.key] != $0.value }
        }.keys)

        var liveByAlias: [String: [String: String]] = [:]
        var simulatedByAlias: [String: [String: String]] = [:]
        var incompleteAliases: Set<String> = []
        var appendedAliases: Set<String> = []

        for item in items where aliasesToPush.contains(item.alias) {
            let live: [String: String]
            if let cached = liveByAlias[item.alias] {
                live = cached
            } else if let queried = runner.liveValues(of: item.alias) {
                liveByAlias[item.alias] = queried
                simulatedByAlias[item.alias] = queried
                live = queried
            } else {
                change.notes.append("The item '\(item.alias)' is not on the live bar, so it was not pushed.")
                // The item stays a candidate, so the next push tries it
                // again: the item may come back later.
                incompleteAliases.insert(item.alias)
                continue
            }
            var simulated = simulatedByAlias[item.alias] ?? live
            var changedProperties: [LiveBarProperty] = []
            for property in item.properties {
                guard let path = livePath(of: property.key), let current = live[path] else { continue }
                guard !sameValue(key: property.key,
                                 planned: property.value,
                                 live: simulated[path] ?? current) else { continue }
                changedProperties.append(property)
                change.previous.append(LiveBarSnapshot.Property(alias: item.alias,
                                                               key: property.key,
                                                               value: current))
            }
            for property in item.properties {
                if let path = livePath(of: property.key) {
                    simulated[path] = property.value
                }
            }
            simulatedByAlias[item.alias] = simulated
            guard !changedProperties.isEmpty else { continue }
            appendedAliases.insert(item.alias)
            change.items.append(LiveBarItem(alias: item.alias, properties: changedProperties))
        }

        // The live bar already has these values, so the next push does
        // not have to ask about the alias again. An alias with a pushed
        // entry gets its known values from the push itself.
        for alias in aliasesToPush where !appendedAliases.contains(alias) && !incompleteAliases.contains(alias) {
            change.known[alias] = plannedByAlias[alias]
        }

        return change
    }

    /// What a push of the plan would change, for the confirmation of the
    /// user.
    static func preview(of plan: BarRenderPlan, runner: LiveBarRunning) -> LiveBarPushPreview {
        guard runner.daemonIsRunning() else {
            return LiveBarPushPreview(itemCount: 0,
                                      propertyCount: 0,
                                      barPropertyCount: 0,
                                      notes: ["SketchyBar is not running, so there is nothing to push."])
        }
        let change = change(of: plan, runner: runner)
        // One alias can appear more than once in the change, when a
        // later file sets an item an earlier file declared: it is one
        // item of the live bar, so it is counted once.
        return LiveBarPushPreview(
            itemCount: Set(change.items.map(\.alias)).count,
            propertyCount: change.items.reduce(0) { $0 + $1.properties.count },
            barPropertyCount: change.bar.count,
            notes: change.notes
        )
    }

    /// The properties of the bar that change, with the value they have
    /// now.
    static func barChanges(of plan: BarRenderPlan, runner: LiveBarRunning) -> [LiveBarPropertyChange] {
        let properties = destructiveBarProperties(of: plan)
        guard !properties.isEmpty else { return [] }
        guard let live = runner.liveValues(of: "bar") else { return [] }
        var changes: [LiveBarPropertyChange] = []
        for property in properties {
            guard let path = liveBarPath(of: property.key), let current = live[path] else { continue }
            guard !sameValue(key: property.key, planned: property.value, live: current) else { continue }
            changes.append(LiveBarPropertyChange(key: property.key,
                                                 oldValue: current,
                                                 newValue: property.value))
        }
        return changes
    }

    /// Pushes the values of the preview to the live bar.
    ///
    /// The daemon is asked first: when it does not answer, nothing is
    /// pushed. The live values of the items are read before the push, so
    /// the snapshot holds the state the live bar had, and only the values
    /// that really changed are pushed.
    ///
    /// The `known` values are the values of the last push. Only the items
    /// whose values differ from them are read from the daemon, so a push
    /// does not ask about every item of the config.
    static func push(plan: BarRenderPlan,
                     snapshotStore: LiveBarSnapshotStore,
                     runner: LiveBarRunning,
                     known: [String: [String: String]] = [:]) -> PushOutcome {
        var outcome = PushOutcome()
        outcome.known = known

        guard runner.daemonIsRunning() else {
            outcome.daemonIsMissing = true
            outcome.failures.append("SketchyBar is not running, so the live bar cannot be reached and nothing was pushed.")
            return outcome
        }

        let change = change(of: plan, runner: runner, known: known)
        outcome.notes += change.notes
        outcome.known.merge(change.known) { _, new in new }

        var snapshot = snapshotStore.load() ?? LiveBarSnapshot()
        var newProperties: [LiveBarSnapshot.Property] = []
        for property in change.previous where !snapshot.holds(alias: property.alias, key: property.key) {
            newProperties.append(property)
        }

        var pending: [(command: LiveBarCommand, item: LiveBarItem?)] = []
        if !change.bar.isEmpty {
            pending.append((LiveBarCommand.setBar(properties: change.bar), nil))
        }
        for item in change.items {
            pending.append((LiveBarCommand.set(alias: item.alias, properties: item.properties), item))
        }

        // The snapshot is written before the first push, so a restart can
        // still put the live bar back.
        if !newProperties.isEmpty {
            snapshot.properties += newProperties
            do {
                try snapshotStore.save(snapshot)
            } catch {
                outcome.failures.append("The snapshot of the live bar could not be written (\(error.localizedDescription)), so nothing was pushed.")
                return outcome
            }
        }

        var pushedAliases: Set<String> = []
        var failedAliases: Set<String> = []
        for entry in pending {
            let result = runner.run(entry.command)
            if let failure = result.failure {
                // The item stays a candidate, so the next push tries it
                // again.
                if let item = entry.item {
                    failedAliases.insert(item.alias)
                }
                outcome.failures.append("'\(entry.command.displayText)' was refused: \(failure)")
                continue
            }
            if let item = entry.item {
                outcome.pushedProperties += item.properties.count
                // One alias can be pushed more than once, when a later
                // file sets an item an earlier file declared: it is one
                // item of the live bar, so it is counted once.
                if pushedAliases.insert(item.alias).inserted {
                    outcome.pushedItems += 1
                }
            } else {
                outcome.pushedProperties += entry.command.arguments.count - 1
            }
        }

        // The known values of an alias are its merged planned values,
        // and only when every push of the alias succeeded. A refused
        // entry keeps the previous known values, so the next push tries
        // the alias again instead of skipping to an earlier value.
        let plannedByAlias = plannedValues(of: liveItems(of: plan).items)
        for alias in pushedAliases where !failedAliases.contains(alias) {
            outcome.known[alias] = plannedByAlias[alias]
        }

        return outcome
    }

    /// Pushes the properties of the bar to the live bar.
    ///
    /// The properties of the bar change the bar of the user, so this is
    /// the only path that pushes them and it runs only when the user
    /// asked for it.
    static func pushBarSettings(plan: BarRenderPlan,
                                snapshotStore: LiveBarSnapshotStore,
                                runner: LiveBarRunning) -> PushOutcome {
        var outcome = PushOutcome()

        guard runner.daemonIsRunning() else {
            outcome.daemonIsMissing = true
            outcome.failures.append("SketchyBar is not running, so the live bar cannot be reached and nothing was pushed.")
            return outcome
        }

        let properties = destructiveBarProperties(of: plan)
        guard !properties.isEmpty else { return outcome }

        guard let live = runner.liveValues(of: "bar") else {
            outcome.failures.append("The live bar could not be read, so the settings of the bar were not pushed.")
            return outcome
        }

        var changed: [LiveBarProperty] = []
        var newProperties: [LiveBarSnapshot.Property] = []
        for property in properties {
            guard let path = liveBarPath(of: property.key), let current = live[path] else { continue }
            guard !sameValue(key: property.key, planned: property.value, live: current) else { continue }
            changed.append(property)
            newProperties.append(LiveBarSnapshot.Property(alias: "", key: property.key, value: current))
        }
        guard !changed.isEmpty else { return outcome }

        var snapshot = snapshotStore.load() ?? LiveBarSnapshot()
        let fresh = newProperties.filter { !snapshot.holds(alias: $0.alias, key: $0.key) }
        if !fresh.isEmpty {
            snapshot.properties += fresh
            do {
                try snapshotStore.save(snapshot)
            } catch {
                outcome.failures.append("The snapshot of the live bar could not be written (\(error.localizedDescription)), so nothing was pushed.")
                return outcome
            }
        }

        let command = LiveBarCommand.setBar(properties: changed)
        let result = runner.run(command)
        if let failure = result.failure {
            outcome.failures.append("'\(command.displayText)' was refused: \(failure)")
            return outcome
        }
        outcome.pushedProperties += changed.count
        return outcome
    }

    /// The values of an item, keyed by the name of the property.
    private static func values(of item: LiveBarItem) -> [String: String] {
        var values: [String: String] = [:]
        for property in item.properties {
            values[property.key] = property.value
        }
        return values
    }

    /// The planned values of the items, merged per alias.
    ///
    /// A plan can hold an alias more than once, and the daemon keeps the
    /// last value it is pushed, so the merged value of a property is the
    /// value of its last entry. These are the values the known cache
    /// holds after a push of the alias.
    private static func plannedValues(of items: [LiveBarItem]) -> [String: [String: String]] {
        var planned: [String: [String: String]] = [:]
        for item in items {
            planned[item.alias, default: [:]].merge(values(of: item)) { _, new in new }
        }
        return planned
    }

    /// Puts the live bar back to the state the snapshot holds.
    ///
    /// Every property is put back on its own, so a property the daemon
    /// refuses does not stop the others. A property that could not be put
    /// back stays in the snapshot, so the user can try again.
    static func restore(snapshotStore: LiveBarSnapshotStore, runner: LiveBarRunning) -> RestoreOutcome {
        var outcome = RestoreOutcome()
        guard let snapshot = snapshotStore.load() else {
            outcome.hasSnapshot = false
            return outcome
        }

        guard runner.daemonIsRunning() else {
            outcome.daemonIsMissing = true
            outcome.failures.append("SketchyBar is not running, so the live bar cannot be reached and nothing was put back.")
            return outcome
        }

        var remaining: [LiveBarSnapshot.Property] = []
        // One command per owner: the bar properties go together, and the
        // properties of an item go together. A snapshot of 200 properties
        // used to spawn 200 clients; it now spawns one per item.
        var order: [String] = []
        var grouped: [String: [LiveBarSnapshot.Property]] = [:]
        for property in snapshot.properties {
            if grouped[property.alias] == nil { order.append(property.alias) }
            grouped[property.alias, default: []].append(property)
        }

        for alias in order {
            let properties = grouped[alias] ?? []
            var restorable: [LiveBarProperty] = []
            var refused: [LiveBarSnapshot.Property] = []
            for property in properties {
                if canRestore(key: property.key, value: property.value) {
                    restorable.append(LiveBarProperty(key: property.key, value: property.value))
                } else {
                    outcome.failures.append("The property '\(property.key)' of \(name(of: property.alias)) could not be put back, because the live bar does not say which popup it was in.")
                    refused.append(property)
                }
            }
            remaining.append(contentsOf: refused)
            guard !restorable.isEmpty else { continue }

            let command = alias.isEmpty
                ? LiveBarCommand.setBar(properties: restorable)
                : LiveBarCommand.set(alias: alias, properties: restorable)
            let result = runner.run(command)
            if let failure = result.failure {
                outcome.failures.append("The properties of \(name(of: alias)) could not be put back: \(failure)")
                remaining.append(contentsOf: properties.filter { property in
                    restorable.contains { $0.key == property.key }
                })
                continue
            }
            outcome.restoredProperties += restorable.count
        }

        // The snapshot keeps what could not be put back, so the Restore
        // button stays there for the rest.
        if remaining.isEmpty {
            snapshotStore.clear()
        } else {
            var kept = snapshot
            kept.properties = remaining
            try? snapshotStore.save(kept)
        }

        return outcome
    }

    /// The name of the owner of a property, for the user.
    private static func name(of alias: String) -> String {
        alias.isEmpty ? "the bar" : "the item '\(alias)'"
    }
}

/// What a push carries.
enum LiveBarPushRequest {
    /// The values of the items of the preview.
    ///
    /// The flag says that only the structured values of the config are
    /// pushed: a raw source draft is a whole file, and a half-typed file
    /// must not reach the live bar.
    case items(structuredOnly: Bool)
    /// The settings of the bar itself.
    case barSettings

    /// True when the push carries the structured values only.
    var structuredOnly: Bool {
        switch self {
        case .items(let structuredOnly): return structuredOnly
        case .barSettings: return true
        }
    }

    /// True when the push carries the values of the items.
    ///
    /// The values of the items are the ones the live update mode pushes,
    /// so they follow the mode. The settings of the bar are pushed by an
    /// explicit action of the user, so the mode does not stop them.
    var pushesItems: Bool {
        if case .items = self { return true }
        return false
    }
}
