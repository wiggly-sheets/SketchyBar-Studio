import Foundation

/// What a push of the previewed bar would change.
struct LiveBarPushPreview: Equatable {
    /// The number of items the push carries.
    let itemCount: Int
    /// The number of the properties of the items the push carries.
    let propertyCount: Int
    /// The number of the properties of the bar the push carries.
    let barPropertyCount: Int
    /// The messages about what the push leaves out.
    let notes: [String]

    init(itemCount: Int,
         propertyCount: Int,
         barPropertyCount: Int = 0,
         notes: [String] = []) {
        self.itemCount = itemCount
        self.propertyCount = propertyCount
        self.barPropertyCount = barPropertyCount
        self.notes = notes
    }

    /// The sentence of the confirmation.
    var summary: String {
        var text = "\(itemCount) items and \(propertyCount) properties of the preview"
        if barPropertyCount > 0 {
            text += ", and \(barPropertyCount) properties of the bar"
        }
        text += " will be pushed to your live SketchyBar."
        if !notes.isEmpty { text += " " + notes.joined(separator: " ") }
        return text
    }
}

/// One property of the bar that changes, with the value it has now.
struct LiveBarPropertyChange: Equatable {
    /// The name of the property, such as `bar.height`.
    let key: String
    /// The value the property has now.
    let oldValue: String
    /// The value the property gets.
    let newValue: String

    /// The property as the user reads it.
    var text: String {
        "\(key): \(oldValue) → \(newValue)"
    }
}

/// A push that waits for the confirmation of the user.
struct PendingLiveBarPush {
    /// What the push would change.
    let preview: LiveBarPushPreview
    /// What the push carries.
    ///
    /// The push runs the way the request says and not the way the
    /// properties say: a push of the settings of the bar that changes
    /// nothing is a push of the settings of the bar and not a push of the
    /// items.
    let request: LiveBarPushRequest
    /// The properties of the bar that change, with the value they have
    /// now. It is empty for a push of the values of the items.
    let barChanges: [LiveBarPropertyChange]
    /// The name of the config the push belongs to.
    let configName: String
    /// The mode of the live bar when the push was prepared.
    ///
    /// A push of the items runs only in the mode it was prepared in, so
    /// a mode that the user changed while the dialog was open stops the
    /// push.
    let mode: LiveUpdateMode

    init(preview: LiveBarPushPreview,
         request: LiveBarPushRequest,
         barChanges: [LiveBarPropertyChange] = [],
         configName: String = "",
         mode: LiveUpdateMode = .never) {
        self.preview = preview
        self.request = request
        self.barChanges = barChanges
        self.configName = configName
        self.mode = mode
    }

    /// True when the push changes the bar of the user itself.
    var changesTheBar: Bool { !request.pushesItems }

    /// The sentence of the confirmation.
    ///
    /// The push of the bar itself names the config and says what changes,
    /// because it changes the bar the user looks at.
    var summary: String {
        guard changesTheBar else { return preview.summary }
        var text = "The bar settings of \(configName)"
        if barChanges.isEmpty {
            text += " do not change on your live SketchyBar."
        } else {
            text += " will change on your live SketchyBar: "
            text += barChanges.map(\.text).joined(separator: ", ")
            text += "."
        }
        if !preview.notes.isEmpty { text += " " + preview.notes.joined(separator: " ") }
        return text
    }
}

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

/// How a call of the binary of the daemon failed, when it failed.
///
/// The store formats its status from the kind, so it never rebuilds the
/// meaning of a failure from a sentence.
enum LiveBarCommandFailure: Equatable, Sendable {
    /// The binary of SketchyBar is not on this machine.
    case binaryMissing
    /// The binary exists, but the process would not start.
    case launchFailed(String)
    /// The call ran past its timeout and was stopped.
    case timedOut(seconds: TimeInterval)
    /// The output of the call did not finish arriving, so a refusal of
    /// the daemon may be missing from it. This is not a refusal of the
    /// daemon: the daemon never answered in full.
    case undrained
    /// The call ended with a nonzero code and no refusal of the daemon.
    case exited(code: Int32)
    /// A refusal of the daemon, as the payload text after `[!]` does say.
    case daemon(String)
}

/// The answer of the daemon to a call.
struct LiveBarCommandResult: Equatable {
    /// Everything the daemon wrote.
    let output: String
    /// How the call failed, when it failed.
    let failureKind: LiveBarCommandFailure?

    /// The failure as one sentence, for callers that only show it.
    ///
    /// The daemon writes a refusal as `[!] …` after a timestamp
    /// (`src/misc/helpers.h:83-103`), and the client hands it back with
    /// the exit code of a success, so the text is what says it. The
    /// timeout and exit code sentences carry no call here: the caller
    /// knows the call it made when it words the sentence for the user.
    var failure: String? {
        guard let failureKind else { return nil }
        switch failureKind {
        case .binaryMissing:
            return "The SketchyBar binary was not found. Install SketchyBar with Homebrew, then try again."
        case .launchFailed(let reason):
            return "The binary of SketchyBar could not be run: \(reason)"
        case .timedOut(let seconds):
            return "did not finish within \(Int(seconds)) seconds and was stopped."
        case .undrained:
            // The sentence the call showed when this failure was worded
            // as a refusal of the daemon, kept word for word.
            return "the output of the call did not finish"
        case .exited(let code):
            return "exited with code \(code)."
        case .daemon(let reason):
            return reason
        }
    }

    init(output: String, failureKind: LiveBarCommandFailure? = nil) {
        self.output = output
        self.failureKind = failureKind
    }

    /// A refusal of the daemon handed in as plain text.
    ///
    /// Only test fakes hold a refusal as plain text, without a daemon
    /// that wrote a refusal marker: they name the refusal of the daemon
    /// here instead of letting an unnamed failure text imply its kind.
    /// Production code builds the kind from the outcome of the process.
    init(output: String, daemonFailure: String?) {
        self.output = output
        self.failureKind = daemonFailure.map(LiveBarCommandFailure.daemon)
    }

    /// A refusal handed in as plain text is a refusal of the daemon:
    /// test fakes hold only the text the daemon said.
    ///
    /// Remaining migration: LiveBarPushTestSupport (FakeRunner.run,
    /// the refusedAliases branch) still calls this init. Move that
    /// call to init(output:daemonFailure:), then delete this init.
    @available(*, deprecated, message: "Use init(output:daemonFailure:) and name the refusal of the daemon explicitly.")
    init(output: String, failure: String?) {
        self.init(output: output, daemonFailure: failure)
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
