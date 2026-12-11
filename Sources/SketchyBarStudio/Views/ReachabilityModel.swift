import Foundation
import SwiftUI

/// The load-graph report of the reachability view.
///
/// The analysis runs off the main actor, so a big config does not block
/// the window while it is read.
final class ReachabilityModel: ObservableObject {
    @Published private(set) var report: ConfigGraphReport?
    @Published private(set) var isAnalyzing = false

    func analyze(rootURL: URL) async {
        isAnalyzing = true
        let root = rootURL
        let computed = await Task.detached(priority: .userInitiated) {
            ConfigGraphService().report(for: root)
        }.value
        report = computed
        isAnalyzing = false
    }
}
