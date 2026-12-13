import Foundation

/// Owns the saved profiles of the open config and of every config of
/// the library, and the save and restore operations on them.
///
/// Extracted from `SketchyBarStore+Profiles.swift` (round-19
/// decomposition). Behavior is unchanged: the store forwards its
/// former API here, and this controller touches the store only
/// through the narrow ports below, injected by the store after
/// creation (see `SketchyBarStore.attachControllers`). The text of
/// the new-profile form (`profileName`) stays on the store, because
/// the settings view binds to it with `$store...`.
@MainActor
final class ProfileController: ObservableObject {
    // Ports to the store, injected by the store after creation. Each
    // closure is one narrow thing this controller needs; it never sees
    // the whole store.
    var setStatusHandler: (String, StatusKind) -> Void = { _, _ in }
    var configsProvider: () -> [ConfigWorkspace] = { [] }
    var configRootProvider: () -> URL = { URL(fileURLWithPath: "/") }
    var selectedConfigProfileIDProvider: () -> String = { "default" }
    var selectedConfigNameProvider: () -> String? = { nil }
    var hasUnsavedChangesInCurrentRootHandler: () -> Bool = { false }
    var reloadAsyncHandler: () -> Void = {}

    /// The service that lists, saves and restores the archives. A
    /// stateless value type, so this controller owns its copy instead
    /// of borrowing the store's.
    let profileService = ProfileArchiveService()

    /// The saved profiles of the config the app has open.
    @Published private(set) var profiles: [ConfigProfile] = []
    /// The saved profiles of every config of the library.
    ///
    /// The profiles of a config live in the archive of that config, so the
    /// preview pane can offer the profile of another config too.
    @Published private(set) var libraryProfiles: [BarRenderProfile] = []

    func replaceProfiles(_ profiles: [ConfigProfile]) {
        self.profiles = profiles
    }

    func replaceLibraryProfiles(_ profiles: [BarRenderProfile]) {
        libraryProfiles = profiles
    }

    /// Reads the saved profiles of the config with that id.
    func refreshProfiles(for configID: String) {
        profiles = profileService.listProfiles(for: configID)
    }

    /// Reads the saved profiles of every config of the library.
    func refreshLibraryProfiles() {
        libraryProfiles = configsProvider().flatMap { config in
            profileService.listProfiles(for: config.id).map { profile in
                BarRenderProfile(config: config, profile: profile)
            }
        }
    }

    func saveProfile(named name: String) {
        let root = configRootProvider()
        let configID = selectedConfigProfileIDProvider()
        setStatusHandler("Saving profile…", .info)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try ProfileArchiveService().saveProfile(named: name, from: root, configID: configID)
                await self?.finishProfileSave(configID: configID)
            } catch {
                await self?.finishProfileSaveFailure(error)
            }
        }
    }

    /// Takes over a profile that was copied in the background.
    private func finishProfileSave(configID: String) {
        refreshLibraryProfiles()
        // The user may have switched configs while the save ran in the
        // background; the freshly listed profiles belong to the captured
        // config, so they may replace the visible list only when that
        // config is still the open one.
        guard configID == selectedConfigProfileIDProvider() else { return }
        profiles = profileService.listProfiles(for: configID)
        setStatusHandler("Saved profile for \(selectedConfigNameProvider() ?? "config").", .success)
    }

    private func finishProfileSaveFailure(_ error: Error) {
        setStatusHandler("Profile save failed: \(error.localizedDescription)", .error)
    }

    func restore(profile: ConfigProfile) {
        guard !hasUnsavedChangesInCurrentRootHandler() else {
            setStatusHandler("Save or discard all edits in this config before restoring a profile.", .warning)
            return
        }
        let root = configRootProvider()
        setStatusHandler("Restoring \(profile.name)…", .info)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try ProfileArchiveService().restore(profile: profile, to: root)
                await self?.finishProfileRestore(profile)
            } catch {
                await self?.finishProfileRestoreFailure(error)
            }
        }
    }

    /// Takes over a profile that was restored in the background.
    private func finishProfileRestore(_ profile: ConfigProfile) {
        reloadAsyncHandler()
        setStatusHandler("Restored \(profile.name). A timestamped copy of the previous config was kept in the app's Application Support folder.", .success)
    }

    private func finishProfileRestoreFailure(_ error: Error) {
        setStatusHandler("Restore failed: \(error.localizedDescription)", .error)
    }
}