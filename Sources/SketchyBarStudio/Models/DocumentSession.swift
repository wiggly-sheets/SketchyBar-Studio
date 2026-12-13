import Foundation

/// Owns a single config file's session state: raw text, parsed values, drafts,
/// and file fingerprint. Writing a draft to disk is the saver's job.
struct DocumentSession {
    var file: ConfigFile
    private(set) var savedContents: String
    private(set) var draftContents: String?
    private(set) var loadError: String?

    init(file: ConfigFile, savedContents: String, draftContents: String? = nil, loadError: String? = nil) {
        self.file = file
        self.savedContents = savedContents
        self.draftContents = draftContents
        self.loadError = loadError
    }

    /// Creates a session by reading the file from disk. Read failures are
    /// captured in `loadError` rather than thrown.
    static func loading(_ file: ConfigFile) -> DocumentSession {
        do {
            let contents = try String(contentsOf: file.url, encoding: .utf8)
            return DocumentSession(file: file, savedContents: contents)
        } catch {
            return DocumentSession(file: file, savedContents: "", loadError: error.localizedDescription)
        }
    }

    var hasRawDraft: Bool { draftContents != nil && draftContents != savedContents }
    var hasStructuredDraft: Bool { file.values.contains { $0.draftValue != $0.originalValue } }
    var hasUnsavedChanges: Bool { hasRawDraft || hasStructuredDraft }
    var sourceContents: String { draftContents ?? savedContents }
    var sourceHasUnsavedChanges: Bool { hasRawDraft }

    /// Re-reads the file from disk into `savedContents` and clears any raw
    /// draft. Sets `loadError` on failure.
    mutating func refreshFromDisk() {
        do {
            let contents = try String(contentsOf: file.url, encoding: .utf8)
            apply(contents: contents)
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Takes over a copy of the file that was read elsewhere, so the file is
    /// not read twice. Sets `loadError` on failure.
    mutating func refresh(with contents: String?, loadError: String?) {
        guard let contents else {
            self.loadError = loadError
            return
        }
        apply(contents: contents)
    }

    private mutating func apply(contents: String) {
        savedContents = contents
        draftContents = nil
        loadError = nil
    }

    /// Loads the raw draft from disk if not already loaded (used when the
    /// source editor opens). Sets `loadError` on failure.
    mutating func loadRawDraft() {
        guard draftContents == nil else { return }
        do {
            let contents = try String(contentsOf: file.url, encoding: .utf8)
            savedContents = contents
            draftContents = contents
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    mutating func updateSourceContents(_ contents: String) {
        if draftContents == nil { loadRawDraft() }
        draftContents = contents
    }

    /// Re-reads the file from disk, discarding any raw draft edits.
    mutating func discardSourceChanges() {
        refreshFromDisk()
    }

    /// Preserves value drafts and the raw draft across a reload: re-parses
    /// `file` from the freshly scanned `scanned` file, keeping the drafts
    /// that can still be matched to a value. A draft that cannot be matched
    /// safely is kept in the list and flagged as missing instead of being
    /// dropped or applied to another value. A draft an earlier reload
    /// already flagged as missing is matched again on every merge, so a
    /// value that comes back reattaches to its scanned row instead of
    /// staying flagged beside it. Returns how many drafts were kept that
    /// are no longer in the file.
    @discardableResult
    mutating func merge(from scanned: ConfigFile) -> Int {
        let previousValues = file.values.filter { !$0.isMissingFromFile }
        let drafts = previousValues.filter { $0.draftValue != $0.originalValue }
        var draftsByTarget: [LuaEditableValue.ID: LuaEditableValue] = [:]
        var missingDrafts: [LuaEditableValue] = []
        var takenTargets: Set<LuaEditableValue.ID> = []

        for draft in drafts {
            guard let target = Self.exactIdentityTarget(for: draft, in: scanned.values, previousValues: previousValues, taken: takenTargets)
                ?? Self.target(
                    for: draft,
                    in: scanned.values,
                    previousValues: previousValues,
                    taken: takenTargets
                ) else {
                var kept = draft
                kept.isMissingFromFile = true
                missingDrafts.append(kept)
                continue
            }
            draftsByTarget[target.id] = draft
            takenTargets.insert(target.id)
        }

        // Drafts an earlier reload already flagged as missing are matched
        // again, so a value restored on disk reattaches to its scanned row
        // instead of staying flagged beside it, under the same id the
        // value carries again. Only an exact identity or a single value
        // still holding the draft's text reattaches: the stable-key
        // fallback of `target` is not used here, because the ordinal it
        // reads belonged to the file before the value went missing, and a
        // block inserted since then would take that ordinal and claim a
        // draft made on another value.
        let carriedDrafts = file.values.filter { $0.isMissingFromFile && $0.draftValue != $0.originalValue }
        for draft in carriedDrafts {
            guard let target = Self.exactIdentityTarget(for: draft, in: scanned.values, previousValues: file.values, taken: takenTargets)
                ?? Self.uniqueTextTarget(for: draft, in: scanned.values, previousValues: file.values, taken: takenTargets) else {
                missingDrafts.append(draft)
                continue
            }
            draftsByTarget[target.id] = draft
            takenTargets.insert(target.id)
        }

        var values = scanned.values.map { scannedValue -> LuaEditableValue in
            guard let draft = draftsByTarget[scannedValue.id] else { return scannedValue }
            var merged = scannedValue
            merged.draftValue = draft.draftValue
            merged.isMissingFromFile = false
            return merged
        }
        values.append(contentsOf: missingDrafts)
        values = Self.uniquifiedIDs(values)
        file = ConfigFile(url: scanned.url, rootURL: scanned.rootURL, kind: scanned.kind, values: values, activationReference: scanned.activationReference)
        return missingDrafts.count
    }

    /// The rescanned value a draft belongs to.
    ///
    /// A draft only moves to a value that still holds the text the draft was
    /// made from, so a draft never lands on a value the user did not edit.
    /// When several values hold that text, the stable key decides which one
    /// it is, but only when the number of values with that key path did not
    /// change: a new block with the same option shifts the ordinals, and
    /// the ordinals then say nothing about the identity of a value.
    ///
    /// A single value holding the text takes the draft only under the same
    /// count guard, and only when its place or its stable key still agrees
    /// with the draft's: a survivor shifted into both fields by a deletion
    /// on the other side of it is not the drafted value, and the count
    /// change is the only sign of that.
    private static func target(
        for draft: LuaEditableValue,
        in scanned: [LuaEditableValue],
        previousValues: [LuaEditableValue],
        taken: Set<LuaEditableValue.ID>
    ) -> LuaEditableValue? {
        let candidates = scanned.filter { $0.keyPath == draft.keyPath }
        let sameText = candidates.filter { $0.originalValue == draft.originalValue && !taken.contains($0.id) }
        guard !sameText.isEmpty else { return nil }
        guard previousValues.filter({ $0.keyPath == draft.keyPath }).count == candidates.count else {
            return nil
        }
        if sameText.count == 1 {
            let only = sameText[0]
            guard isAtSamePlace(only, as: draft) || hasSameStableKey(only, as: draft) else {
                return nil
            }
            return only
        }
        return sameText.first { hasSameStableKey($0, as: draft) }
    }

    /// The scanned value at the exact place a draft came from: the same
    /// file path, key path, line and value start offset, still holding
    /// the text the draft was made from. Those four fields are what the
    /// value id is built from (`LuaEditableValue.scanned`), so this is
    /// the row the draft was made on even when a block inserted elsewhere
    /// shifted the stable-key ordinals. A row at that place holding
    /// different text is a value the user did not edit, so it never
    /// matches here.
    ///
    /// The count guard matters: a block inserted at the very place the
    /// draft came from holds the same place fields and text, because its
    /// first lines sit where the original block's first lines sat. Only
    /// when the number of values with the key path did not change does
    /// an exact place match prove the row is the draft's own value.
    private static func exactIdentityTarget(
        for draft: LuaEditableValue,
        in scanned: [LuaEditableValue],
        previousValues: [LuaEditableValue],
        taken: Set<LuaEditableValue.ID>
    ) -> LuaEditableValue? {
        let candidates = scanned.filter { $0.keyPath == draft.keyPath }
        guard previousValues.filter({ $0.keyPath == draft.keyPath }).count == candidates.count else {
            return nil
        }
        return scanned.first { candidate in
            !taken.contains(candidate.id)
                && candidate.fileURL.path == draft.fileURL.path
                && candidate.keyPath == draft.keyPath
                && candidate.lineNumber == draft.lineNumber
                && candidate.valueStartOffset == draft.valueStartOffset
                && candidate.originalValue == draft.originalValue
        }
    }

    /// The only scanned value still holding a carried draft's text under
    /// its key path, when there is exactly one, the count of values with
    /// that key path did not change, and its place or stable key agrees
    /// with the draft's. The count guard matters here too: deletions can
    /// leave one survivor holding the text, and that survivor alone does
    /// not prove it is the drafted value.
    private static func uniqueTextTarget(
        for draft: LuaEditableValue,
        in scanned: [LuaEditableValue],
        previousValues: [LuaEditableValue],
        taken: Set<LuaEditableValue.ID>
    ) -> LuaEditableValue? {
        let candidates = scanned.filter { $0.keyPath == draft.keyPath }
        guard previousValues.filter({ $0.keyPath == draft.keyPath }).count == candidates.count else {
            return nil
        }
        let sameText = candidates.filter { candidate in
            candidate.originalValue == draft.originalValue
                && !taken.contains(candidate.id)
        }
        guard sameText.count == 1 else { return nil }
        let only = sameText[0]
        guard isAtSamePlace(only, as: draft) || hasSameStableKey(only, as: draft) else {
            return nil
        }
        return only
    }

    /// True when a candidate sits at the place a draft came from: the same
    /// file path, line and value start offset.
    private static func isAtSamePlace(_ candidate: LuaEditableValue, as draft: LuaEditableValue) -> Bool {
        candidate.fileURL.path == draft.fileURL.path
            && candidate.lineNumber == draft.lineNumber
            && candidate.valueStartOffset == draft.valueStartOffset
    }

    /// True when a candidate carries a draft's non-empty stable key.
    private static func hasSameStableKey(_ candidate: LuaEditableValue, as draft: LuaEditableValue) -> Bool {
        !draft.stableKey.isEmpty && candidate.stableKey == draft.stableKey
    }

    /// The values with duplicate ids made unique, keeping the first row
    /// under each id.
    ///
    /// A missing draft kept beside a scanned row at the place the draft
    /// came from, holding different text, would carry that row's id: the
    /// id names the place, and both rows name it. The later row gets a
    /// `#missing` suffix so the value list and the value index never hold
    /// two rows under one id. Its place fields stay as they are, so a
    /// later merge can still reattach it by exact identity.
    private static func uniquifiedIDs(_ values: [LuaEditableValue]) -> [LuaEditableValue] {
        var seen: Set<LuaEditableValue.ID> = []
        return values.map { value in
            guard seen.contains(value.id) else {
                seen.insert(value.id)
                return value
            }
            var candidate = "\(value.id)#missing"
            var suffix = 2
            while seen.contains(candidate) {
                candidate = "\(value.id)#missing-\(suffix)"
                suffix += 1
            }
            seen.insert(candidate)
            return withID(value, id: candidate)
        }
    }

    private static func withID(_ value: LuaEditableValue, id: String) -> LuaEditableValue {
        var copy = LuaEditableValue(
            id: id,
            fileURL: value.fileURL,
            keyPath: value.keyPath,
            lineNumber: value.lineNumber,
            kind: value.kind,
            originalValue: value.originalValue,
            draftValue: value.draftValue,
            suggestedValues: value.suggestedValues,
            valueStartOffset: value.valueStartOffset,
            valueEndOffset: value.valueEndOffset,
            sourceSnapshot: value.sourceSnapshot
        )
        copy.stableKey = value.stableKey
        copy.isMissingFromFile = value.isMissingFromFile
        return copy
    }

    /// Marks the file as gone from disk. The session keeps its values and
    /// drafts so the work is not lost when the file comes back.
    mutating func markMissingFromDisk() {
        file.isMissingFromDisk = true
        loadError = "The file is missing from disk."
    }

    /// Clears the missing state when the file is back on disk, even when a
    /// raw draft is still open.
    mutating func clearMissingState() {
        file.isMissingFromDisk = false
        loadError = nil
    }

    /// Records a successful save by the session saver: the saved contents
    /// are what is on disk now, and the raw draft is cleared.
    mutating func markSaved(with contents: String) {
        savedContents = contents
        draftContents = nil
        loadError = nil
    }
}

enum DocumentSessionError: LocalizedError {
    case changedOnDisk
    case competingDrafts
    case unrepresentableValue(String, String)

    var errorDescription: String? {
        switch self {
        case .changedOnDisk:
            return "The file changed on disk after editing began. Revert the draft to load the current file, then reapply your edit."
        case .competingDrafts:
            return "This file has both source and control edits. Discard one editing mode before saving so neither draft is overwritten."
        case .unrepresentableValue(let keyPath, let fileName):
            return "The value of \(keyPath) in \(fileName) cannot be written: use a single line for a text value, a real number for a number, a hex colour for a colour, and true or false for a switch. The draft was kept."
        }
    }
}