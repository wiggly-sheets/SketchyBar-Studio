import Foundation
import SwiftUI

enum SidebarCategory: String, CaseIterable {
    case items
    case widgets
    case bar
    case themes
    case scripts
    case other

    static let defaultExpandedIDs = [
        SidebarCategory.items.id,
        SidebarCategory.widgets.id,
        SidebarCategory.bar.id,
        SidebarCategory.themes.id,
        SidebarCategory.scripts.id
    ]

    var id: String {
        "category.\(rawValue)"
    }

    var title: String {
        switch self {
        case .bar:
            return "Bar"
        case .items:
            return "Items"
        case .widgets:
            return "Widgets"
        case .themes:
            return "Themes & Colors"
        case .scripts:
            return "Scripts"
        case .other:
            return "Other"
        }
    }

    var systemImage: String {
        switch self {
        case .bar:
            return "menubar.rectangle"
        case .items:
            return "slider.horizontal.2.square"
        case .widgets:
            return "rectangle.grid.2x2"
        case .themes:
            return "paintpalette"
        case .scripts:
            return "terminal"
        case .other:
            return "tray"
        }
    }
}

struct SidebarFileGroup: Identifiable {
    let category: SidebarCategory
    let files: [ConfigFile]
    let folders: [SidebarFolderNode]

    var id: String { category.id }
    var title: String { category.title }
    var systemImage: String { category.systemImage }
}

struct SidebarFolderNode: Identifiable {
    let id: String
    let title: String
    let folders: [SidebarFolderNode]
    let files: [ConfigFile]
}

enum SidebarGrouper {
    static func group(files: [ConfigFile], ranks: [ConfigFile.ID: Int] = [:]) -> [SidebarFileGroup] {
        let categorized = Dictionary(grouping: files) { category(for: $0) }

        return SidebarCategory.allCases.compactMap { category in
            guard let files = categorized[category], !files.isEmpty else {
                return nil
            }

            let tree = SidebarTreeBuilder(category: category, files: files, ranks: ranks).build()
            return SidebarFileGroup(category: category, files: tree.files, folders: tree.folders)
        }
    }

    /// The order the sidebar shows: the staged loader order first, then the
    /// alphabetical order.
    static func sortedByLoaderOrder(_ files: [ConfigFile], ranks: [ConfigFile.ID: Int]) -> [ConfigFile] {
        files.sorted { lhs, rhs in
            let lhsRank = ranks[lhs.id] ?? .max
            let rhsRank = ranks[rhs.id] ?? .max
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    private static func category(for file: ConfigFile) -> SidebarCategory {
        let path = file.displayName.lowercased()
        let components = file.sidebarPathComponents.map { $0.lowercased() }
        let colorValueCount = file.values.filter { $0.kind == .color }.count

        if let folderCategory = categoryFromTopLevelFolder(components.first) {
            return folderCategory
        }

        if path.contains("theme") || path.contains("color") || path.contains("palette") ||
            colorValueCount > max(2, file.values.count / 2) {
            return .themes
        }

        if path.contains("script") || path.contains("plugin") ||
            file.values.contains(where: { scriptKeys.contains($0.keyPath.lowercased()) }) {
            return .scripts
        }

        if path.contains("bar") || file.values.contains(where: { barKeys.contains($0.keyPath.lowercased()) }) {
            return .bar
        }

        if widgetNames.contains(where: { path.contains($0) }) {
            return .widgets
        }

        if path.contains("item") || file.values.contains(where: { itemKeys.contains($0.keyPath.lowercased()) }) {
            return .items
        }

        return .other
    }

    private static func categoryFromTopLevelFolder(_ folder: String?) -> SidebarCategory? {
        guard let folder else {
            return nil
        }

        switch folder {
        case "bar", "bars":
            return .bar
        case "item", "items":
            return .items
        case "widget", "widgets":
            return .widgets
        case "theme", "themes", "color", "colors", "palette", "palettes":
            return .themes
        case "script", "scripts", "plugin", "plugins":
            return .scripts
        default:
            return nil
        }
    }

    private static let barKeys: Set<String> = [
        "height",
        "notch_display_height",
        "margin",
        "notch_width",
        "notch_offset",
        "font_smoothing",
        "sticky"
    ]

    private static let scriptKeys: Set<String> = [
        "script",
        "click_script",
        "mach_helper",
        "update_freq"
    ]

    private static let itemKeys: Set<String> = [
        "position",
        "drawing",
        "space",
        "display",
        "ignore_association",
        "padding_left",
        "padding_right",
        "width",
        "scroll_texts",
        "label",
        "icon"
    ]

    private static let widgetNames = [
        "battery",
        "calendar",
        "clock",
        "cpu",
        "disk",
        "front_app",
        "media",
        "memory",
        "music",
        "network",
        "space",
        "spaces",
        "volume",
        "weather",
        "wifi",
        "aerospace"
    ]
}

private struct SidebarTreeBuilder {
    let category: SidebarCategory
    let files: [ConfigFile]
    let ranks: [ConfigFile.ID: Int]

    func build() -> SidebarFolderNode {
        let root = SidebarFolderBox(title: "", path: "category.\(category.rawValue).root", ranks: ranks)

        for file in SidebarGrouper.sortedByLoaderOrder(files, ranks: ranks) {
            root.insert(file: file, folderComponents: relativeFolderComponents(for: file))
        }

        return root.node
    }

    private func relativeFolderComponents(for file: ConfigFile) -> [String] {
        var components = file.sidebarPathComponents
        guard !components.isEmpty else { return [] }
        components.removeLast()

        if shouldDropCategoryFolder(components.first) {
            components.removeFirst()
        }

        if category == .items, components.isEmpty {
            components.insert(file.sidebarBarPositionFolder, at: 0)
        } else if category == .items {
            components = components.map(normalizedPositionFolder)
        }

        return components
    }

    private func normalizedPositionFolder(_ component: String) -> String {
        switch component.lowercased() {
        case "left": return "Left"
        case "center": return "Center"
        case "right": return "Right"
        default: return component
        }
    }

    private func shouldDropCategoryFolder(_ folder: String?) -> Bool {
        guard let folder = folder?.lowercased() else {
            return false
        }

        switch category {
        case .bar:
            return ["bar", "bars"].contains(folder)
        case .items:
            return ["item", "items"].contains(folder)
        case .widgets:
            return ["widget", "widgets"].contains(folder)
        case .themes:
            return ["theme", "themes", "color", "colors", "palette", "palettes"].contains(folder)
        case .scripts:
            return ["script", "scripts", "plugin", "plugins"].contains(folder)
        case .other:
            return false
        }
    }
}

private final class SidebarFolderBox {
    let title: String
    let path: String
    private let ranks: [ConfigFile.ID: Int]
    private var childFolders: [String: SidebarFolderBox] = [:]
    private var childFiles: [ConfigFile] = []

    init(title: String, path: String, ranks: [ConfigFile.ID: Int] = [:]) {
        self.title = title
        self.path = path
        self.ranks = ranks
    }

    func insert(file: ConfigFile, folderComponents: [String]) {
        guard let first = folderComponents.first else {
            childFiles.append(file)
            return
        }

        let childPath = "\(path)/\(first)"
        let child = childFolders[first] ?? SidebarFolderBox(title: first, path: childPath, ranks: ranks)
        childFolders[first] = child
        child.insert(file: file, folderComponents: Array(folderComponents.dropFirst()))
    }

    static func sortRank(_ title: String) -> String {
        switch title {
        case "Left": return "8-0"
        case "Center": return "8-1"
        case "Right": return "8-2"
        case "Unpositioned": return "8-3"
        default: return "0-" + title.lowercased()
        }
    }

    var node: SidebarFolderNode {
        SidebarFolderNode(
            id: "folder.\(path)",
            title: title,
            folders: childFolders.values
                .map(\.node)
                .sorted { SidebarFolderBox.sortRank($0.title) < SidebarFolderBox.sortRank($1.title) },
            files: SidebarGrouper.sortedByLoaderOrder(childFiles, ranks: ranks)
        )
    }
}

extension ConfigFile {
    var sidebarPathComponents: [String] {
        displayName.split(separator: "/").map(String.init)
    }

    var sidebarTitle: String {
        displayName.split(separator: "/").last.map(String.init) ?? displayName
    }

    var sidebarBarPositionFolder: String {
        let position = values.first { value in
            let leaf = value.keyPath.lowercased().split(separator: ".").last.map(String.init) ?? value.keyPath.lowercased()
            return leaf == "position"
        }?.draftValue.lowercased()

        switch position {
        case "left": return "Left"
        case "center": return "Center"
        case "right": return "Right"
        default: return "Unpositioned"
        }
    }

}
