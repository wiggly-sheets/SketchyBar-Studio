import Foundation

extension SketchyBarStore {
    func saveProfile() {
        let name = profileName
        let root = configRoot
        let configID = selectedConfigProfileID
        profileName = ""
        setStatus("Saving profile…", kind: .info)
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
        setStatus("Saved profile for \(selectedConfig?.name ?? "config").", kind: .success)
    }

    private func finishProfileSaveFailure(_ error: Error) {
        setStatus("Profile save failed: \(error.localizedDescription)", kind: .error)
    }

    func restore(profile: ConfigProfile) {
        guard !hasUnsavedChanges(in: configRoot) else {
            setStatus("Save or discard all edits in this config before restoring a profile.", kind: .warning)
            return
        }
        let root = configRoot
        setStatus("Restoring \(profile.name)…", kind: .info)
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
        setStatus("Restored \(profile.name). A timestamped copy of the previous config was kept in the app's Application Support folder.", kind: .success)
    }

    private func finishProfileRestoreFailure(_ error: Error) {
        setStatus("Restore failed: \(error.localizedDescription)", kind: .error)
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
