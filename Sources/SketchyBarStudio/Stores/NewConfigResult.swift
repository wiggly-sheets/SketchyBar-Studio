import Foundation

/// The result of creating a new config.
struct NewConfigResult {
    /// The folder of the new config.
    let rootURL: URL
    /// The files that were written.
    let fileURLs: [URL]
    /// The entry of the config library.
    let configID: ConfigWorkspace.ID
}
