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
