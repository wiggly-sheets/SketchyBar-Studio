import Foundation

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
    ///
    /// The comparison is by live path, not by spelling: a row written
    /// as `label` holds the property a later push writes as
    /// `label.value`, and a bar row written as `drawing` holds the one
    /// written as `bar.drawing`.
    func holds(alias: String, key: String) -> Bool {
        let identity = LiveBarService.snapshotIdentity(alias: alias, key: key)
        return properties.contains {
            LiveBarService.snapshotIdentity(alias: $0.alias, key: $0.key) == identity
        }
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
        try SafeFileReplacer().writeAtomicallyPreservingSymlinks(data, to: url)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Removes the snapshot from disk.
    func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
