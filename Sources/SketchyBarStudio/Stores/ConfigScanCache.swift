import Foundation

/// The parsed form of the config files between reloads.
///
/// The key is the path, the modification date and the size. A file that did
/// not change hands back the text and the values the last scan produced, so
/// a reload after one save parses one file instead of the whole config.
final class ConfigScanCache: @unchecked Sendable {
    private struct Entry {
        let modified: Date?
        let size: Int
        let contents: String?
        let loadError: String?
        let values: [LuaEditableValue]
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    struct Scanned {
        let contents: String?
        let loadError: String?
        let values: [LuaEditableValue]
    }

    func scanned(url: URL, kind: ConfigFileKind) -> Scanned {
        let resource = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = resource?.contentModificationDate
        let size = resource?.fileSize ?? -1
        let key = url.path

        lock.lock()
        let cached = entries[key]
        lock.unlock()
        if let cached, cached.modified == modified, cached.size == size {
            return Scanned(contents: cached.contents, loadError: cached.loadError, values: cached.values)
        }

        var contents: String?
        var loadError: String?
        do {
            contents = try String(contentsOf: url, encoding: .utf8)
        } catch {
            loadError = error.localizedDescription
        }
        let text = contents ?? ""
        let values = Self.scanValues(kind: kind, fileURL: url, contents: text)

        let entry = Entry(modified: modified, size: size, contents: contents, loadError: loadError, values: values)
        lock.lock()
        entries[key] = entry
        lock.unlock()
        return Scanned(contents: contents, loadError: loadError, values: values)
    }

    /// Drops the files that are no longer part of the config.
    func prune(keeping paths: Set<String>) {
        lock.lock()
        entries = entries.filter { paths.contains($0.key) }
        lock.unlock()
    }

    /// Reads the values of a file of this kind with its scanner.
    static func scanValues(kind: ConfigFileKind, fileURL: URL, contents: String) -> [LuaEditableValue] {
        switch kind {
        case .lua:
            return LuaConfigScanner().scan(fileURL: fileURL, contents: contents)
        case .shell, .sketchybarRC:
            return ShellConfigScanner().scan(fileURL: fileURL, contents: contents)
        }
    }
}
