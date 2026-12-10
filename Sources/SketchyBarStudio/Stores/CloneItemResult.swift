import Foundation

/// The result of a clone.
struct CloneItemResult {
    /// The file that was written.
    let fileURL: URL
    /// The text that was written.
    let contents: String
    /// The loader file that was changed.
    let loaderURL: URL?
    /// True when the loader line was added.
    let didAddLoaderLine: Bool
    /// Why the loader line was not added.
    let loaderFailureMessage: String?
}
