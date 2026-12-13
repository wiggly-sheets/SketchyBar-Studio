import Foundation

extension SketchyBarStore {
    func saveProfile() {
        let name = profileName
        profileName = ""
        profileController.saveProfile(named: name)
    }

    func restore(profile: ConfigProfile) {
        profileController.restore(profile: profile)
    }

    /// Reads the saved profiles of every config of the library.
    ///
    /// The profiles of a config live in the archive of that config, so the
    /// preview pane can offer the profile of another config too.
    func refreshLibraryProfiles() {
        profileController.refreshLibraryProfiles()
    }
}