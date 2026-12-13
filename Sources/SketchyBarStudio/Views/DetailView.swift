import SwiftUI

struct DetailView: View {
    @ObservedObject var store: SketchyBarStore
    // The rendered bar and its selection live in the store, so the pane
    // does not restart or lose the item the user picked, and the
    // inspector panel on the split view shares the same state.

    var body: some View {
        VStack(spacing: 0) {
            modePicker

            pane

            statusBar
        }
        .background(store.appTheme.background.opacity(0.18))
        .navigationTitle(store.selectedFile?.url.lastPathComponent ?? "Editor")
        .noInitialTextFocus()
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.reloadAsync()
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help("Reload the config files (⇧⌘R)")

                Button {
                    store.saveAllChangedFiles()
                } label: {
                    Label("Save All", systemImage: "square.and.arrow.down.on.square")
                }
                .disabled(store.unsavedFileCount == 0)
                .help("Save all changed files (⌥⌘S)")

                Button {
                    store.applySketchyBarReload()
                } label: {
                    Label("Apply", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Apply the saved files to the live SketchyBar (⌥⌘R)")

                Menu {
                    Button("Reachability…") { store.showsReachability = true }
                    Button("Diagnostics…") { store.showsDiagnostics = true }
                    Button("Duplicates…") { store.showsDuplicates = true }
                } label: {
                    Label("Tools", systemImage: "wrench.and.screwdriver")
                }
                .help("Reachability, diagnostics and duplicates")

                Button {
                    store.simInspectorPresented.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(store.simInspectorPresented ? store.appTheme.accent : .primary)
                .help("Show or hide the inspector (Control-Command-I)")
            }
        }
        .onChange(of: store.statusMessage) { _, message in
            guard !message.isEmpty else { return }
            AccessibilityNotification.Announcement(message).post()
        }
    }

    /// The switch between the editor and the rendered bar.
    ///
    /// The switch never touches a draft: the drafts live in the store, so
    /// they are there when the user comes back to the editor.
    ///
    /// The picker of the live bar sits next to it, so the mode is visible
    /// where the user writes and not only in the preview pane.
    @ViewBuilder
    private var modePicker: some View {
        if #available(macOS 26.0, *) {
            modePickerContent
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassSurface(
                    cornerRadius: 14,
                    tint: store.appTheme.accent.opacity(0.10),
                    interactive: true
                )
                .padding(.horizontal, 12)
                .padding(.top, 8)
        } else {
            modePickerContent
                .padding(.horizontal)
                .padding(.top, 8)
        }
    }

    private var modePickerContent: some View {
        HStack {
            Picker("Mode", selection: $store.detailPaneMode) {
                ForEach(DetailPaneMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Detail pane mode")

            Spacer()

            if store.detailPaneMode == .edit {
                LiveUpdateModePicker(store: store)
            }
        }
    }

    @ViewBuilder
    private var statusBar: some View {
        if #available(macOS 26.0, *) {
            statusBarContent
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .liquidGlassSurface(cornerRadius: 12)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 10)
        } else {
            Divider()
            statusBarContent
                .padding(.horizontal)
                .padding(.vertical, 8)
        }
    }

    private var statusBarContent: some View {
        HStack(spacing: 6) {
            Image(systemName: store.statusKind.symbolName)
                .foregroundStyle(store.statusKind.tint)
                .accessibilityHidden(true)

            Text(store.statusMessage)
                .font(.caption)
                .foregroundStyle(store.statusKind.tint)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(store.statusMessage)
        .accessibilityAddTraits(.isStaticText)
    }

    @ViewBuilder
    private var pane: some View {
        switch store.detailPaneMode {
        case .edit:
            BarPreviewView(store: store, theme: store.appTheme)
                .padding()

            if let file = store.selectedFile {
                EditableFileView(store: store, file: file, theme: store.appTheme)
            } else {
                ContentUnavailableView(
                    "No Editable Values",
                    systemImage: "slider.horizontal.3",
                    description: Text("Point the app at a SketchyBar config folder in Settings, then reload.")
                )
            }
        case .preview:
            BarRenderView(store: store,
                          theme: store.appTheme,
                          state: store.barRenderState)
                .padding()
        }
    }
}

private struct EditableFileView: View {
    @ObservedObject var store: SketchyBarStore
    let file: ConfigFile
    let theme: AppTheme
    @State private var selectedValueID: LuaEditableValue.ID?
    @State private var isShowingSaveReview = false
    @State private var saveReview: SaveReviewPreview?
    @State private var saveReviewReadError: String?
    // The two switches live in the store so the View menu can toggle
    // them too; these accessors keep the call sites unchanged.
    private var showCodePreview: Bool {
        get { store.showCodePreview }
        nonmutating set { store.showCodePreview = newValue }
    }

    private var showSourceEditor: Bool {
        get { store.showSourceEditor }
        nonmutating set { store.showSourceEditor = newValue }
    }

    var body: some View {
        HSplitView {
            editorPane
                .frame(minWidth: 360)

            if showCodePreview {
                if let contents = previewContents {
                    CodePreviewView(
                        file: file,
                        contents: contents,
                        selectedLine: selectedValue?.lineNumber,
                        highlightedLines: Set(file.values.filter { $0.draftValue != $0.originalValue }.map(\.lineNumber)),
                        theme: theme
                    )
                    .frame(minWidth: 300)
                } else {
                    PreviewUnavailableView(
                        message: store.previewIssue(for: file) ?? "The preview of this file cannot be shown.",
                        theme: theme
                    )
                    .frame(minWidth: 300)
                }
            }
        }
        .onChange(of: file.id) { _, _ in
            selectedValueID = nil
            saveReview = nil
            saveReviewReadError = nil
        }
        .sheet(isPresented: $isShowingSaveReview) {
            SaveReviewView(
                fileName: file.displayName,
                theme: theme,
                difference: saveReview.map { DiffEngine.difference(old: $0.base, new: $0.contents) } ?? DiffEngine.Difference(hunks: [], note: nil),
                notice: saveReview?.notice,
                readError: saveReviewReadError,
                onSave: {
                    isShowingSaveReview = false
                    store.saveSelectedFile()
                },
                onCancel: {
                    isShowingSaveReview = false
                }
            )
        }
        .onChange(of: store.saveReviewRequested, initial: true) { _, requested in
            guard requested else { return }
            store.saveReviewRequested = false
            openSaveReview()
        }
    }

    private func saveFile() {
        if store.hasUnsavedChanges(fileID: file.id) {
            openSaveReview()
        } else {
            store.saveSelectedFile()
        }
    }

    private var editorPane: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                if let loadError {
                    Label(loadError, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.errorRed)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.errorRed.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
                if showSourceEditor {
                    SourceEditorView(
                        store: store,
                        file: file,
                        theme: theme
                    )
                } else {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(groupedValues) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.title)
                                    .font(.headline)
                                    .foregroundStyle(theme.accent)

                                ForEach(group.values) { value in
                                    EditableValueRow(
                                        value: value,
                                        file: file,
                                        theme: theme,
                                        isSelected: selectedValueID == value.id,
                                        isEditable: loadError == nil,
                                        onSelect: {
                                            selectedValueID = value.id
                                        },
                                        onChange: {
                                            store.update(valueID: value.id, draftValue: $0)
                                        }
                                    )
                                }
                            }
                        }
                    }
                }
            }
                .padding(20)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(file.displayName)
                    .font(.title2)
                    .fontWeight(.semibold)
                Text(file.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                showCodePreview.toggle()
            } label: {
                Label(
                    showCodePreview ? "Hide Code" : "Show Code",
                    systemImage: showCodePreview ? "sidebar.squares.right" : "sidebar.squares.left"
                )
                .labelStyle(.iconOnly)
            }
            .help(showCodePreview ? "Hide code preview" : "Show code preview")

            Button {
                showSourceEditor.toggle()
            } label: {
                Label(showSourceEditor ? "Use Controls" : "Edit Source", systemImage: "chevron.left.forwardslash.chevron.right")
                .labelStyle(.iconOnly)
            }
            .disabled(!showSourceEditor && !store.canEditSource(for: file))
            .help(
                !showSourceEditor && !store.canEditSource(for: file)
                    ? "Save or discard edits before switching editing modes"
                    : (showSourceEditor ? "Return to structured controls" : "Edit the complete source file")
            )

            Button {
                store.discardSelectedChanges()
            } label: {
                Label("Discard", systemImage: "arrow.uturn.backward")
            }
            .disabled(!store.hasUnsavedChanges(fileID: file.id))

            Menu {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([file.url])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }

                Button {
                    NSWorkspace.shared.open(file.url)
                } label: {
                    Label("Open in Default Editor", systemImage: "doc.text")
                }
            } label: {
                Label("File Actions", systemImage: "ellipsis.circle")
            }
            .labelStyle(.iconOnly)
            .help("Reveal in Finder, or open the file in the default editor")

            Button(action: saveFile) {
                Label("Save File", systemImage: "square.and.arrow.down")
            }
            .labelStyle(.iconOnly)
            .disabled(loadError != nil || !store.hasUnsavedChanges(fileID: file.id))
            .help(loadError == nil ? "Save this file (⌘S)" : "This file has a load error and cannot be saved.")

        }
    }

    /// Reads the file from disk and works out what the save would change.
    ///
    /// The file is only read here. The write is done by the store, after
    /// the user accepted the diff.
    private func openSaveReview() {
        guard let review = store.saveReview(for: file) else {
            saveReview = nil
            saveReviewReadError = store.previewIssue(for: file)
                ?? store.loadError(for: file)
                ?? "The changes of this file cannot be read."
            isShowingSaveReview = true
            return
        }
        if let notice = review.notice {
            store.setStatus(notice, kind: .warning)
        }
        saveReview = review
        saveReviewReadError = nil
        isShowingSaveReview = true
    }

    private var loadError: String? {
        store.loadError(for: file)
    }

    /// The preview shows the pending draft, not the file on disk.
    ///
    /// It is empty when the drafts cannot be applied to the text the app
    /// holds, which happens when the file changed on disk.
    private var previewContents: String? {
        store.effectiveContents(for: file)
    }

    private var groupedValues: [EditableValueGroup] {
        Dictionary(grouping: filteredValues) { value in
            EditableValueGroup.title(for: value)
        }
        .map { title, values in
            EditableValueGroup(title: title, values: values.sorted { $0.lineNumber < $1.lineNumber })
        }
        .sorted { EditableValueGroup.sortRank($0.title) < EditableValueGroup.sortRank($1.title) }
    }

    private var selectedValue: LuaEditableValue? {
        guard let selectedValueID else {
            return nil
        }
        return file.values.first { $0.id == selectedValueID }
    }

    private var filteredValues: [LuaEditableValue] {
        EditableValueGroup.filtered(file.values, searchText: store.searchText, showModifiedOnly: store.showModifiedOnly)
    }
}

/// The message shown in the code pane when the preview cannot be built.
private struct PreviewUnavailableView: View {
    let message: String
    let theme: AppTheme

    var body: some View {
        VStack(spacing: 8) {
            Label("No Preview", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Color.warningOrange)

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background.opacity(0.45))
    }
}
