import Foundation

enum StoreInstallLocation: String, Codable {
    case configFile
    case profile
}

/// A loader line this app added. Uninstall reverts exactly this line and
/// nothing else.
struct StoreLoaderEdit: Codable, Hashable {
    let entrypointPath: String
    let line: String
}

struct StoreInstallRecord: Codable, Identifiable, Hashable {
    let id: UUID
    let entryID: String
    let kind: StoreEntryKind
    let name: String
    let author: String
    let licence: StoreLicence?
    let licenceURL: String
    let location: StoreInstallLocation
    /// Relative to the config root for a plugin, absolute for a profile.
    let installedPath: String
    let loaderEdit: StoreLoaderEdit?
    let installedAt: Date
}

struct StoreManifest: Codable {
    var version: Int
    var configRoot: String
    var configID: String
    var records: [StoreInstallRecord]
}

enum StoreInstallError: LocalizedError, Equatable {
    case manifestMismatch(String)
    case manifestTampered(String)
    case loaderEditChanged(String)

    var errorDescription: String? {
        switch self {
        case .manifestMismatch(let path):
            return "The install manifest belongs to another config folder. Refusing to use it for \(path)."
        case .manifestTampered(let reason):
            return "Refusing to uninstall from a manifest that does not match this config: \(reason)"
        case .loaderEditChanged(let path):
            return "The loader line changed on disk, so \(path) was not edited. Remove the line by hand if you still want it gone."
        }
    }
}

/// Reads and writes the install manifest under Application Support, keyed by
/// the config root. Uninstall trusts this file and nothing else.
struct StoreManifestStore {
    static let version = 1

    private let fileManager: FileManager
    private let appSupportRoot: URL

    init(fileManager: FileManager = .default, appSupportRoot: URL? = nil) {
        self.fileManager = fileManager
        self.appSupportRoot = appSupportRoot ?? SafeFileReplacer.defaultAppSupportRoot(fileManager: fileManager)
    }

    func manifestURL(forConfigRoot root: URL) -> URL {
        appSupportRoot
            .appendingPathComponent("Store", isDirectory: true)
            .appendingPathComponent(Self.key(for: root), isDirectory: true)
            .appendingPathComponent("manifest.json")
    }

    func load(configRoot: URL, configID: String) throws -> StoreManifest {
        let path = configRoot.standardizedFileURL.path
        let url = manifestURL(forConfigRoot: configRoot)
        guard fileManager.fileExists(atPath: url.path) else {
            return StoreManifest(version: Self.version, configRoot: path, configID: configID, records: [])
        }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(StoreManifest.self, from: data) else {
            throw StoreInstallError.manifestTampered("the manifest cannot be read")
        }
        guard manifest.configRoot == path else {
            throw StoreInstallError.manifestMismatch(path)
        }
        return manifest
    }

    func save(_ manifest: StoreManifest, configRoot: URL) throws {
        let url = manifestURL(forConfigRoot: configRoot)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Through SafeFileReplacer like every other save in the app, so a
        // symlinked manifest keeps its link. No config backup: the manifest
        // lives in Application Support, outside any config root, and the
        // atomic write leaves the previous manifest intact on failure.
        try SafeFileReplacer(fileManager: fileManager, appSupportRoot: appSupportRoot)
            .writeAtomicallyPreservingSymlinks(encoder.encode(manifest), to: url)
    }

    func append(_ record: StoreInstallRecord, configRoot: URL, configID: String) throws {
        var manifest = try load(configRoot: configRoot, configID: configID)
        manifest.records.append(record)
        try save(manifest, configRoot: configRoot)
    }

    func remove(recordID: UUID, configRoot: URL, configID: String) throws -> StoreInstallRecord {
        var manifest = try load(configRoot: configRoot, configID: configID)
        guard let index = manifest.records.firstIndex(where: { $0.id == recordID }) else {
            throw StoreInstallError.manifestTampered("the record is not in the manifest")
        }
        let record = manifest.records.remove(at: index)
        try save(manifest, configRoot: configRoot)
        return record
    }

    static func key(for root: URL) -> String {
        let path = root.standardizedFileURL.path
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }

        let name = root.standardizedFileURL.lastPathComponent
        let cleanName = String(name.map { character in
            character.isLetter || character.isNumber ? character : "-"
        }.prefix(40))
        return "\(cleanName.isEmpty ? "root" : cleanName)-\(String(hash, radix: 16))"
    }
}

enum StoreLoaderOutcome: Equatable {
    case inserted(entrypoint: String, line: String)
    case alreadyActive(line: String)
    /// The app did not edit a loader. The line is shown so the user can add
    /// it; an inert file is never left without saying so.
    case manual(line: String, reason: String)
}

struct StoreInstallOutcome {
    let record: StoreInstallRecord
    let installedURL: URL
    /// Nil for a setup: a profile has no loader line of its own.
    let loader: StoreLoaderOutcome?
}

/// One additional plugin file, fetched before the install starts.
/// `relativePath` is repository-rooted: one leading `plugins/` component
/// is stripped and the rest is preserved under the plugin directory, so
/// `plugins/helper.sh` lands beside the primary file, `items/x.sh` stays
/// `items/x.sh`, and `a/x.lua` and `b/x.lua` stay different files.
struct StorePluginFile: Hashable {
    let relativePath: String
    let contents: Data
}

struct StoreInstallService {
    static let pluginDirectoryName = "plugins"

    private let fileManager: FileManager
    private let replacer: SafeFileReplacer
    private let backup: ConfigBackupService
    private let activation: ConfigActivationService
    private let profiles: ProfileArchiveService
    private let manifest: StoreManifestStore

    init(fileManager: FileManager = .default, appSupportRoot: URL? = nil) {
        self.fileManager = fileManager
        let supportRoot = appSupportRoot ?? SafeFileReplacer.defaultAppSupportRoot(fileManager: fileManager)
        self.replacer = SafeFileReplacer(fileManager: fileManager, appSupportRoot: supportRoot)
        self.backup = ConfigBackupService(fileManager: fileManager)
        self.activation = ConfigActivationService()
        self.profiles = ProfileArchiveService(fileManager: fileManager, appSupportRoot: supportRoot)
        self.manifest = StoreManifestStore(fileManager: fileManager, appSupportRoot: supportRoot)
    }

    func records(configRoot: URL, configID: String) throws -> [StoreInstallRecord] {
        try manifest.load(configRoot: configRoot, configID: configID).records
    }

    /// Writes the plugin file(s) into `plugins/<entry id>/`, then adds one loader line.
    /// The caller has already shown the bytes and collected the licence
    /// acknowledgement. Extras and the primary file are one write set:
    /// every file is backed up or removed again if the install fails, and
    /// the manifest is written last.
    func installPlugin(
        _ entry: StoreEntry,
        contents: Data,
        extraFiles: [StorePluginFile] = [],
        configRoot: URL,
        configID: String
    ) throws -> StoreInstallOutcome {
        guard entry.kind == .plugin, entry.isInstallable else {
            throw StoreError.licenceMissing
        }
        guard let entryFileName = Self.pluginFileName(from: entry.path) else {
            throw StoreError.invalidEntry("The plugin path has no safe file name.")
        }

        let root = configRoot.standardizedFileURL
        let isMultiFile = !entry.files.isEmpty || !extraFiles.isEmpty
        let directory = isMultiFile
            ? root.appendingPathComponent(Self.pluginDirectoryName, isDirectory: true).appendingPathComponent(entry.id, isDirectory: true)
            : root.appendingPathComponent(Self.pluginDirectoryName, isDirectory: true)

        // Resolve and validate every destination before the first write, so
        // an unsafe extra path cannot leave a partial install behind.
        let entryDestination = try replacer.containedChild(named: entryFileName, of: directory)
        var writes: [PluginFileWrite] = []
        for extra in extraFiles {
            writes.append(PluginFileWrite(
                destination: try validatedPluginDestination(extra.relativePath, in: directory),
                contents: extra.contents
            ))
        }
        writes.append(PluginFileWrite(destination: entryDestination, contents: contents))
        // The catalogue lists the primary file again among the entry files
        // for some entries (e.g. plugins/brightness.sh beside a primary
        // items/brightness.sh), so a stripped extra can land exactly on
        // the primary destination. Same destination with identical bytes
        // is one file listed twice: keep the first write. Same destination
        // with different bytes is a real conflict and still refuses.
        var dedupedWrites: [PluginFileWrite] = []
        dedupedWrites.reserveCapacity(writes.count)
        for candidate in writes {
            if let existing = dedupedWrites.firstIndex(where: { $0.destination.path == candidate.destination.path }) {
                guard dedupedWrites[existing].contents == candidate.contents else {
                    throw StoreError.invalidEntry("Multi-file entry has duplicate file paths.")
                }
                continue
            }
            dedupedWrites.append(candidate)
        }
        writes = dedupedWrites
        let absentDirectories = absentDirectories(for: writes.map(\.destination), upTo: root)

        var written: [WrittenPluginFile] = []
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            for write in writes {
                try fileManager.createDirectory(
                    at: write.destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let resolvedTarget = replacer.resolvedFileURL(for: write.destination)
                var isDirectory: ObjCBool = false
                let targetExists = fileManager.fileExists(atPath: resolvedTarget.path, isDirectory: &isDirectory)
                let replacedExistingFile = targetExists && !isDirectory.boolValue
                var originalContents: Data?
                var backupURL: URL?
                var existingPermissions: NSNumber?
                if replacedExistingFile {
                    existingPermissions = (try? fileManager.attributesOfItem(atPath: resolvedTarget.path))?[.posixPermissions] as? NSNumber
                    originalContents = try? Data(contentsOf: resolvedTarget)
                    backupURL = try backup.backup(fileURL: write.destination, rootURL: root)
                }
                written.append(WrittenPluginFile(
                    destination: write.destination,
                    resolvedTarget: resolvedTarget,
                    wasDirectory: isDirectory.boolValue,
                    replacedExistingFile: replacedExistingFile,
                    originalContents: originalContents,
                    backupURL: backupURL,
                    existingPermissions: existingPermissions
                ))
                try replacer.writeAtomicallyPreservingSymlinks(write.contents, to: write.destination)
                if let existingPermissions {
                    try? fileManager.setAttributes([.posixPermissions: existingPermissions], ofItemAtPath: resolvedTarget.path)
                }
            }
        } catch {
            let report = rollbackPluginWrites(written, absentDirectories: absentDirectories)
            if !report.isEmpty {
                throw report.combinedError(original: error)
            }
            throw error
        }

        let relativePath = isMultiFile
            ? "\(Self.pluginDirectoryName)/\(entry.id)/\(entryFileName)"
            : "\(Self.pluginDirectoryName)/\(entryFileName)"
        let loader = insertLoaderLine(for: relativePath, root: root)

        let record = StoreInstallRecord(
            id: UUID(),
            entryID: entry.id,
            kind: .plugin,
            name: entry.name,
            author: entry.author,
            licence: entry.licence,
            licenceURL: entry.licenceURL,
            location: .configFile,
            installedPath: isMultiFile ? "\(Self.pluginDirectoryName)/\(entry.id)" : relativePath,
            loaderEdit: Self.loaderEdit(from: loader),
            installedAt: .now
        )
        do {
            try manifest.append(record, configRoot: root, configID: configID)
        } catch {
            // The files and the loader line are already on disk. A manifest
            // that cannot be written must not leave an install the app
            // cannot see, so all of it is put back before the error escapes.
            // If the loader rollback also fails, surface both failures
            // instead of hiding the leftover loader line.
            var report = RollbackReport()
            do {
                try rollbackLoader(loader, root: root)
            } catch {
                report.record(error)
            }
            report.append(rollbackPluginWrites(written, absentDirectories: absentDirectories))
            // Same RollbackReport / rollbackIncomplete contract as
            // ConfigActivationService.restore (see RollbackReport): the
            // original error first, then every rollback failure in order.
            if !report.isEmpty {
                throw report.combinedError(original: error)
            }
            throw error
        }
        return StoreInstallOutcome(record: record, installedURL: entryDestination, loader: loader)
    }

    /// Reverts a loader line the installer just added.
    private func rollbackLoader(_ loader: StoreLoaderOutcome, root: URL) throws {
        guard let edit = Self.loaderEdit(from: loader) else { return }
        let plan = try loaderRevertPlan(edit, root: root)
        try backupRemoval(of: plan.url, root: root)
        try replacer.writeAtomicallyPreservingSymlinks(
            plan.mark + plan.revertedContents,
            to: plan.url
        )
    }

    /// Copies a fetched setup tree into a new profile. The live config is not
    /// touched, so the setup stays separate and fully editable.
    func installSetup(
        _ entry: StoreEntry,
        tree: URL,
        configRoot: URL,
        configID: String
    ) throws -> StoreInstallOutcome {
        guard entry.kind == .setup, entry.isInstallable else {
            throw StoreError.licenceMissing
        }

        let profileName = uniqueProfileName(entry.name, configID: configID)
        let profileURL = try profiles.saveProfile(named: profileName, from: tree, configID: configID)

        let record = StoreInstallRecord(
            id: UUID(),
            entryID: entry.id,
            kind: .setup,
            name: entry.name,
            author: entry.author,
            licence: entry.licence,
            licenceURL: entry.licenceURL,
            location: .profile,
            installedPath: profileURL.standardizedFileURL.path,
            loaderEdit: nil,
            installedAt: .now
        )
        let root = configRoot.standardizedFileURL
        do {
            try manifest.append(record, configRoot: root, configID: configID)
        } catch {
            // The profile is already on disk. A manifest that cannot be
            // written must not leave an invisible profile behind, and a
            // cleanup that fails is reported with the original error
            // instead of replacing it silently.
            var report = RollbackReport()
            do {
                try fileManager.removeItem(at: profileURL)
            } catch {
                report.record(error)
            }
            if !report.isEmpty {
                throw report.combinedError(original: error)
            }
            throw error
        }
        return StoreInstallOutcome(record: record, installedURL: profileURL, loader: nil)
    }

    /// Removes exactly the recorded path and reverts exactly the recorded
    /// loader line. Every check runs before the first mutation.
    /// For multi-file plugins, removes the entire recorded folder.
    @discardableResult
    func uninstall(recordID: UUID, configRoot: URL, configID: String) throws -> [URL] {
        let root = configRoot.standardizedFileURL
        let manifestStore = manifest
        let record = try manifestStore.load(configRoot: root, configID: configID)
            .records
            .first { $0.id == recordID }
        guard let record else {
            throw StoreInstallError.manifestTampered("the record is not in the manifest")
        }

        switch record.location {
        case .configFile:
            let targetURL = try validatedRelativeURL(record.installedPath, root: root)
            let loaderPlan = try record.loaderEdit.map { edit in
                try loaderRevertPlan(edit, root: root)
            }

            var removed: [URL] = []
            if replacer.itemExists(at: targetURL) {
                // A dangling symlink has no bytes to back up, and the
                // backup copy would fail on its missing target. Removing
                // the recorded path removes the link itself, so the
                // uninstall still drops it.
                if fileManager.fileExists(atPath: targetURL.path) {
                    _ = try backup.backup(fileURL: targetURL, rootURL: root)
                }
                try fileManager.removeItem(at: targetURL)
                removed.append(targetURL)
            }
            if let loaderPlan {
                // The file is gone now. A loader write that fails leaves the
                // record in the manifest, and the retry can still revert the
                // line because the line is still there.
                try backupRemoval(of: loaderPlan.url, root: root)
                let current = try String(contentsOf: loaderPlan.url, encoding: .utf8)
                guard current == loaderPlan.originalContents else {
                    throw StoreInstallError.loaderEditChanged(loaderPlan.url.lastPathComponent)
                }
                try replacer.writeAtomicallyPreservingSymlinks(
                    loaderPlan.mark + loaderPlan.revertedContents,
                    to: loaderPlan.url
                )
            }
            _ = try manifestStore.remove(recordID: recordID, configRoot: root, configID: configID)
            if let loaderPlan {
                removed.append(loaderPlan.url)
            }
            return removed

        case .profile:
            let profileURL = try validatedProfileURL(record.installedPath, configID: configID)
            guard fileManager.fileExists(atPath: profileURL.path) else {
                throw StoreInstallError.manifestTampered("the profile does not exist")
            }
            try fileManager.removeItem(at: profileURL)
            _ = try manifestStore.remove(recordID: recordID, configRoot: root, configID: configID)
            return [profileURL]
        }
    }

    private func insertLoaderLine(for relativePath: String, root: URL) -> StoreLoaderOutcome {
        // The loader path is the relative path with the leading "plugins/"
        // stripped, so a multi-file plugin at plugins/<id>/<file> becomes
        // <id>/<file> and a single-file plugin at plugins/<file> stays <file>.
        let loaderPath = Self.strippingPluginDirectoryPrefix(relativePath)
        let fileName = (relativePath as NSString).lastPathComponent
        let nsName = fileName as NSString
        let line: String?
        switch nsName.pathExtension.lowercased() {
        case "lua":
            let module = "plugins." + (loaderPath as NSString)
                .deletingPathExtension
                .replacingOccurrences(of: "/", with: ".")
            line = "require(\"\(module)\")"
        case "sh", "bash", "zsh":
            line = "source \"$CONFIG_DIR/plugins/\(loaderPath)\""
        default:
            line = nil
        }
        guard let line else {
            return .manual(
                line: "No loader line is known for \(fileName).",
                reason: "The app only knows how to load .lua and shell plugin files."
            )
        }
        guard let entrypoint = entrypoint(in: root),
              let text = try? String(contentsOf: entrypoint, encoding: .utf8) else {
            return .manual(
                line: line,
                reason: "No entrypoint was found, so the line must be added by hand."
            )
        }

        let entrypointIsLua = LuaSourceDetection.isLua(text)
        // Extension decides for .lua/.sh plugin files (the only cases that
        // reach here: other extensions returned `manual` above), so no
        // plugin bytes are read for this check.
        let fileIsLua = LuaSourceDetection.isLuaFile(at: URL(fileURLWithPath: fileName), contents: "")
        guard entrypointIsLua == fileIsLua else {
            return .manual(
                line: line,
                reason: "\(entrypoint.lastPathComponent) and \(fileName) use different languages, so the line was not added."
            )
        }

        do {
            try activation.insertLoaderLine(line, into: entrypoint, rootURL: root)
            return .inserted(entrypoint: entrypoint.lastPathComponent, line: line)
        } catch ActivationUpdateError.duplicateLoaderLine {
            return .alreadyActive(line: line)
        } catch {
            return .manual(line: line, reason: error.localizedDescription)
        }
    }

    private static func loaderEdit(from outcome: StoreLoaderOutcome) -> StoreLoaderEdit? {
        switch outcome {
        case .inserted(let entrypoint, let line):
            return StoreLoaderEdit(entrypointPath: entrypoint, line: line)
        case .alreadyActive, .manual:
            return nil
        }
    }

    private func entrypoint(in root: URL) -> URL? {
        ConfigEntrypoints.existing(in: root).first
    }

    private struct PluginFileWrite {
        let destination: URL
        let contents: Data
    }

    /// State of one destination before it was overwritten, for rollback.
    private struct WrittenPluginFile {
        let destination: URL
        let resolvedTarget: URL
        let wasDirectory: Bool
        let replacedExistingFile: Bool
        let originalContents: Data?
        let backupURL: URL?
        let existingPermissions: NSNumber?
    }

    private struct LoaderRevertPlan {
        let url: URL
        let mark: String
        let originalContents: String
        let revertedContents: String
    }

    private func loaderRevertPlan(_ edit: StoreLoaderEdit, root: URL) throws -> LoaderRevertPlan {
        let url = try validatedRelativeURL(edit.entrypointPath, root: root)
        let data = try Data(contentsOf: url)
        let mark = ByteOrderMark.mark(of: data)
        guard let text = String(data: data, encoding: .utf8) else {
            throw StoreError.unsupportedContent
        }
        let contents = ByteOrderMark.stripping(from: text)
        // Preserved lines, not a split on LF: a CRLF pair is one
        // Character, so a full-CRLF file would read as one line and
        // the loader line would never be found to revert.
        var preserved = LoaderLine.splitPreservingNewlines(in: contents)
        let matches = preserved.lines.indices.filter {
            preserved.lines[$0].trimmingCharacters(in: .whitespaces) == edit.line.trimmingCharacters(in: .whitespaces)
        }
        guard matches.count == 1 else {
            throw StoreInstallError.loaderEditChanged(url.lastPathComponent)
        }
        preserved.lines.remove(at: matches[0])
        if preserved.separators.indices.contains(matches[0]) {
            preserved.separators.remove(at: matches[0])
        }
        return LoaderRevertPlan(url: url,
                                mark: mark,
                                originalContents: text,
                                revertedContents: preserved.contents)
    }

    private func backupRemoval(of url: URL, root: URL) throws {
        if fileManager.fileExists(atPath: url.path) {
            _ = try backup.backup(fileURL: url, rootURL: root)
        }
    }

    // MARK: - Path checks

    private func validatedRelativeURL(_ relativePath: String, root: URL) throws -> URL {
        try validatedContainedURL(relativePath, root: root) { StoreInstallError.manifestTampered($0) }
    }

    /// Containment-checked destination for an extra file. Catalogue paths
    /// are repository-rooted, so one leading plugins directory component is
    /// stripped and the remainder is preserved: plugins/helper.sh lands
    /// beside the primary file, other paths keep every component.
    private func validatedPluginDestination(_ relativePath: String, in directory: URL) throws -> URL {
        // Catalogue paths are repository-rooted, and upstream helpers sit
        // under the plugins directory in their repo while addressing siblings
        // from this plugin folder. Drop exactly one leading component; keep
        // all other paths verbatim. The effective path is the string that
        // gets validated and joined onto the directory.
        let effectiveRelativePath = Self.strippingPluginDirectoryPrefix(relativePath)
        return try validatedContainedURL(effectiveRelativePath, root: directory) { _ in
            StoreError.invalidEntry("Multi-file entry has an unsafe path: \(relativePath)")
        }
    }

    /// The canonical safe-relative-path check on the effective path, then
    /// strict containment under root. A root itself is not inside itself,
    /// so an effective path of only dot components fails containment.
    private func validatedContainedURL(
        _ effectiveRelativePath: String,
        root: URL,
        makeError: (String) -> Error
    ) throws -> URL {
        guard ConfigPath.isSafeRelativePath(effectiveRelativePath) else {
            throw makeError("an unsafe relative path")
        }
        let url = root.appendingPathComponent(effectiveRelativePath).standardizedFileURL
        // Resolved containment, the write-guard policy: a symlinked
        // subfolder of a reused plugin folder must not redirect the
        // write outside the root. Not-yet-created tails resolve
        // through their existing prefix.
        guard ConfigPath.isResolvedInside(url, root: root) else {
            throw makeError("a path outside the config folder")
        }
        return url
    }

    /// One leading plugins directory component, named by the
    /// pluginDirectoryName constant, stripped from a repository-rooted path.
    private static func strippingPluginDirectoryPrefix(_ path: String) -> String {
        let prefix = "\(pluginDirectoryName)/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    private func validatedProfileURL(_ absolutePath: String, configID: String) throws -> URL {
        guard absolutePath.hasPrefix("/") else {
            throw StoreInstallError.manifestTampered("a profile path that is not absolute")
        }
        let url = URL(fileURLWithPath: absolutePath).standardizedFileURL
        let profilesRoot = profiles.profilesRoot(for: configID).standardizedFileURL
        // A profile path is a file directly in the profile folder.
        guard let relative = ConfigPath.relativePath(of: url, from: profilesRoot),
              !relative.contains("/") else {
            throw StoreInstallError.manifestTampered("a profile path outside the profile folder")
        }
        return url
    }

    // MARK: - Helpers

    /// Directories missing before the install, deepest first, so rollback
    /// can remove the ones this call created and no others.
    private func absentDirectories(for destinations: [URL], upTo boundary: URL) -> [URL] {
        let boundary = boundary.standardizedFileURL
        var result: [URL] = []
        var seen = Set<String>()
        for destination in destinations {
            var current = destination.standardizedFileURL.deletingLastPathComponent()
            while ConfigPath.relativePath(of: current, from: boundary) != nil {
                if replacer.itemExists(at: current) { break }
                if seen.insert(current.path).inserted {
                    result.append(current)
                }
                current = current.deletingLastPathComponent()
            }
        }
        return result.sorted { $0.pathComponents.count > $1.pathComponents.count }
    }

    /// Puts every file written by one install call back: overwritten files
    /// get their original bytes back, created files are removed (through a
    /// symlink, its target is removed so the link itself survives).
    /// Returns every failure instead of discarding it, so the caller can
    /// surface an incomplete rollback in the thrown error.
    private func rollbackPluginWrites(_ written: [WrittenPluginFile], absentDirectories: [URL]) -> RollbackReport {
        var report = RollbackReport()
        for file in written.reversed() {
            if file.wasDirectory { continue }
            if file.replacedExistingFile {
                if let originalContents = file.originalContents {
                    do {
                        try replacer.writeAtomicallyPreservingSymlinks(originalContents, to: file.destination)
                    } catch {
                        report.record(error)
                    }
                } else if let backupURL = file.backupURL {
                    do {
                        let data = try Data(contentsOf: backupURL)
                        try replacer.writeAtomicallyPreservingSymlinks(data, to: file.destination)
                    } catch {
                        report.record(error)
                    }
                } else {
                    report.record(NSError(domain: "StoreInstallService.rollback", code: 1, userInfo: [NSLocalizedDescriptionKey: "no original contents or backup to restore \(file.destination.path)"]))
                }
                // The atomic restore lands with default permissions, the
                // same loss the success path repairs: put the pre-install
                // mode back so an executable stays executable after rollback.
                if let existingPermissions = file.existingPermissions {
                    do {
                        try fileManager.setAttributes([.posixPermissions: existingPermissions], ofItemAtPath: file.resolvedTarget.path)
                    } catch {
                        report.record(error)
                    }
                }
            } else if replacer.itemExists(at: file.resolvedTarget) {
                // An absent target needs no removal; only a target that
                // rollback must remove counts as a rollback failure.
                do {
                    try fileManager.removeItem(at: file.resolvedTarget)
                } catch {
                    report.record(error)
                }
            }
        }
        for directory in absentDirectories {
            guard replacer.itemExists(at: directory) else { continue }
            do {
                try fileManager.removeItem(at: directory)
            } catch {
                report.record(error)
            }
        }
        return report
    }

    static func pluginFileName(from path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let name = (trimmed as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { return nil }
        return name
    }

    private func uniqueProfileName(_ base: String, configID: String) -> String {
        let existing = Set(profiles.listProfiles(for: configID).map(\.name))
        guard existing.contains(base) else { return base }
        var index = 2
        while existing.contains("\(base) \(index)") {
            index += 1
        }
        return "\(base) \(index)"
    }
}
