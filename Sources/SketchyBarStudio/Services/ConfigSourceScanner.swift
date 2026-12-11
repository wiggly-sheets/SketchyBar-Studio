import Foundation

/// The write-back half of a config scanner.
///
/// Every language writes a draft the same way: only the changed values are
/// taken, the text on disk must be the text the values were scanned from,
/// the values are replaced from the end so their offsets stay true, and the
/// result is written atomically. A scanner adds the text of one value and,
/// when its files can hold another language, the scanner that writes that
/// one.
protocol ConfigSourceScanner {
    /// The text of one value, written in the language of the file.
    func serializedValue(_ value: LuaEditableValue) -> String

    /// The scanner that writes a file of another language, when this
    /// scanner reads one. The text is the file as it is on disk.
    func redirectedScanner(at fileURL: URL, contents: String) -> (any ConfigSourceScanner)?

    /// The scanner that writes text of another language, when this scanner
    /// reads one.
    func redirectedScanner(contents: String) -> (any ConfigSourceScanner)?

    /// Writes the changed drafts of values back into fileURL.
    func save(values: [LuaEditableValue], to fileURL: URL, rootURL: URL) throws

    /// The contents the file would have with the drafts applied. This is
    /// the exact text the save writes.
    func updatedContents(values: [LuaEditableValue], originalContents: String) -> String
}

extension ConfigSourceScanner {
    func redirectedScanner(at fileURL: URL, contents: String) -> (any ConfigSourceScanner)? { nil }
    func redirectedScanner(contents: String) -> (any ConfigSourceScanner)? { nil }

    func save(values: [LuaEditableValue], to fileURL: URL, rootURL: URL) throws {
        let changedValues = values.filter { $0.draftValue != $0.originalValue && !$0.isMissingFromFile }
        guard !changedValues.isEmpty else { return }
        let contents = try String(contentsOf: fileURL, encoding: .utf8)
        if let other = redirectedScanner(at: fileURL, contents: contents) {
            try other.save(values: values, to: fileURL, rootURL: rootURL)
            return
        }
        guard changedValues.allSatisfy({
            $0.fileURL.standardizedFileURL == fileURL.standardizedFileURL && $0.sourceSnapshot == contents
        }) else {
            throw ConfigSourceSaveError.sourceChanged(fileURL)
        }

        let updated = updatedContents(values: values, originalContents: contents)

        // Re-read right before the write so an external edit is not lost.
        let latestContents = try String(contentsOf: fileURL, encoding: .utf8)
        guard latestContents == contents else {
            throw ConfigSourceSaveError.sourceChanged(fileURL)
        }

        try SafeFileReplacer().writeAtomicallyPreservingSymlinks(updated, to: fileURL)
    }

    func updatedContents(values: [LuaEditableValue], originalContents: String) -> String {
        if let other = redirectedScanner(contents: originalContents) {
            return other.updatedContents(values: values, originalContents: originalContents)
        }

        let changedValues = values.filter { $0.draftValue != $0.originalValue && !$0.isMissingFromFile }
        var contents = originalContents
        for value in changedValues.sorted(by: { $0.valueStartOffset > $1.valueStartOffset }) {
            let start = contents.index(contents.startIndex, offsetBy: value.valueStartOffset)
            let end = contents.index(contents.startIndex, offsetBy: value.valueEndOffset)
            contents.replaceSubrange(start..<end, with: serializedValue(value))
        }
        return contents
    }

    /// The text of the value in the file it was scanned from.
    func originalSerializedValue(for value: LuaEditableValue) -> Substring {
        let start = value.sourceSnapshot.index(value.sourceSnapshot.startIndex, offsetBy: value.valueStartOffset)
        let end = value.sourceSnapshot.index(value.sourceSnapshot.startIndex, offsetBy: value.valueEndOffset)
        return value.sourceSnapshot[start..<end]
    }
}
