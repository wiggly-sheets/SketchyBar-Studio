import SwiftUI

/// A number field that keeps the raw text while it is typed and only
/// commits values that are real numbers.
struct ValidatedNumberField: View {
    let title: String
    let value: String
    let onCommit: (String) -> Void

    @State private var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(title, text: binding)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(title)

            if !isValid {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.warningOrange)
                    .accessibilityLabel(warning)
            }
        }
        .onChange(of: value) { _, _ in
            text = nil
        }
    }

    private var binding: Binding<String> {
        Binding(
            get: { text ?? value },
            set: { newValue in
                text = newValue
                if SketchyBarValueRules.isValidNumber(newValue) {
                    onCommit(newValue)
                }
            }
        )
    }

    private var currentText: String { text ?? value }

    private var isValid: Bool {
        currentText.isEmpty || SketchyBarValueRules.isValidNumber(currentText)
    }

    private var warning: String {
        if SketchyBarValueRules.isPartialNumber(currentText) {
            return "Not a complete number yet"
        }
        return "Not a number. The file keeps its current value."
    }
}
