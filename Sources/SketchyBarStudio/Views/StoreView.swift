import SwiftUI

/// Browses the curated catalogue, previews content and installs through the
/// manifest-backed install service.
struct StoreView: View {
    @StateObject private var model: StoreModel
    @State private var readmeShowsRaw = false

    init(configRoot: URL, configID: String, appSupportRoot: URL? = nil) {
        _model = StateObject(wrappedValue: StoreModel(
            configRoot: configRoot,
            configID: configID,
            appSupportRoot: appSupportRoot,
            userDefaults: .standard
        ))
    }

    var body: some View {
        HSplitView {
            catalogue
            detail
        }
        .navigationTitle("Store")
        .onAppear {
            model.reloadRecords()
            model.loadSelectedPreview()
        }
        .sheet(item: $model.installCandidate, onDismiss: { model.discardStaging() }) { entry in
            StoreInstallSheet(model: model, entry: entry) { policy in
                Task { await model.install(entry, policyOverride: policy) }
            }
        }
        .sheet(item: $model.resolveCandidate, onDismiss: { model.cancelResolve() }) { unresolved in
            StoreResolveSheet(model: model, unresolved: unresolved) {
                Task { await model.resolve(unresolved) }
            }
        }
        .alert(
            "Uninstall \(model.uninstallCandidate?.name ?? "")?",
            isPresented: Binding(
                get: { model.uninstallCandidate != nil },
                set: { if !$0 { model.cancelUninstall() } }
            ),
            presenting: model.uninstallCandidate
        ) { _ in
            Button("Uninstall", role: .destructive) { model.confirmUninstall() }
            Button("Cancel", role: .cancel) { model.cancelUninstall() }
        } message: { record in
            Text(model.uninstallDescription(for: record))
        }
    }

    private var catalogue: some View {
        VStack(spacing: 0) {
            Picker("Catalogue", selection: $model.kind) {
                ForEach(StoreEntryKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            .accessibilityLabel("Catalogue kind")

            List(selection: $model.selectedID) {
                ForEach(model.visibleEntries) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name)
                        Text(entry.author)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if entry.licence == nil {
                            Text("No verified licence")
                                .font(.caption2)
                                .foregroundStyle(Color.warningOrange)
                        }
                    }
                    .tag(entry.id)
                }
            }
            .listStyle(.sidebar)
            .onChange(of: model.selectedID) { _, _ in
                readmeShowsRaw = false
                model.loadSelectedPreview()
            }
        }
        .frame(minWidth: 240, idealWidth: 280, maxWidth: 360)
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let entry = model.selectedEntry {
                    header(entry)
                    metadata(entry)
                    preview(entry)
                    readmeSection(entry)
                    installControls(entry)
                } else {
                    ContentUnavailableView(
                        "Pick an Entry",
                        systemImage: "shippingbox",
                        description: Text("Choose a plugin or a setup from the catalogue.")
                    )
                }

                if !model.errorMessage.isEmpty {
                    Label(model.errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warningOrange)
                        .textSelection(.enabled)
                }

                if !model.statusMessage.isEmpty {
                    HStack(spacing: 8) {
                        Label(model.statusMessage, systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        if let entry = model.lastUninstalled {
                            Button("Undo") {
                                model.beginInstall(entry)
                            }
                            .disabled(model.isWorking)
                            .help("Reinstall \(entry.name)")
                        }
                    }
                }

                installedSection
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 420)
    }

    private func header(_ entry: StoreEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.name)
                .font(.title2.weight(.semibold))
            Text(entry.summary)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(entry.tags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            }
        }
    }

    private func metadata(_ entry: StoreEntry) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text("Author").foregroundStyle(.secondary)
                Text(entry.author)
            }
            GridRow {
                Text("Licence").foregroundStyle(.secondary)
                licenceLabel(entry)
            }
            GridRow {
                Text("Source").foregroundStyle(.secondary)
                Text("\(entry.repository)/\(entry.path.isEmpty ? "" : entry.path)")
                    .textSelection(.enabled)
            }
            GridRow {
                Text("Pinned ref").foregroundStyle(.secondary)
                Text(entry.ref)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .font(.callout)
    }

    @ViewBuilder
    private func licenceLabel(_ entry: StoreEntry) -> some View {
        if let licence = entry.licence {
            if let url = URL(string: entry.licenceURL) {
                Link(licence.rawValue, destination: url)
            } else {
                Text(licence.rawValue)
            }
        } else {
            Text("No verified licence").foregroundStyle(Color.warningOrange)
        }
    }

    /// The README sits next to the licence link, so attribution is on screen
    /// with the text it belongs to.
    private func readmeSection(_ entry: StoreEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("README").font(.headline)
                licenceLabel(entry)
                    .font(.caption)

                Spacer()

                if model.readmeText != nil {
                    Picker("README view", selection: $readmeShowsRaw) {
                        Text("Rendered").tag(false)
                        Text("Raw").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("README view")
                }
            }

            switch model.readme {
            case .idle, .loading:
                ProgressView()
                    .controlSize(.small)
            case .loaded(let text):
                ScrollView {
                    if readmeShowsRaw {
                        Text(text)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(StoreMarkdown.rendered(text))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxHeight: 320)
                .padding(8)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            case .unavailable(let url):
                VStack(alignment: .leading, spacing: 2) {
                    Text("README unavailable")
                    Text(url)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityLabel("README source URL")
                }
            }
        }
    }

    @ViewBuilder
    private func preview(_ entry: StoreEntry) -> some View {
        switch entry.kind {
        case .plugin:
            pluginPreview
        case .setup:
            setupPreview
        }
    }

    private var pluginPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("File content").font(.headline)

            switch model.preview {
            case .idle, .loading:
                ProgressView()
                    .controlSize(.small)
            case .text(let text):
                ScrollView {
                    Text(text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 260)
                .padding(8)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            case .unavailable(let text):
                Text(text).foregroundStyle(.secondary)
            case .failed(let message):
                HStack(spacing: 8) {
                    Label(message, systemImage: "wifi.exclamationmark")
                        .foregroundStyle(Color.warningOrange)
                    Button("Retry") { model.loadSelectedPreview() }
                }
            }
        }
    }

    private var setupPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Files").font(.headline)
                Spacer()
                if case .staged(let files, let total) = model.setup {
                    Text("\(files.count) files · \(StoreView.byteText(total))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            switch model.setup {
            case .idle:
                HStack(spacing: 8) {
                    Text("Inspect the setup before it is installed.")
                        .foregroundStyle(.secondary)
                    Button("Inspect Files") { model.inspectSelectedSetup() }
                }
            case .loading:
                ProgressView()
                    .controlSize(.small)
            case .failed(let message):
                HStack(spacing: 8) {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warningOrange)
                        .textSelection(.enabled)
                    Button("Try Again") { model.inspectSelectedSetup() }
                }
            case .staged(let files, _):
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(files) { file in
                            HStack {
                                Text(file.path)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                Spacer()
                                Text(StoreView.byteText(file.size))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .frame(maxHeight: 220)
                .padding(8)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))

                Text("These files are copied into a new profile. Your config folder is not changed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func installControls(_ entry: StoreEntry) -> some View {
        HStack {
            Button {
                model.beginInstall(entry)
            } label: {
                Label(entry.kind == .plugin ? "Install Plugin…" : "Install Setup…", systemImage: "arrow.down.circle")
            }
            .disabled(!model.canInstall(entry) || model.isWorking)
            .liquidGlassButton(prominent: true)

            if model.isWorking {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Installing \(entry.name)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        if !entry.isInstallable {
            Text("This entry is not installable: no verified permissive licence.")
                .font(.caption)
                .foregroundStyle(Color.warningOrange)
        } else if entry.kind == .setup && !model.isSetupStaged {
            Text("Inspect the files first. The same staged tree is used for the install.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var installedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Installed from the Store")
                .font(.headline)

            if model.records.isEmpty {
                Text("Nothing installed for this config folder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.records) { record in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(record.name) — \(record.author)")
                            Text(record.installedPath)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Button("Uninstall…") { model.beginUninstall(record) }
                            .accessibilityLabel("Uninstall \(record.name)")
                    }
                }
            }
        }
    }

    static func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct StoreInstallSheet: View {
    @ObservedObject var model: StoreModel
    let entry: StoreEntry
    let onConfirm: (StoreDependencyPolicy?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var accepted = false
    @AppStorage("store.dependencyPolicy") private var policyRaw = StoreDependencyPolicy.ask.rawValue
    @State private var overridePolicy: StoreDependencyPolicy?

    private var policy: StoreDependencyPolicy {
        overridePolicy ?? StoreDependencyPolicy(rawValue: policyRaw) ?? .ask
    }

    private var blockingRequiredMissing: [StoreDependency] {
        guard policy == .never else { return [] }
        var missing: [StoreDependency] = []
        for (dep, status) in zip(entry.dependencies, model.dependencyStatus(for: entry)) {
            if dep.required && status == .missing { missing.append(dep) }
        }
        return missing
    }

    private var automaticInstalls: [StoreDependency] {
        guard policy == .automatic else { return [] }
        var toInstall: [StoreDependency] = []
        for (dep, status) in zip(entry.dependencies, model.dependencyStatus(for: entry)) where status == .missing {
            if dep.kind == .formula || dep.kind == .cask { toInstall.append(dep) }
        }
        return toInstall
    }

    private var installBlocked: Bool {
        blockingRequiredMissing.count > 0
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(entry.kind == .plugin ? "Install \(entry.name)?" : "Add \(entry.name) as a profile?")
                    .font(.headline)

                Text(entry.kind == .plugin
                     ? "This exact file is written into the config folder."
                     : "The inspected tree is copied into a new profile. Your own config folder is not changed.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if let preview = model.previewText {
                    ScrollView {
                        Text(preview)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 220)
                    .padding(8)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                }

                if !entry.dependencies.isEmpty {
                    dependenciesSection
                }

                if let url = URL(string: entry.licenceURL), let licence = entry.licence {
                    Link("Read the \(licence.rawValue) licence", destination: url)
                }

                if installBlocked {
                    Text("Install blocked: required dependencies are missing and the policy is \(policy.title). Install them first or change the policy.")
                        .font(.callout)
                        .foregroundStyle(Color.errorRed)
                }

                if !model.errorMessage.isEmpty {
                    Label(model.errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.errorRed)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("I accept the \(entry.licence?.rawValue ?? "") licence and want to install this entry.", isOn: $accepted)
                    .toggleStyle(.checkbox)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            }

            GlassActionBar {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .liquidGlassButton()
                Button("Install") {
                    onConfirm(overridePolicy)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!accepted || model.isWorking || installBlocked)
                .liquidGlassButton(prominent: true)
            }
        }
        .frame(width: 560).frame(maxHeight: 640)
        .onAppear { model.reloadDependencyStatus(for: entry) }
    }

    @ViewBuilder
    private var dependenciesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Dependencies").font(.headline)
                Spacer()
                Text("Policy: \(policy.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Policy override", selection: $overridePolicy) {
                    Text("Use setting (\(StoreDependencyPolicy(rawValue: policyRaw)?.title ?? "Ask"))").tag(nil as StoreDependencyPolicy?)
                    ForEach(StoreDependencyPolicy.allCases, id: \.self) { p in
                        Text(p.title).tag(Optional(p))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("Dependency policy override")
            }

            switch model.dependencyCheckState {
            case .idle:
                EmptyView()
            case .checking:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking dependencies…").font(.caption).foregroundStyle(.secondary)
                }
            case .checked:
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(zip(entry.dependencies, model.dependencyStatus(for: entry)).enumerated()), id: \.offset) { _, pair in
                        let dep = pair.0
                        let status = pair.1
                        HStack(spacing: 6) {
                            presenceLabel(status)
                            Text(depLabel(dep))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            if !dep.required {
                                Text("optional")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }

            if policy == .automatic && !automaticInstalls.isEmpty {
                Label("Automatic install will run: " + automaticInstalls.map(\.name).joined(separator: ", "), systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(Color.warningOrange)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private func presenceLabel(_ status: StoreDependencyPresence) -> some View {
        switch status {
        case .present:
            Label("present", systemImage: "checkmark.circle").foregroundStyle(Color.successGreen).labelStyle(.titleAndIcon)
        case .missing:
            Label("missing", systemImage: "xmark.circle").foregroundStyle(Color.warningOrange).labelStyle(.titleAndIcon)
        case .unknownBecauseBrewAbsent:
            Label("brew not found", systemImage: "questionmark.circle").foregroundStyle(.secondary).labelStyle(.titleAndIcon)
        case .unknownBecauseFontconfigAbsent:
            Label("fontconfig not found", systemImage: "questionmark.circle").foregroundStyle(.secondary).labelStyle(.titleAndIcon)
        case .unknown(let reason):
            Label(reason, systemImage: "questionmark.circle").foregroundStyle(.secondary).labelStyle(.titleAndIcon)
        }
    }

    private func depLabel(_ dep: StoreDependency) -> String {
        switch dep.kind {
        case .formula: return "\(dep.name) (brew)"
        case .cask: return "\(dep.name) (brew --cask)"
        case .command: return dep.name
        case .font: return "\(dep.name) (font)"
        case .sketchybar: return "SketchyBar"
        }
    }
}

/// The retry sheet for a dependency that was installed but not found
/// afterwards. Retrying re-runs the presence check first.
private struct StoreResolveSheet: View {
    @ObservedObject var model: StoreModel
    let unresolved: StoreDependencyUnresolved
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var output = ""

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Resolve \(unresolved.entryName)?")
                    .font(.headline)
                Text("Installed, but still missing after install: \(unresolved.missingDependencies.map(\.name).joined(separator: ", ")).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !output.isEmpty {
                    ScrollView {
                        Text(output)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 180)
                    .padding(8)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            GlassActionBar {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .liquidGlassButton()
                Button("Resolve") { onConfirm() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isWorking)
                    .liquidGlassButton(prominent: true)
            }
        }
        .frame(width: 560).frame(maxHeight: 640)
    }
}
