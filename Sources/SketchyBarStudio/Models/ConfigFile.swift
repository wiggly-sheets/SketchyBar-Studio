import Foundation

enum ConfigFileKind: String, Hashable {
    case lua = "Lua"
    case shell = "Shell"
    case sketchybarRC = "sketchybarrc"

    /// Reads the values of a file of this kind with its scanner.
    func scanValues(fileURL: URL, contents: String) -> [LuaEditableValue] {
        switch self {
        case .lua:
            return LuaConfigScanner().scan(fileURL: fileURL, contents: contents)
        case .shell, .sketchybarRC:
            return ShellConfigScanner().scan(fileURL: fileURL, contents: contents)
        }
    }
}

/// One loader line that references a config file.
struct ActivationMatch: Hashable {
    let entrypointURL: URL
    let lineNumber: Int
    let isActive: Bool
}

struct ActivationReference: Hashable {
    let entrypointURL: URL
    let lineNumber: Int
    let isActive: Bool
    /// Every loader line that references the file, across all entrypoints.
    var matches: [ActivationMatch] = []

    /// The primary reference plus every additional loader line.
    var allMatches: [ActivationMatch] {
        matches.isEmpty
            ? [ActivationMatch(entrypointURL: entrypointURL, lineNumber: lineNumber, isActive: isActive)]
            : matches
    }
}

struct ConfigFile: Identifiable, Hashable {
    let url: URL
    let rootURL: URL
    let kind: ConfigFileKind
    let values: [LuaEditableValue]
    let activationReference: ActivationReference?
    /// True when the file disappeared from disk. The session (and any draft)
    /// is kept so the work is not lost.
    var isMissingFromDisk: Bool = false

    var id: String { url.path }

    var displayName: String {
        ConfigPath.relativePath(of: url, from: rootURL) ?? url.lastPathComponent
    }

    var editableCount: Int {
        values.count
    }

    var isActive: Bool {
        activationReference?.isActive ?? true
    }

    var hasUnsavedChanges: Bool {
        values.contains { $0.draftValue != $0.originalValue }
    }

    func matchesSearch(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            return true
        }

        if displayName.lowercased().contains(trimmed) {
            return true
        }

        return values.contains { value in
            value.keyPath.lowercased().contains(trimmed) ||
                value.draftValue.lowercased().contains(trimmed)
        }
    }
}

extension ConfigFile {
    /// Compares the file without walking the values' source snapshots.
    static func == (lhs: ConfigFile, rhs: ConfigFile) -> Bool {
        lhs.url == rhs.url &&
        lhs.rootURL == rhs.rootURL &&
        lhs.kind == rhs.kind &&
        lhs.values == rhs.values &&
        lhs.activationReference == rhs.activationReference &&
        lhs.isMissingFromDisk == rhs.isMissingFromDisk
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(url)
        hasher.combine(rootURL)
        hasher.combine(kind)
        hasher.combine(values)
        hasher.combine(activationReference)
        hasher.combine(isMissingFromDisk)
    }
}
