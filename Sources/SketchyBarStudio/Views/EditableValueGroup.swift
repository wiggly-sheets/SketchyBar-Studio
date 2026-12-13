import SwiftUI

struct EditableValueGroup: Identifiable {
    let title: String
    let values: [LuaEditableValue]

    var id: String { title }

    static func filtered(_ values: [LuaEditableValue], searchText: String, showModifiedOnly: Bool) -> [LuaEditableValue] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return values.filter { value in
            let matchesSearch = query.isEmpty ||
                value.keyPath.lowercased().contains(query) ||
                value.draftValue.lowercased().contains(query)
            return matchesSearch && (!showModifiedOnly || value.draftValue != value.originalValue)
        }
    }

    /// The section a value belongs to.
    ///
    /// The section comes from the first segment of the key path, so
    /// `icon.font.size` lands in the icon section and a plain `width` lands
    /// in the item section.
    static func title(for value: LuaEditableValue) -> String {
        let key = value.keyPath.lowercased()
        let first = key.split(separator: ".").first.map(String.init) ?? key
        switch first {
        case "icon": return "Icon"
        case "label": return "Label"
        case "background": return "Background"
        case "popup": return "Popup"
        case "script", "click_script": return "Scripts"
        case "font": return "Font"
        case "shadow": return "Shadow"
        case "image": return "Image"
        case "stack": return "Stack"
        case "text": return "Text"
        case "badge": return "Badge"
        case "glyph": return "Glyph"
        case "marker": return "Marker"
        case "knob": return "Knob"
        case "slider": return "Slider"
        case "graph": return "Graph"
        case "ring": return "Ring"
        case "alias": return "Alias"
        default: return "Item"
        }
    }

    static func sortRank(_ title: String) -> Int {
        switch title {
        case "Item": return 0
        case "Icon": return 1
        case "Label": return 2
        case "Background": return 3
        case "Popup": return 4
        case "Scripts": return 5
        case "Font": return 6
        case "Shadow": return 7
        case "Image": return 8
        case "Stack": return 9
        case "Text": return 10
        case "Badge": return 11
        case "Glyph": return 12
        case "Marker": return 13
        case "Knob": return 14
        case "Slider": return 15
        case "Graph": return 16
        case "Ring": return 17
        case "Alias": return 18
        default: return 99
        }
    }
}
