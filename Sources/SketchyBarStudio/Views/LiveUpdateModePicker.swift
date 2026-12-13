import SwiftUI

/// The picker of the mode of the live bar.
///
/// The picker is always on: the mode is a setting, so the user must be
/// able to go back to `Never` at any time, also when the preview does
/// not show the live config of SketchyBar. The reason the push is off
/// sits under the picker, and the store refuses the push anyway.
struct LiveUpdateModePicker: View {
    @ObservedObject var store: SketchyBarStore

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Picker("Live bar", selection: $store.liveUpdateMode) {
                ForEach(LiveUpdateMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .frame(width: 150)
            .help(help)

            if let reason = store.liveBarBlockedReason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Color.warningOrange)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 260, alignment: .trailing)
            }
        }
    }

    /// The help of the picker.
    private var help: String {
        if let reason = store.liveBarBlockedReason { return reason }
        return "How the live bar of SketchyBar follows the edits of the app. \(store.liveUpdateMode.explanation)"
    }
}
