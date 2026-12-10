import SwiftUI

/// The shared "Analyzing config..." line of the analysis windows.
struct AnalyzingConfigLabel: View {
    var body: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
            Text("Analyzing config...")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .accessibilityLabel("Analyzing config")
    }
}
