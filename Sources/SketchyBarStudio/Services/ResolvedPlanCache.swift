import Foundation

/// Keeps the resolved plan of a config root between renders.
///
/// The Lua of a config is expensive to run and the pane renders again on
/// every keystroke of a draft, so the plan of a run is kept until the files
/// of the config change on disk. The key of an entry is the root of the
/// config, and the signature is the state of the files of the root on disk.
///
/// A run that fails is kept as well: a config that runs into the deadline
/// of the sandbox would otherwise stop the pane on every keystroke. A
/// change to a file of the config is a new signature, so a config the user
/// fixed on disk is resolved again.
///
/// Only successful runs and timeout failures are cached. A timeout failure
/// is cached to avoid hammering the sandbox on every keystroke. Other
/// failures (syntax errors, etc.) are not cached, so a config the user
/// fixed on disk (even with the same mtime+size) is resolved again on the
/// next render.
final class ResolvedPlanCache: @unchecked Sendable {
    private struct Entry {
        let signature: Int
        let result: Result<BarRenderPlan, Error>
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    /// The plan of a root, or the result of the run that built it.
    ///
    /// The run happens outside of the lock, so a slow config does not hold
    /// the cache. Two renders of the same changed root can therefore run
    /// the Lua twice; they are the same request, so the second run only
    /// replaces the first.
    func plan(for root: String,
              signature: Int,
              run: () throws -> BarRenderPlan) throws -> BarRenderPlan {
        if let entry = stored(root: root, signature: signature) {
            return try entry.result.get()
        }

        let result = Result { try run() }

        let shouldCache: Bool
        switch result {
        case .success:
            shouldCache = true
        case .failure(let error):
            shouldCache = (error as? LuaConfigRunner.Failure)?.isTimeout == true
        }

        if shouldCache {
            lock.lock()
            entries[root] = Entry(signature: signature, result: result)
            lock.unlock()
        }

        return try result.get()
    }

    /// The stored plan of a root, when the files on disk are the same.
    private func stored(root: String, signature: Int) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[root], entry.signature == signature else { return nil }
        return entry
    }
}
