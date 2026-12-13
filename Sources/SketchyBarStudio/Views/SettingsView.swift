import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Which folder the file importer picks.
enum FolderPicker: String, Identifiable {
    case newConfig
    case currentConfig

    var id: String { rawValue }
}

struct SettingsView: View {
    @ObservedObject var store: SketchyBarStore
    @State private var configRootText = ""
    @State private var confirmLiveSwitch = false
    @State private var folderPicker: FolderPicker?
    @State private var showsNewConfig = false

    var body: some View {
        TabView {
            GeneralSettingsTab(store: store)
                .tabItem { Label("General", systemImage: "gearshape") }

            ConfigLibrarySettingsTab(
                store: store,
                configRootText: $configRootText,
                confirmLiveSwitch: $confirmLiveSwitch,
                onChooseFolder: { folderPicker = $0 },
                onNewConfig: { showsNewConfig = true }
            )
            .tabItem { Label("Configs", systemImage: "folder.badge.gearshape") }

            BarThemeSettingsTab(store: store)
                .tabItem { Label("Bar Theme", systemImage: "paintpalette") }

            StoreSettingsTab()
                .tabItem { Label("Store", systemImage: "shippingbox") }
        }
        .padding()
        .frame(minWidth: 520)
        .noInitialTextFocus()
        .tint(store.appTheme.accent)
        .sheet(isPresented: $showsNewConfig) {
            NewConfigView(store: store)
        }
        .confirmationDialog(
            "Make selected config live?",
            isPresented: $confirmLiveSwitch,
            titleVisibility: .visible
        ) {
            Button("Make Live", role: .destructive) {
                store.activateSelectedConfigAsLiveSymlink()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This backs up any real ~/.config/sketchybar folder, replaces ~/.config/sketchybar with a symlink to the selected config, then reloads SketchyBar.")
        }
        .fileImporter(
            isPresented: Binding(
                get: { folderPicker != nil },
                set: { if !$0 { folderPicker = nil } }
            ),
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false,
            onCompletion: handleFolderPicker
        )
        .onAppear {
            // Only fill the fields when they are empty, so a path the user
            // typed is not lost when the settings are reopened.
            if configRootText.isEmpty {
                configRootText = store.configRoot.path
            }
            if store.newConfigPath.isEmpty {
                store.newConfigPath = store.configRoot.path
            }
        }
    }

    private func handleFolderPicker(_ result: Result<[URL], Error>) {
        let target = folderPicker
        folderPicker = nil
        guard case let .success(urls) = result, let url = urls.first else { return }

        switch target {
        case .newConfig:
            store.newConfigPath = url.path
            if store.newConfigName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                store.newConfigName = url.lastPathComponent
            }
        case .currentConfig:
            configRootText = url.path
            store.updateConfigRoot(url.path)
        case nil:
            break
        }
    }
}

private struct GeneralSettingsTab: View {
    @ObservedObject var store: SketchyBarStore

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Mode", selection: $store.appearanceMode) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                Picker("App theme", selection: $store.appTheme) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.top)
    }
}

private struct ConfigLibrarySettingsTab: View {
    @ObservedObject var store: SketchyBarStore
    @Binding var configRootText: String
    @Binding var confirmLiveSwitch: Bool
    let onChooseFolder: (FolderPicker) -> Void
    let onNewConfig: () -> Void

    var body: some View {
        Form {
            Section("Editing") {
                LabeledContent("Path") {
                    HStack {
                        TextField("SketchyBar config folder", text: $configRootText)
                            .onSubmit { store.updateConfigRoot(configRootText) }

                        Button {
                            onChooseFolder(.currentConfig)
                        } label: {
                            Label("Choose…", systemImage: "folder")
                        }
                    }
                }

                HStack {
                    Button("Use This Folder") {
                        store.updateConfigRoot(configRootText)
                    }

                    Button("Reveal Folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.configRoot])
                    }
                }

                Picker("Selected config", selection: selectedConfigBinding) {
                    ForEach(store.configs) { config in
                        Text(config.name).tag(Optional(config.id))
                    }
                }

                HStack {
                    Label(store.isSelectedConfigLive ? "Selected config is live" : "Selected config is not live", systemImage: store.isSelectedConfigLive ? "checkmark.circle.fill" : "circle")
                    Spacer()
                    Text("~/.config/sketchybar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button(store.isSelectedConfigLive ? "Already Live" : "Make Selected Live") {
                    confirmLiveSwitch = true
                }
                .disabled(store.isSelectedConfigLive)
            }

            Section("Library") {
                ForEach(store.configs) { config in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(config.name)
                            Text(config.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button("Use") {
                            store.selectConfig(config.id)
                            configRootText = config.path
                        }

                        Button(role: .destructive) {
                            store.removeConfig(config.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .disabled(store.configs.count <= 1)
                        .accessibilityLabel("Remove config \(config.name)")
                    }
                }
            }

            Section("Add Config") {
                Button("New Config…") {
                    onNewConfig()
                }
                .accessibilityLabel("Create a new config from a template")

                TextField("Name", text: $store.newConfigName)

                LabeledContent("Folder") {
                    HStack {
                        TextField("SketchyBar config folder", text: $store.newConfigPath)
                        Button {
                            onChooseFolder(.newConfig)
                        } label: {
                            Label("Choose…", systemImage: "folder")
                        }
                    }
                }

                Button("Add & Use") {
                    store.addConfig(name: store.newConfigName, path: store.newConfigPath, selectAfterAdd: true)
                    configRootText = store.configRoot.path
                }
                .disabled(newConfigNameIsEmpty)

                if newConfigNameIsEmpty {
                    Label("Give the config a name before adding it.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.warningOrange)
                }

                statusLine
            }

            ProfilesSettingsSection(store: store)
        }
        .formStyle(.grouped)
        .padding(.top)
    }

    private var newConfigNameIsEmpty: Bool {
        store.newConfigName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var statusLine: some View {
        Label(store.statusMessage, systemImage: store.statusKind.symbolName)
            .font(.caption)
            .foregroundStyle(store.statusKind.tint)
            .lineLimit(2)
            .accessibilityLabel(store.statusMessage)
    }

    private var selectedConfigBinding: Binding<ConfigWorkspace.ID?> {
        Binding(
            get: { store.selectedConfigID },
            set: { id in
                if let id {
                    store.selectConfig(id)
                    configRootText = store.configRoot.path
                }
            }
        )
    }
}

private struct BarThemeSettingsTab: View {
    @ObservedObject var store: SketchyBarStore
    @StateObject private var model = BarThemeSettingsModel()

    var body: some View {
        Form {
            Section("Detected Theme") {
                LabeledContent("Pattern") {
                    Text(patternDescription)
                }
                LabeledContent("Active theme") {
                    Text(model.activeThemeName ?? "None")
                }
            }

            Section("Palette Preview") {
                PalettePreviewView(palette: model.selectedPalette)
            }

            Section("Palettes") {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 200), spacing: 8)],
                    alignment: .leading,
                    spacing: 4
                ) {
                    ForEach(BarPalette.all) { palette in
                        Button {
                            model.selectedPaletteID = palette.id
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: palette.id == model.selectedPaletteID ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(palette.id == model.selectedPaletteID ? store.appTheme.accent : Color.secondary)

                                Text(palette.displayName)
                                    .lineLimit(1)

                                Spacer(minLength: 0)

                                Text(palette.isDark ? "Dark" : "Light")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                palette.id == model.selectedPaletteID ? store.appTheme.accent.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Select \(palette.displayName)")
                        .help("\(palette.family) · \(palette.licence) · \(palette.sourceURL)")
                    }
                }
            }

            Section {
                Button("Apply \(model.selectedPalette?.displayName ?? "Palette")") {
                    model.apply(configRoot: store.configRoot)
                }
                .disabled(model.selectedPalette == nil || !model.hasSupportedPattern)

                Button("Restore previous theme") {
                    model.restore(configRoot: store.configRoot)
                }
                .disabled(!model.canRestore)

                if let status = model.status {
                    Label(status.message, systemImage: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(status.isError ? Color.warningOrange : Color.secondary)
                        .lineLimit(3)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.top)
        .onAppear { model.refresh(configRoot: store.configRoot) }
        .onChange(of: store.configRoot) { _, _ in
            model.clearStatus()
            model.refresh(configRoot: store.configRoot)
        }
    }

    private var patternDescription: String {
        switch model.pattern {
        case .themedPointer(let name):
            return "Pointer file names \(name)"
        case .luaVariable(let name, let fileURL, _):
            return "Lua variable in \(fileURL.lastPathComponent) names \(name)"
        case .literalRequire(let name, let fileURL, _):
            return "Literal require in \(fileURL.lastPathComponent) names \(name)"
        case .themedPointerMissing:
            return "No pointer file in themes/"
        case .noThemesFolder:
            return "No themes/ folder"
        case .ambiguous(let reason):
            return reason
        case .shellConfigUnsupported:
            return "Shell config (not supported)"
        }
    }

}

private struct StoreSettingsTab: View {
    @AppStorage("store.dependencyPolicy") private var policyRaw = StoreDependencyPolicy.ask.rawValue

    var body: some View {
        Form {
            Section("Dependencies") {
                Picker("Install policy", selection: $policyRaw) {
                    ForEach(StoreDependencyPolicy.allCases) { policy in
                        Text(policy.title).tag(policy.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)

                Text(policyDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Automated installs execute Homebrew formula/cask install scripts. Review the formula before enabling automatic installs.")
                    .font(.caption)
                    .foregroundStyle(Color.warningOrange)
            }
        }
        .formStyle(.grouped)
        .padding(.top)
    }

    private var policyDescription: String {
        guard let policy = StoreDependencyPolicy(rawValue: policyRaw) else { return "" }
        switch policy {
        case .never:
            return "Missing dependencies block the install. You must install them manually."
        case .ask:
            return "Missing dependencies are shown before install. You decide whether to continue."
        case .automatic:
            return "Missing brew formulae/casks are installed automatically. Other missing deps block the install."
        }
    }
}

private struct ProfilesSettingsSection: View {
    @ObservedObject var store: SketchyBarStore
    @State private var restoreCandidate: ConfigProfile?

    var body: some View {
        Section("Profiles") {
            HStack {
                TextField("New profile", text: $store.profileName)
                    .onSubmit { store.saveProfile() }

                Button {
                    store.saveProfile()
                } label: {
                    Image(systemName: "plus")
                }
                .help("Save current config as a profile")
                .accessibilityLabel("Save profile")
                .disabled(store.profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if store.profiles.isEmpty {
                Text("No saved profiles yet.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    ForEach(store.profiles) { profile in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                                .lineLimit(1)
                            Text(profile.createdAt, style: .date)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            restoreCandidate = profile
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .help("Restore profile")
                        .accessibilityLabel("Restore profile \(profile.name)")
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
        }
        .confirmationDialog(
            "Restore profile?",
            isPresented: Binding(
                get: { restoreCandidate != nil },
                set: { if !$0 { restoreCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore", role: .destructive) {
                if let restoreCandidate {
                    store.restore(profile: restoreCandidate)
                }
                restoreCandidate = nil
            }
            Button("Cancel", role: .cancel) {
                restoreCandidate = nil
            }
        } message: {
            Text("This replaces the selected config folder with the saved profile. A timestamped backup is kept next to the config folder.")
        }
    }
}
