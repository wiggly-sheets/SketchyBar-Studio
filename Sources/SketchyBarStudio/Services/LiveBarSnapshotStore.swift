import Foundation

/// The file of the snapshot of the live bar.
///
/// The file lives in the Application Support of the app. It never lives
/// under the config of the user, and it holds nothing but the values of
/// the live bar.
struct LiveBarSnapshotStore: Sendable {
    /// The file of the snapshot.
    let url: URL

    init(appSupportRoot: URL? = nil) {
        let root = appSupportRoot ?? SafeFileReplacer.defaultAppSupportRoot(fileManager: .default)
        url = root.appendingPathComponent("LiveBarSnapshot.json")
    }

    /// True when a snapshot is on disk.
    var exists: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// The snapshot on disk, when there is one.
    ///
    /// The scripts and the names the daemon reads as a regular
    /// expression are taken out of the snapshot on the way in, exactly as
    /// they are taken out on the way out: a snapshot that was edited by
    /// hand must not make the daemon run a script or set every item that
    /// matches a name on a Restore.
    func load() -> LiveBarSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(LiveBarSnapshot.self, from: data) else { return nil }
        return snapshot.safeForRestore
    }

    /// Writes the snapshot to disk.
    ///
    /// The folder of the snapshot belongs to the app alone and the file
    /// holds the values of the bar of the user, so neither of them is
    /// readable by the other users of the machine.
    func save(_ snapshot: LiveBarSnapshot) throws {
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        try manager.createDirectory(at: folder,
                                    withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot.safeForRestore)
        try data.write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Removes the snapshot from disk.
    func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
