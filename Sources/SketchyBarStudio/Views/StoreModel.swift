import Foundation
import SwiftUI

/// Renders README markdown. A parse failure falls back to the plain text, so
/// a malformed README never leaves an empty pane.
enum StoreMarkdown {
    static func rendered(_ text: String) -> AttributedString {
        rendered(text) { markdown in
            try AttributedString(
                markdown: markdown,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
            )
        }
    }

    static func rendered(
        _ text: String,
        parse: (String) throws -> AttributedString
    ) -> AttributedString {
        (try? parse(text)) ?? AttributedString(text)
    }
}

/// A dependency install succeeded but a required dep is still missing.
struct StoreDependencyUnresolved: Identifiable {
    let entryID: String
    let entryName: String
    let missingDependencies: [StoreDependency]
    var id: String { entryID }
}

@MainActor
final class StoreModel: ObservableObject {
    enum Preview: Equatable {
        case idle
        case loading
        case text(String)
        case unavailable(String)
        case failed(String)
    }

    enum Readme: Equatable {
        case idle
        case loading
        case loaded(String)
        case unavailable(String)
    }

    enum Setup: Equatable {
        case idle
        case loading
        case staged(files: [StoreStagedFile], totalBytes: Int64)
        case failed(String)
    }

    @Published var kind: StoreEntryKind = .plugin {
        didSet { selectFirstVisibleEntry() }
    }
    @Published var selectedID: String?
    @Published var preview: Preview = .idle
    @Published var readme: Readme = .idle
    @Published var setup: Setup = .idle
    @Published var records: [StoreInstallRecord] = []
    @Published var installCandidate: StoreEntry?
    @Published var uninstallCandidate: StoreInstallRecord?
    /// A dependency install succeeded but a required dep is still missing.
    @Published var resolveCandidate: StoreDependencyUnresolved?
    @Published var errorMessage = ""
    @Published var statusMessage = ""
    @Published var isWorking = false

    // MARK: - Dependency check state
    enum DependencyCheckState: Equatable {
        case idle
        case checking
        case checked
    }
    @Published private(set) var dependencyCheckState: DependencyCheckState = .idle
    /// Presence results keyed by dependency name, for the entry shown in the
    /// install sheet. Re-checked at install time.
    private var dependencyPresences: [String: StoreDependencyPresence] = [:]

    private let dependencyService: StoreDependencyService
    private let userDefaults: UserDefaults

    var dependencyPolicy: StoreDependencyPolicy {
        StoreDependencyPolicy(rawValue: userDefaults.string(forKey: "store.dependencyPolicy") ?? "") ?? .ask
    }

    func reloadDependencyStatus(for entry: StoreEntry) {
        dependencyCheckState = .checking
        dependencyPresences = [:]
        Task { await checkDependencies(for: entry) }
    }

    func dependencyStatus(for entry: StoreEntry) -> [StoreDependencyPresence] {
        entry.dependencies.map { dependencyPresences[$0.name] ?? .missing }
    }

    private func checkDependencies(for entry: StoreEntry) async {
        let presences = await dependencyService.check(entry.dependencies)
        await MainActor.run {
            var updated: [String: StoreDependencyPresence] = [:]
            for (dep, status) in zip(entry.dependencies, presences) {
                updated[dep.name] = status
            }
            self.dependencyPresences = updated
            self.dependencyCheckState = .checked
        }
    }

    func cancelResolve() {
        resolveCandidate = nil
    }

    func resolve(_ unresolved: StoreDependencyUnresolved) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        // Re-check presence first (no install attempt).
        let postCheck = await dependencyService.check(unresolved.missingDependencies)
        var stillMissing: [StoreDependency] = []
        for (dep, status) in zip(unresolved.missingDependencies, postCheck) {
            if dep.required && status == .missing {
                stillMissing.append(dep)
            }
        }
        if stillMissing.isEmpty {
            resolveCandidate = nil
            return
        }

        // Still missing — offer to retry. For automatic policy, re-attempt.
        let policy = dependencyPolicy
        if policy == .automatic {
            for dep in stillMissing where dep.kind == .formula || dep.kind == .cask {
                _ = await dependencyService.install(dep) { line in
                    await MainActor.run { self.statusMessage = line }
                }
            }
            // Final re-check
            let final = await dependencyService.check(unresolved.missingDependencies)
            let finalMissing = zip(unresolved.missingDependencies, final).compactMap { dep, status in
                dep.required && status == .missing ? dep : nil
            }
            if finalMissing.isEmpty {
                resolveCandidate = nil
            } else {
                resolveCandidate = StoreDependencyUnresolved(
                    entryID: unresolved.entryID,
                    entryName: unresolved.entryName,
                    missingDependencies: finalMissing
                )
            }
        } else {
            resolveCandidate = StoreDependencyUnresolved(
                entryID: unresolved.entryID,
                entryName: unresolved.entryName,
                missingDependencies: stillMissing
            )
        }
    }

    let configRoot: URL
    let configID: String

    private let client: StoreClient
    private let installer: StoreInstallService
    private var previewTask: Task<Void, Never>?
    /// The inspected tree. Install copies from it instead of fetching again.
    private(set) var stagedTree: StoreTree?
    private(set) var stagedEntryID: String?

    init(
        configRoot: URL,
        configID: String,
        appSupportRoot: URL? = nil,
        client: StoreClient? = nil,
        dependencyService: StoreDependencyService = .shared,
        userDefaults: UserDefaults = .standard
    ) {
        self.configRoot = configRoot
        self.configID = configID
        self.client = client ?? StoreClient()
        self.installer = StoreInstallService(appSupportRoot: appSupportRoot)
        self.dependencyService = dependencyService
        self.userDefaults = userDefaults
        selectFirstVisibleEntry()
    }

    var visibleEntries: [StoreEntry] {
        StoreCatalogue.entries.filter { $0.kind == kind }
    }

    var selectedEntry: StoreEntry? {
        visibleEntries.first { $0.id == selectedID }
    }

    var previewText: String? {
        if case .text(let text) = preview { return text }
        return nil
    }

    var readmeText: String? {
        if case .loaded(let text) = readme { return text }
        return nil
    }

    var isSetupStaged: Bool {
        stagedEntryID != nil && stagedEntryID == selectedID
    }

    func selectFirstVisibleEntry() {
        guard selectedEntry == nil else { return }
        selectedID = visibleEntries.first?.id
    }

    /// Starts the fetch for the selected entry. The staging of the previous
    /// entry is dropped first, so at most one tree is on disk.
    func loadSelectedPreview() {
        previewTask?.cancel()
        discardStaging()
        preview = .idle
        readme = .idle
        guard let entry = selectedEntry else { return }
        previewTask = Task { await inspect(entry) }
    }

    /// Fetches the README and the plugin content, or stages the setup tree.
    /// Exposed for tests: no Task is spawned here.
    func inspect(_ entry: StoreEntry) async {
        guard selectedID == entry.id else { return }

        readme = .loading
        if entry.kind == .setup {
            setup = .loading
            preview = .unavailable("The setup is staged before it is installed.")
        } else {
            preview = .loading
        }

        guard entry.isInstallable else {
            readme = .unavailable(entry.rawFileURLString)
            preview = .unavailable("No verified permissive licence, so the content is not fetched.")
            setup = .idle
            return
        }

        let readmeResult = await client.readme(for: entry)
        guard selectedID == entry.id else { return }
        switch readmeResult {
        case .loaded(let readme):
            self.readme = .loaded(readme.text)
        case .unavailable(let url):
            self.readme = .unavailable(url)
        }

        switch entry.kind {
        case .plugin:
            do {
                let data = try await client.fetchPluginFile(entry)
                guard selectedID == entry.id else { return }
                preview = .text(String(decoding: data, as: UTF8.self))
            } catch {
                guard selectedID == entry.id else { return }
                preview = .failed(message(for: error))
            }
        case .setup:
            await stage(entry)
        }
    }

    func inspectSelectedSetup() {
        guard let entry = selectedEntry, entry.kind == .setup else { return }
        Task { await stage(entry) }
    }

    private func stage(_ entry: StoreEntry) async {
        guard selectedID == entry.id else { return }
        do {
            let tree = try await client.fetchSetupTree(entry)
            guard selectedID == entry.id else {
                tree.remove()
                return
            }
            do {
                let files = try tree.fileList()
                stagedTree?.remove()
                stagedTree = tree
                stagedEntryID = entry.id
                setup = .staged(files: files, totalBytes: files.reduce(0) { $0 + $1.size })
            } catch {
                tree.remove()
                setup = .failed(message(for: error))
            }
        } catch {
            guard selectedID == entry.id else { return }
            setup = .failed(message(for: error))
        }
    }

    func discardStaging() {
        stagedTree?.remove()
        stagedTree = nil
        stagedEntryID = nil
        setup = .idle
    }

    func canInstall(_ entry: StoreEntry) -> Bool {
        guard entry.isInstallable else { return false }
        switch entry.kind {
        case .plugin:
            return previewText != nil
        case .setup:
            return isSetupStaged
        }
    }

    func beginInstall(_ entry: StoreEntry) {
        errorMessage = ""
        statusMessage = ""
        installCandidate = entry
    }

    func install(_ entry: StoreEntry, policyOverride: StoreDependencyPolicy? = nil) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        errorMessage = ""

        do {
            // Re-check dependencies at install time.
            let presences = await dependencyService.check(entry.dependencies)
            var updated: [String: StoreDependencyPresence] = [:]
            for (dep, status) in zip(entry.dependencies, presences) {
                updated[dep.name] = status
            }
            self.dependencyPresences = updated
            self.dependencyCheckState = .checked

            // Check for required deps that are missing and cannot be auto-installed.
            let policy = policyOverride ?? dependencyPolicy
            let missingRequired = zip(entry.dependencies, presences).compactMap { dep, status -> StoreDependency? in
                if dep.required && status == .missing {
                    // If automatic, we'll try to install formula/cask deps.
                    if policy == .automatic && (dep.kind == .formula || dep.kind == .cask) {
                        return nil
                    }
                    return dep
                }
                return nil
            }
            if !missingRequired.isEmpty {
                errorMessage = "Required dependencies missing: " + missingRequired.map(\.name).joined(separator: ", ")
                return
            }

            // Automatic install for formula/cask deps.
            if policy == .automatic {
                let toInstall = zip(entry.dependencies, presences).compactMap { dep, status -> StoreDependency? in
                    if dep.required && status == .missing && (dep.kind == .formula || dep.kind == .cask) {
                        return dep
                    }
                    return nil
                }
                var failedRequiredDependencies: [String] = []
                for dep in toInstall {
                    let result = await dependencyService.install(dep) { line in
                        // Stream output to status message so the user sees progress.
                        await MainActor.run {
                            self.statusMessage = line
                        }
                    }
                    if dep.required && (result.status != .present || (result.exitCode ?? 0) != 0) {
                        failedRequiredDependencies.append(dep.name)
                    }
                }
                if !failedRequiredDependencies.isEmpty {
                    errorMessage = "Required dependencies failed to install: " + failedRequiredDependencies.joined(separator: ", ")
                    return
                }
            }

            let outcome: StoreInstallOutcome
            switch entry.kind {
            case .plugin:
                let data = try await client.fetchPluginFile(entry)
                // Fetch every extra file before the install starts, so a
                // fetch failure writes nothing. The service then writes
                // extras and primary file in one call and rolls all of
                // them back if any write fails.
                var extraFiles: [StorePluginFile] = []
                for extraPath in entry.files {
                    let extraData = try await client.fetchFile(entry, path: extraPath)
                    extraFiles.append(StorePluginFile(relativePath: extraPath, contents: extraData))
                }
                outcome = try installer.installPlugin(
                    entry,
                    contents: data,
                    extraFiles: extraFiles,
                    configRoot: configRoot,
                    configID: configID
                )
            case .setup:
                guard let tree = stagedTree, stagedEntryID == entry.id else {
                    throw StoreError.invalidEntry("Inspect the setup files before installing it.")
                }
                outcome = try installer.installSetup(
                    entry,
                    tree: tree.contents,
                    configRoot: configRoot,
                    configID: configID
                )
            }
            statusMessage = status(for: outcome, entry: entry)
            installCandidate = nil
            discardStaging()
            reloadRecords()

            // Post-check: if required deps are still missing, show resolve sheet.
            let postCheck = await dependencyService.check(entry.dependencies)
            let stillMissing = zip(entry.dependencies, postCheck).compactMap { dep, status -> StoreDependency? in
                if dep.required && status == .missing { return dep }
                return nil
            }
            if !stillMissing.isEmpty {
                self.resolveCandidate = StoreDependencyUnresolved(
                    entryID: entry.id,
                    entryName: entry.name,
                    missingDependencies: stillMissing
                )
            }
        } catch {
            errorMessage = message(for: error)
        }
    }

    func reloadRecords() {
        do {
            records = try installer.records(configRoot: configRoot, configID: configID)
        } catch {
            records = []
            errorMessage = message(for: error)
        }
    }

    func beginUninstall(_ record: StoreInstallRecord) {
        uninstallCandidate = record
    }

    func cancelUninstall() {
        uninstallCandidate = nil
    }

    func uninstallDescription(for record: StoreInstallRecord) -> String {
        var lines = ["Removed path: \(record.installedPath)"]
        if let edit = record.loaderEdit {
            lines.append("Reverted loader line in \(edit.entrypointPath): \(edit.line)")
        }
        if record.location == .profile {
            lines.append("Only this profile folder is removed. Your config folder is not touched.")
        }
        return lines.joined(separator: "\n")
    }

    func confirmUninstall() {
        guard let record = uninstallCandidate else { return }
        uninstallCandidate = nil
        errorMessage = ""
        do {
            let removed = try installer.uninstall(recordID: record.id, configRoot: configRoot, configID: configID)
            statusMessage = "Removed \(removed.map(\.lastPathComponent).joined(separator: ", "))."
            reloadRecords()
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func status(for outcome: StoreInstallOutcome, entry: StoreEntry) -> String {
        if entry.kind == .setup {
            return "Added the setup as the profile \(outcome.installedURL.lastPathComponent). It is separate from your config."
        }
        switch outcome.loader {
        case .inserted(let entrypoint, let line):
            return "Installed \(outcome.record.installedPath) and added \(line) to \(entrypoint)."
        case .alreadyActive(let line):
            return "Installed \(outcome.record.installedPath). \(line) was already in the loader."
        case .manual(let line, let reason):
            return "Installed \(outcome.record.installedPath). Add this line yourself: \(line) — \(reason)"
        case nil:
            return "Installed \(outcome.record.installedPath)."
        }
    }

    private func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
