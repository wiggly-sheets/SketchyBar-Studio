import Foundation

extension SketchyBarStore {
    func saveProfile() {
        let name = profileName
        let root = configRoot
        let configID = selectedConfigProfileID
        profileName = ""
        statusMessage = "Saving profile…"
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
        profiles = profileService.listProfiles(for: configID)
        refreshLibraryProfiles()
        statusMessage = "Saved profile for \(selectedConfig?.name ?? "config")."
    }

    private func finishProfileSaveFailure(_ error: Error) {
        statusMessage = "Profile save failed: \(error.localizedDescription)"
    }

    func restore(profile: ConfigProfile) {
        guard !hasUnsavedChanges(in: configRoot) else {
            statusMessage = "Save or discard all edits in this config before restoring a profile."
            return
        }
        let root = configRoot
        statusMessage = "Restoring \(profile.name)…"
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
        reloadAsync()
        statusMessage = "Restored \(profile.name). A timestamped copy of the previous config was kept in the app's Application Support folder."
    }

    private func finishProfileRestoreFailure(_ error: Error) {
        statusMessage = "Restore failed: \(error.localizedDescription)"
    }

    /// Reads the saved profiles of every config of the library.
    ///
    /// The profiles of a config live in the archive of that config, so the
    /// preview pane can offer the profile of another config too.
    func refreshLibraryProfiles() {
        libraryProfiles = configs.flatMap { config in
            profileService.listProfiles(for: config.id).map { profile in
                BarRenderProfile(config: config, profile: profile)
            }
        }
    }
}
