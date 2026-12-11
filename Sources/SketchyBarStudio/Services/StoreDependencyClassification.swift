import Foundation

/// What one dependency check means for the next action.
///
/// Pure policy: it holds the dependencies and their presences, classifies
/// them, and installs nothing. Each caller asks for the part it needs, so
/// the differences between call sites are explicit.
struct StoreDependencyClassification {
    let dependencies: [StoreDependency]
    let presences: [StoreDependencyPresence]

    /// One dependency with its presence, in input order. Like `zip`, extra
    /// entries on either side are ignored.
    private var pairs: [(dependency: StoreDependency, presence: StoreDependencyPresence)] {
        zip(dependencies, presences).map { (dependency: $0, presence: $1) }
    }

    /// Required dependencies that are not installed.
    var requiredMissing: [StoreDependency] {
        pairs.compactMap { pair in
            pair.dependency.required && pair.presence == .missing ? pair.dependency : nil
        }
    }

    /// Optional dependencies that are not installed. They never block.
    var optionalMissing: [StoreDependency] {
        pairs.compactMap { pair in
            !pair.dependency.required && pair.presence == .missing ? pair.dependency : nil
        }
    }

    /// Missing dependencies that brew can install, required or not.
    var installable: [StoreDependency] {
        pairs.compactMap { pair in
            pair.presence == .missing && Self.isBrewInstallable(pair.dependency) ? pair.dependency : nil
        }
    }

    /// The required dependencies the automatic policy may install without
    /// asking. No other policy installs anything.
    func autoInstallable(under policy: StoreDependencyPolicy) -> [StoreDependency] {
        guard policy == .automatic else { return [] }
        return installable.filter(\.required)
    }

    /// Required missing dependencies that still need the user: the ones the
    /// policy will not install automatically.
    func blockingRequired(under policy: StoreDependencyPolicy) -> [StoreDependency] {
        guard policy == .automatic else { return requiredMissing }
        return requiredMissing.filter { !Self.isBrewInstallable($0) }
    }

    private static func isBrewInstallable(_ dependency: StoreDependency) -> Bool {
        dependency.kind == .formula || dependency.kind == .cask
    }
}
