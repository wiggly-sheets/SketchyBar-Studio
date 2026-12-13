import SwiftUI

/// The reference entry of an option, shown in a popover.
struct OptionDocPopover: View {
    let keyPath: String
    let doc: SketchyBarOptionDoc

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(keyPath)
                .font(.headline)

            if doc.key != keyPath {
                Text("Reference: \(doc.key)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(doc.summary)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            row("Type", doc.type.rawValue)
            row("Values", doc.values.isEmpty ? "any value" : doc.values.joined(separator: ", "))
            row("Default", doc.defaultValue ?? "no default")
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)

            Text(value)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
