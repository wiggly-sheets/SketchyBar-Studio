import Foundation

/// A SketchyBar config folder found on this Mac by first-launch
/// discovery. `url` is the original folder with symlinks followed;
/// `foundVia` keeps the candidate spelling when the folder was
/// reached through a symlink, so the sheet can say where it was found.
struct DiscoveredConfig: Identifiable, Hashable {
    let url: URL
    let foundVia: URL?

    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

/// What first launch should do with the configs discovery found.
enum FirstLaunchAction: Equatable {
    /// One new config: adopt it without asking.
    case adopt(URL)
    /// Several new configs: let the user pick.
    case prompt([DiscoveredConfig])
    /// None new: let the user point at a folder by hand.
    case none
}

/// Searches the places a SketchyBar config normally lives, so a fresh
/// install opens the user's real config instead of the empty default.
/// Symlinked folders (the usual dotfiles setup) resolve to the
/// original, and a folder reachable both ways is reported once.
enum ConfigDiscovery {
    /// Decides the first-launch outcome: adopt a single new config,
    /// prompt when several are new, or nothing when none are. The
    /// folder the app already points at never counts as new.
    static func firstLaunchAction(found: [DiscoveredConfig], currentRoot: URL) -> FirstLaunchAction {
        let current = currentRoot.resolvingSymlinksInPath().standardizedFileURL
        let fresh = found.filter { $0.url != current }
        switch fresh.count {
        case 0:
            return .none
        case 1:
            return .adopt(fresh[0].url)
        default:
            return .prompt(fresh)
        }
    }

    /// Finds candidate config folders under the usual homes: the XDG
    /// config home and `~/.config` directly, plus one level of named
    /// `*sketchybar*` children in the config, dotfiles and home roots.
    /// A candidate counts when it holds `init.lua`, `sketchybarrc` or
    /// `.sketchybarrc`.
    static func discover(homeDirectory: URL, xdgConfigHome: URL?) -> [DiscoveredConfig] {
        var candidates: [URL] = []
        if let xdgConfigHome {
            candidates.append(xdgConfigHome.appendingPathComponent("sketchybar"))
        }
        let homeConfig = homeDirectory.appendingPathComponent(".config")
        candidates.append(homeConfig.appendingPathComponent("sketchybar"))
        candidates.append(homeDirectory.appendingPathComponent("dotfiles").appendingPathComponent("sketchybar"))
        candidates.append(homeDirectory.appendingPathComponent(".dotfiles").appendingPathComponent("sketchybar"))

        var searchRoots = [homeConfig,
                           homeDirectory.appendingPathComponent("dotfiles"),
                           homeDirectory.appendingPathComponent(".dotfiles")]
        if let xdgConfigHome { searchRoots.insert(xdgConfigHome, at: 0) }
        for root in searchRoots {
            candidates.append(contentsOf: childSketchyBarFolders(of: root))
        }

        var found: [DiscoveredConfig] = []
        var seenPaths: Set<String> = []
        for candidate in candidates {
            guard hasMarkers(at: candidate),
                  seenPaths.insert(candidate.resolvingSymlinksInPath().path).inserted
            else { continue }
            let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
            found.append(DiscoveredConfig(url: resolved, foundVia: resolved == candidate ? nil : candidate))
        }
        return found.sorted { $0.url.path < $1.url.path }
    }

    /// True when the folder holds an entrypoint SketchyBar would run.
    static func hasMarkers(at url: URL) -> Bool {
        ["init.lua", "sketchybarrc", ".sketchybarrc"].contains { marker in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.appendingPathComponent(marker).path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
    }

    private static func childSketchyBarFolders(of root: URL) -> [URL] {
        guard let children = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        return children.filter { child in
            child.lastPathComponent.localizedCaseInsensitiveContains("sketchybar")
        }
    }
}
