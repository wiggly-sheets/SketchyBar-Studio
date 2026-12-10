import Foundation

/// A signature of files on disk, for the caches that follow a config.
enum FileSignature {
    /// Hashes the canonical path, the modification date and the size of
    /// every file, in order.
    ///
    /// The path is standardized, so the same file reached by two spellings
    /// gets one key. The signature only decides a cache hit or miss; it is
    /// never used to read or write a file.
    static func of(_ urls: [URL]) -> Int {
        var hasher = Hasher()
        for url in urls {
            let canonical = url.standardizedFileURL
            hasher.combine(canonical.path)
            let values = try? canonical.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            hasher.combine(values?.contentModificationDate)
            hasher.combine(values?.fileSize)
        }
        return hasher.finalize()
    }
}
