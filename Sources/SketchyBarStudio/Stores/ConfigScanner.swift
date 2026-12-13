import Foundation

/// Owns the scan cache between reloads, the disk signatures of rendered
/// sources and the generation that guards against out-of-order reloads.
///
/// Extracted from SketchyBarStore (round-17 decomposition). The scan
/// runs off the main actor on file URLs only, so this type is not
/// main-actor isolated; its mutable state is guarded by one lock.
final class ConfigScanner: @unchecked Sendable {
    /// The parsed form of the config files between reloads.
    let scanCache = ConfigScanCache()

    private let lock = NSLock()
    /// The last disk signature of a rendered source, with the time it
    /// was read.
    private var diskSignatureCache: [String: (signature: Int, date: Date)] = [:]
    private var reloadGenerationValue = 0

    /// The generation of the newest reload that started.
    var reloadGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return reloadGenerationValue
    }

    /// Starts a new reload generation and returns its number.
    @discardableResult
    func bumpReloadGeneration() -> Int {
        lock.lock()
        defer { lock.unlock() }
        reloadGenerationValue += 1
        return reloadGenerationValue
    }

    /// The cached disk signature of a source, when it was read less
    /// than a second ago.
    func cachedDiskSignature(for key: String, now: Date) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard let cached = diskSignatureCache[key], now.timeIntervalSince(cached.date) < 1 else { return nil }
        return cached.signature
    }

    /// Stores the disk signature of a source with the time it was read.
    func storeDiskSignature(_ signature: Int, for key: String, date: Date) {
        lock.lock()
        defer { lock.unlock() }
        diskSignatureCache[key] = (signature, date)
    }

    /// Forgets every cached disk signature.
    func clearDiskSignatureCache() {
        lock.lock()
        defer { lock.unlock() }
        diskSignatureCache.removeAll()
    }

    /// Reads every config file once and scans it. It only touches file
    /// URLs, so it can run off the main actor.
    func scanConfig(rootURL: URL, configURLs: [URL]) -> [ScannedConfigFile] {
        let locator = SketchyBarConfigLocator()
        let activationReferences = ConfigActivationService().references(for: configURLs, rootURL: rootURL)

        let scanned: [ScannedConfigFile] = configURLs.compactMap { url -> ScannedConfigFile? in
            guard let kind = locator.kind(for: url) else { return nil }
            let scanned = scanCache.scanned(url: url, kind: kind)
            let file = ConfigFile(
                url: url,
                rootURL: rootURL,
                kind: kind,
                values: scanned.values,
                activationReference: activationReferences[url.path]
            )
            return ScannedConfigFile(file: file, contents: scanned.contents, loadError: scanned.loadError)
        }
        scanCache.prune(keeping: Set(configURLs.map(\.path)))
        return scanned
    }
}
