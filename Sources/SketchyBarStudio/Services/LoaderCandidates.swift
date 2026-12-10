import Foundation

/// The loader files of a config: the files that load other files.
///
/// The list comes from the load graph of the app, so it holds the files
/// SketchyBar really loads: the entrypoints of the config root and the
/// `init.lua` of the item folders.
enum LoaderCandidates {
    /// The loader files of the config root, the top level `init.lua` first.
    static func candidates(in rootURL: URL) -> [URL] {
        let root = rootURL.standardizedFileURL
        let report = ConfigGraphService().report(for: root)

        // A loader file is a file that loads other files. The graph knows
        // the files it reaches and the files whose target is gone, so both
        // tell a loader file apart from an item file.
        let loaders = report.edges.map(\.from) + report.missingTargets.map(\.from)

        var seen = Set<String>()
        var result: [URL] = []
        for url in loaders {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            let isRootFile = url.deletingLastPathComponent().standardizedFileURL.path == root.path
            let isModuleLoader = ConfigGraphService.folderInitNames.contains(url.lastPathComponent)
            guard isRootFile || isModuleLoader else { continue }
            result.append(url)
        }

        return result.sorted { lhs, rhs in
            let lhsTop = lhs.deletingLastPathComponent().standardizedFileURL.path == root.path
            let rhsTop = rhs.deletingLastPathComponent().standardizedFileURL.path == root.path
            if lhsTop != rhsTop { return lhsTop }
            return lhs.path < rhs.path
        }
    }
}
