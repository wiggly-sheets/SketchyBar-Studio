import AppKit
import SwiftUI

/// First-launch sheet: offers the SketchyBar configs found on this
/// Mac. Symlinks were followed to the original folders, so picking
/// one here loads the folder the symlink points at. When nothing was
/// found, or the wanted folder is somewhere unusual, the user points
/// at it with Browse instead.
struct ConfigDiscoveryView: View {
    @ObservedObject var store: SketchyBarStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Find your SketchyBar config", systemImage: "folder.badge.gearshape")
                .font(.title3.weight(.semibold))

            Text("The app looked in the usual places for a SketchyBar config. Pick one to load it, or point at the folder yourself. Symlinks are followed to the original folder.")
                .foregroundStyle(.secondary)

            if store.discoveredConfigs.isEmpty {
                ContentUnavailableView(
                    "No config found",
                    systemImage: "folder",
                    description: Text("No folder with an init.lua or sketchybarrc was found in the usual places.")
                )
            } else {
                List(store.discoveredConfigs) { config in
                    Button {
                        store.useConfigFolder(at: config.url)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(config.name)
                                .font(.headline)
                            Text(config.url.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let foundVia = config.foundVia {
                                Text("via \(foundVia.path)")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .help("Load \(config.url.path)")
                }
                .listStyle(.inset)
            }

            HStack {
                Spacer()
                Button("Browse…") { browse() }
                    .help("Choose a SketchyBar config folder anywhere on this Mac")
                Button("Later") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 520).frame(maxHeight: 480)
        .noInitialTextFocus()
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose your SketchyBar config folder. Symlinks are followed to the original."
        if panel.runModal() == .OK, let url = panel.url {
            store.useConfigFolder(at: url)
        }
    }
}
