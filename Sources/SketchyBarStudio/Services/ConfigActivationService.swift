import Foundation

enum MoveDirection {
    case up
    case down
}

enum ActivationUpdateError: LocalizedError {
    case referenceChanged(URL)
    case emptyLoaderLine(URL)
    case duplicateLoaderLine(URL)
    case rollbackIncomplete(String)

    var errorDescription: String? {
        switch self {
        case .referenceChanged(let entrypointURL):
            return "Loader references in \(entrypointURL.lastPathComponent) changed on disk. Reload before updating their order or activation."
        case .emptyLoaderLine(let entrypointURL):
            return "The loader line for \(entrypointURL.lastPathComponent) is empty."
        case .duplicateLoaderLine(let entrypointURL):
            return "\(entrypointURL.lastPathComponent) already loads this file."
        case .rollbackIncomplete(let detail):
            return "The change failed and part of the rollback could not be applied: \(detail)"
        }
    }
}

/// Failures collected while undoing a change, formatted once for both
/// throwing rollback paths: entrypoint restore here and store install.
/// Both throw `ActivationUpdateError.rollbackIncomplete` with the original
/// error first, then `; rollback: ` and every failure in order.
///
/// New-config creation in `SketchyBarStore+ItemCreation` stays separate:
/// it does not throw, it reports through a status message, so it has no
/// error to combine.
struct RollbackReport {
    private(set) var failures: [String] = []

    var isEmpty: Bool { failures.isEmpty }

    mutating func record(_ error: Error) {
        failures.append(error.localizedDescription)
    }

    mutating func record(label: String, error: Error) {
        failures.append("\(label): \(error.localizedDescription)")
    }

    mutating func append(_ other: RollbackReport) {
        failures.append(contentsOf: other.failures)
    }

    func combinedError(original: Error) -> Error {
        ActivationUpdateError.rollbackIncomplete(
            "\(original.localizedDescription); rollback: \(failures.joined(separator: "; "))"
        )
    }
}

/// The content of an entrypoint before and after an activation change.
struct ActivationChange {
    let entrypointURL: URL
    let previousContents: String
    let newContents: String
}

struct ConfigActivationService {
    private let backupService = ConfigBackupService()
    private let replacer = SafeFileReplacer()

    func reference(for fileURL: URL, rootURL: URL) -> ActivationReference? {
        references(for: [fileURL], rootURL: rootURL)[fileURL.path]
    }

    /// One loader line that names more than one file of the same language.
    struct AmbiguousLoaderReference: Hashable {
        let entrypointURL: URL
        let lineNumber: Int
        let target: String
        let candidates: [URL]
    }

    func references(for fileURLs: [URL], rootURL: URL) -> [String: ActivationReference] {
        let scan = scanLoaders(for: fileURLs, rootURL: rootURL)
        return scan.matches.mapValues { matches in
            ActivationReference(
                entrypointURL: matches[0].entrypointURL,
                lineNumber: matches[0].lineNumber,
                isActive: matches.contains { $0.isActive },
                matches: matches
            )
        }
    }

    /// The loader lines that point at more than one file of the config.
    ///
    /// Such a line cannot be assigned safely, so the reference is dropped and
    /// the validator tells the user why the file cannot be toggled.
    func ambiguousLoaders(in fileURLs: [URL], rootURL: URL) -> [AmbiguousLoaderReference] {
        scanLoaders(for: fileURLs, rootURL: rootURL).ambiguities
    }

    private func scanLoaders(for fileURLs: [URL], rootURL: URL) -> (matches: [String: [ActivationMatch]],
                                                                    ambiguities: [AmbiguousLoaderReference]) {
        let candidates = fileURLs
            .filter { canToggle(fileURL: $0, rootURL: rootURL) }
            .map { ActivationLookupCandidate(fileURL: $0, targets: matchTargets(fileURL: $0, rootURL: rootURL)) }
            .filter { !$0.targets.isEmpty }
        var matchesByFile: [String: [ActivationMatch]] = [:]
        var ambiguities: [AmbiguousLoaderReference] = []

        let entrypointURLs = ConfigGraphService.entrypoints(in: rootURL)
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        for entrypoint in entrypointURLs {
            guard let contents = try? readText(entrypoint) else { continue }
            let isLua = LuaSourceDetection.isLua(contents)

            for (offset, line) in LoaderLine.lines(in: contents).enumerated() {
                let text = String(line)
                guard let target = loaderTarget(in: text, isLua: isLua) else {
                    continue
                }

                let parsedTargets = normalizedTargetForms(target, rootURL: rootURL)
                let matched = candidates.filter { !$0.targets.isDisjoint(with: parsedTargets) }
                // A target of the Lua language points at a Lua file, and a
                // target of the shell points at a shell file. Without this,
                // `items/a.lua` and `items/a.sh` would both answer to
                // `require("items.a")` and neither could be toggled.
                let languageMatches = matched.filter { candidate in
                    let ext = candidate.fileURL.pathExtension.lowercased()
                    if isLua { return ext == "lua" }
                    return ext.isEmpty || ["sh", "bash", "zsh"].contains(ext)
                }
                let selected = languageMatches.isEmpty ? matched : languageMatches
                guard selected.count == 1 else {
                    if selected.count > 1 {
                        ambiguities.append(AmbiguousLoaderReference(
                            entrypointURL: entrypoint,
                            lineNumber: offset + 1,
                            target: target,
                            candidates: selected.map(\.fileURL).sorted { $0.path < $1.path }
                        ))
                    }
                    continue
                }

                matchesByFile[selected[0].fileURL.path, default: []].append(
                    ActivationMatch(
                        entrypointURL: entrypoint,
                        lineNumber: offset + 1,
                        isActive: !isCommented(text, isLua: isLua)
                    )
                )
            }
        }

        return (matchesByFile, ambiguities)
    }

    func moveReference(for file: ConfigFile, direction: MoveDirection) throws {
        guard let reference = file.activationReference else { return }
        let contents = try readText(reference.entrypointURL)
        let isLua = LuaSourceDetection.isLua(contents)
        var lines = LoaderLine.splitPreservingNewlines(in: contents)
        let index = reference.lineNumber - 1
        guard lines.lines.indices.contains(index),
              line(lines.lines[index], references: file, isLua: isLua) else {
            throw ActivationUpdateError.referenceChanged(reference.entrypointURL)
        }

        let loaderIndices = lines.lines.indices.filter {
            loaderTarget(in: lines.lines[$0], isLua: isLua) != nil
        }
        guard let currentPosition = loaderIndices.firstIndex(of: index) else {
            throw ActivationUpdateError.referenceChanged(reference.entrypointURL)
        }
        let targetPosition = direction == .up ? currentPosition - 1 : currentPosition + 1
        guard loaderIndices.indices.contains(targetPosition) else { return }
        let targetIndex = loaderIndices[targetPosition]
        lines.lines.swapAt(index, targetIndex)
        try writeIfChanged(
            lines: lines,
            originalContents: contents,
            entrypointURL: reference.entrypointURL,
            rootURL: file.rootURL
        )
    }

    func moveReference(for file: ConfigFile, before targetFile: ConfigFile) throws {
        guard let source = file.activationReference,
              let target = targetFile.activationReference,
              source.entrypointURL == target.entrypointURL else {
            return
        }

        let contents = try readText(source.entrypointURL)
        let isLua = LuaSourceDetection.isLua(contents)
        var lines = LoaderLine.splitPreservingNewlines(in: contents)
        let sourceIndex = source.lineNumber - 1
        let targetIndex = target.lineNumber - 1
        guard lines.lines.indices.contains(sourceIndex),
              lines.lines.indices.contains(targetIndex),
              sourceIndex != targetIndex else {
            return
        }
        guard line(lines.lines[sourceIndex], references: file, isLua: isLua),
              line(lines.lines[targetIndex], references: targetFile, isLua: isLua) else {
            throw ActivationUpdateError.referenceChanged(source.entrypointURL)
        }

        let loaderIndices = lines.lines.indices.filter {
            loaderTarget(in: lines.lines[$0], isLua: isLua) != nil
        }
        guard let sourcePosition = loaderIndices.firstIndex(of: sourceIndex),
              let targetPosition = loaderIndices.firstIndex(of: targetIndex) else {
            throw ActivationUpdateError.referenceChanged(source.entrypointURL)
        }

        var loaderLines = loaderIndices.map { lines.lines[$0] }
        let movedLine = loaderLines.remove(at: sourcePosition)
        let insertionPosition = sourcePosition < targetPosition ? targetPosition - 1 : targetPosition
        loaderLines.insert(movedLine, at: insertionPosition)
        for (lineIndex, loaderLine) in zip(loaderIndices, loaderLines) {
            lines.lines[lineIndex] = loaderLine
        }
        try writeIfChanged(
            lines: lines,
            originalContents: contents,
            entrypointURL: source.entrypointURL,
            rootURL: file.rootURL
        )
    }

    func moveReferences(in files: [ConfigFile], to orderedFileIDs: [ConfigFile.ID]) throws {
        var orderByID: [ConfigFile.ID: Int] = [:]
        for (index, id) in orderedFileIDs.enumerated() where orderByID[id] == nil {
            orderByID[id] = index
        }

        let eligibleFiles = files.filter {
            $0.activationReference != nil && orderByID[$0.id] != nil
        }
        let filesByRoot = Dictionary(grouping: eligibleFiles) { $0.rootURL.standardizedFileURL.path }

        for rootFiles in filesByRoot.values {
            guard let rootURL = rootFiles.first?.rootURL else { continue }
            let currentReferences = references(for: rootFiles.map(\.url), rootURL: rootURL)
            for file in rootFiles where currentReferences[file.url.path] == nil {
                throw ActivationUpdateError.referenceChanged(
                    file.activationReference?.entrypointURL ?? rootURL
                )
            }

            var filesByEntrypoint: [String: [ConfigFile]] = [:]
            for file in rootFiles {
                guard let reference = currentReferences[file.url.path] else {
                    throw ActivationUpdateError.referenceChanged(
                        file.activationReference?.entrypointURL ?? rootURL
                    )
                }
                filesByEntrypoint[reference.entrypointURL.standardizedFileURL.path, default: []].append(file)
            }
            var pending: [(url: URL, contents: String, lines: LoaderLine.PreservedLines)] = []
            for entrypointFiles in filesByEntrypoint.values {
                guard let firstFile = entrypointFiles.first,
                      let entrypointURL = currentReferences[firstFile.url.path]?.entrypointURL else {
                    continue
                }

                let desiredFiles = entrypointFiles.sorted {
                    orderByID[$0.id, default: .max] < orderByID[$1.id, default: .max]
                }
                guard desiredFiles.count > 1 else { continue }
                let contents = try readText(entrypointURL)
                let isLua = LuaSourceDetection.isLua(contents)
                var lines = LoaderLine.splitPreservingNewlines(in: contents)
                var lineByFileID: [ConfigFile.ID: String] = [:]
                var loaderSlots: [Int] = []

                for file in desiredFiles {
                    guard let reference = currentReferences[file.url.path] else {
                        throw ActivationUpdateError.referenceChanged(entrypointURL)
                    }
                    let lineIndex = reference.lineNumber - 1
                    guard lines.lines.indices.contains(lineIndex),
                          line(lines.lines[lineIndex], references: file, isLua: isLua) else {
                        throw ActivationUpdateError.referenceChanged(entrypointURL)
                    }
                    loaderSlots.append(lineIndex)
                    lineByFileID[file.id] = lines.lines[lineIndex]
                }

                loaderSlots.sort()
                for (lineIndex, file) in zip(loaderSlots, desiredFiles) {
                    guard let loaderLine = lineByFileID[file.id] else {
                        throw ActivationUpdateError.referenceChanged(entrypointURL)
                    }
                    lines.lines[lineIndex] = loaderLine
                }
                pending.append((entrypointURL, contents, lines))
            }

            // Every entrypoint is read and worked out before the first one
            // is written, and a write that fails puts the entrypoints it
            // already wrote back. A reorder therefore never leaves half of
            // the loaders in the new order.
            var changes: [ActivationChange] = []
            for item in pending {
                do {
                    try writeIfChanged(
                        lines: item.lines,
                        originalContents: item.contents,
                        entrypointURL: item.url,
                        rootURL: rootURL
                    )
                    changes.append(ActivationChange(
                        entrypointURL: item.url,
                        previousContents: item.contents,
                        newContents: item.lines.contents
                    ))
                } catch {
                    var report = RollbackReport()
                    do {
                        try restore(changes, rootURL: rootURL)
                    } catch {
                        report.record(error)
                    }
                    if !report.isEmpty {
                        throw report.combinedError(original: error)
                    }
                    throw error
                }
            }
        }
    }

    /// Comments or uncomments every loader line that references the file, so
    /// a file loaded from two entrypoints toggles in both places. Returns the
    /// content of every entrypoint before and after the change, so the
    /// change can be undone.
    @discardableResult
    func setActive(_ isActive: Bool, for file: ConfigFile) throws -> [ActivationChange] {
        guard let reference = file.activationReference else {
            return []
        }

        let matchesByEntrypoint = Dictionary(grouping: reference.allMatches) {
            $0.entrypointURL.standardizedFileURL.path
        }

        var changes: [ActivationChange] = []
        for entrypointPath in matchesByEntrypoint.keys.sorted() {
            let matches = matchesByEntrypoint[entrypointPath] ?? []
            guard let entrypointURL = matches.first?.entrypointURL else { continue }
            do {
                let contents = try readText(entrypointURL)
                let lines = try activatedLines(
                    isActive,
                    for: file,
                    matches: matches,
                    in: contents,
                    entrypointURL: entrypointURL
                )

                try writeIfChanged(
                    lines: lines,
                    originalContents: contents,
                    entrypointURL: entrypointURL,
                    rootURL: file.rootURL
                )
                changes.append(ActivationChange(
                    entrypointURL: entrypointURL,
                    previousContents: contents,
                    newContents: lines.contents
                ))
            } catch {
                // A second entrypoint can refuse the change after the first
                // one was written. Put the written entrypoints back before
                // the error reaches the user, so no loader is left half
                // toggled without an undo step.
                var report = RollbackReport()
                do {
                    try restore(changes, rootURL: file.rootURL)
                } catch {
                    report.record(error)
                }
                if !report.isEmpty {
                    throw report.combinedError(original: error)
                }
                throw error
            }
        }
        return changes
    }

    /// Adds a loader line to an entrypoint.
    ///
    /// The line goes after the last loader line of the file, so it lands
    /// inside the block that loads the other items. A file without a loader
    /// line gets the new line at the end.
    ///
    /// The write goes through the same guards as every other loader write:
    /// the file is read again before the write, a backup is made first, and
    /// a symlinked file keeps its link.
    @discardableResult
    func insertLoaderLine(_ line: String, into entrypointURL: URL, rootURL: URL) throws -> ActivationChange {
        let contents = try readText(entrypointURL)
        let isLua = LuaSourceDetection.isLua(contents)
        var lines = LoaderLine.splitPreservingNewlines(in: contents)

        let newLine = line.trimmingCharacters(in: .whitespaces)
        guard !newLine.isEmpty else {
            throw ActivationUpdateError.emptyLoaderLine(entrypointURL)
        }
        guard !lines.lines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == newLine }) else {
            throw ActivationUpdateError.duplicateLoaderLine(entrypointURL)
        }

        let loaderIndices = lines.lines.indices.filter { loaderTarget(in: lines.lines[$0], isLua: isLua) != nil }
        let insertionIndex = loaderIndices.last.map { $0 + 1 } ?? lines.lines.count
        lines.insertLine(newLine, at: insertionIndex)

        try writeIfChanged(
            lines: lines,
            originalContents: contents,
            entrypointURL: entrypointURL,
            rootURL: rootURL
        )

        return ActivationChange(
            entrypointURL: entrypointURL,
            previousContents: contents,
            newContents: lines.contents
        )
    }

    /// Puts the previous content back on every entrypoint an activation
    /// change touched.
    ///
    /// The restore runs in two phases. Phase 1 reads every entrypoint,
    /// checks that it still holds the content the change produced, plans
    /// the restored contents for each, and checks that every file lies
    /// inside the config root, so
    /// the backup in phase 2 cannot refuse it. Phase 1 writes nothing and
    /// throws the first failure it finds, so a change that cannot be
    /// applied leaves every entrypoint untouched.
    ///
    /// Phase 2 then backs up and writes each entrypoint in order, through
    /// the same guards as every other loader write: the file is read again
    /// immediately before its write, a backup is made first, and a
    /// symlinked file keeps its link. If a phase 2 write fails,
    /// entrypoints already written are put back to the content they held
    /// before the restore, which is the content their phase 2 backups
    /// hold. That rollback is best effort: a failure to roll back is
    /// reported as `rollbackIncomplete` together with the original error.
    func restore(_ changes: [ActivationChange], rootURL: URL) throws {
        // Phase 1: read and validate everything, write nothing.
        var planned: [(change: ActivationChange, restoredContents: String)] = []
        for change in changes {
            let text = try readTextWithMark(change.entrypointURL)
            guard text.contents == change.newContents else {
                throw ActivationUpdateError.referenceChanged(change.entrypointURL)
            }
            // Same inside-root rule ConfigBackupService.backup applies,
            // checked now so phase 2 cannot fail a backup after earlier
            // entrypoints were already written.
            try assertInsideConfigRoot(change.entrypointURL, rootURL: rootURL)
            planned.append((change, change.previousContents))
        }

        // Phase 2: back up and write each entrypoint in order.
        var written: [ActivationChange] = []
        do {
            for item in planned {
                _ = try backupService.backup(
                    fileURL: item.change.entrypointURL,
                    rootURL: rootURL
                )
                let current = try readTextWithMark(item.change.entrypointURL)
                guard current.contents == item.change.newContents else {
                    throw ActivationUpdateError.referenceChanged(item.change.entrypointURL)
                }
                // The byte-order mark is not part of the parsed text, so it
                // is put back here.
                try replacer.writeAtomicallyPreservingSymlinks(
                    current.mark + item.restoredContents,
                    to: item.change.entrypointURL
                )
                written.append(item.change)
            }
        } catch {
            // Put entrypoints written so far back to the content they held
            // before the restore. No backup is taken here: the phase 2
            // backup already holds that content, and backing up again
            // would overwrite it with the restored text.
            var report = RollbackReport()
            for change in written.reversed() {
                do {
                    let current = try readTextWithMark(change.entrypointURL)
                    guard current.contents == change.previousContents else {
                        throw ActivationUpdateError.referenceChanged(change.entrypointURL)
                    }
                    try replacer.writeAtomicallyPreservingSymlinks(
                        current.mark + change.newContents,
                        to: change.entrypointURL
                    )
                } catch {
                    report.record(label: change.entrypointURL.lastPathComponent, error: error)
                }
            }
            // This restore throws: the original error plus the rollback
            // detail travels in `rollbackIncomplete` (via `RollbackReport`,
            // shared with store install), so a part-applied restore is
            // never silent. New-config creation in the store reports
            // differently by contract: it is non-throwing and appends
            // rollback failures to its status message.
            if !report.isEmpty {
                throw report.combinedError(original: error)
            }
            throw error
        }
    }

    /// Throws when `fileURL` lies outside `rootURL`, following the same
    /// prefix rule `ConfigBackupService.backup` applies.
    private func assertInsideConfigRoot(_ fileURL: URL, rootURL: URL) throws {
        guard ConfigPath.isInside(fileURL, root: rootURL) else {
            throw ConfigBackupError.fileOutsideRoot(fileURL.path)
        }
    }

    /// The lines of an entrypoint with every loader line that references the
    /// file commented or uncommented.
    private func activatedLines(
        _ isActive: Bool,
        for file: ConfigFile,
        matches: [ActivationMatch],
        in contents: String,
        entrypointURL: URL
    ) throws -> LoaderLine.PreservedLines {
        let isLua = LuaSourceDetection.isLua(contents)
        var lines = LoaderLine.splitPreservingNewlines(in: contents)

        for match in matches {
            let index = match.lineNumber - 1
            guard lines.lines.indices.contains(index),
                  line(lines.lines[index], references: file, isLua: isLua) else {
                throw ActivationUpdateError.referenceChanged(entrypointURL)
            }
            lines.lines[index] = isActive ? uncomment(lines.lines[index], isLua: isLua) : comment(lines.lines[index], isLua: isLua)
        }
        return lines
    }

    private func line(_ line: String, references file: ConfigFile, isLua: Bool) -> Bool {
        guard let target = loaderTarget(in: line, isLua: isLua) else {
            return false
        }
        return !matchTargets(fileURL: file.url, rootURL: file.rootURL)
            .isDisjoint(with: normalizedTargetForms(target, rootURL: file.rootURL))
    }

    /// Writes the entrypoint only when it still holds the content the change
    /// was computed from, so an external edit is never overwritten.
    private func writeIfChanged(
        lines: LoaderLine.PreservedLines,
        originalContents: String,
        entrypointURL: URL,
        rootURL: URL
    ) throws {
        let updatedContents = lines.contents
        guard updatedContents != originalContents else { return }

        let currentContents = try readText(entrypointURL)
        guard currentContents == originalContents else {
            throw ActivationUpdateError.referenceChanged(entrypointURL)
        }

        _ = try backupService.backup(fileURL: entrypointURL, rootURL: rootURL)

        let finalText = try readTextWithMark(entrypointURL)
        guard finalText.contents == originalContents else {
            throw ActivationUpdateError.referenceChanged(entrypointURL)
        }

        // The byte-order mark is not part of the parsed text, so it is put
        // back here. A file that only differs by the mark is no conflict.
        try replacer.writeAtomicallyPreservingSymlinks(
            finalText.mark + updatedContents,
            to: entrypointURL
        )
    }

    /// The text of an entrypoint and the byte-order mark it starts with.
    private struct EntryPointText {
        let contents: String
        let mark: String
    }

    /// Reads an entrypoint without a leading byte-order mark so the first
    /// line matches loader patterns like every other line.
    private func readText(_ url: URL) throws -> String {
        try readTextWithMark(url).contents
    }

    /// Reads an entrypoint and keeps the byte-order mark, so a write can put
    /// it back.
    ///
    /// The mark is read from the bytes: the UTF-8 decoder of Foundation drops
    /// it, so a decoded string can never show it.
    private func readTextWithMark(_ url: URL) throws -> EntryPointText {
        let data = try Data(contentsOf: url)
        let mark = ByteOrderMark.mark(of: data)
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return EntryPointText(contents: ByteOrderMark.stripping(from: text), mark: mark)
    }

    private func isCommented(_ line: String, isLua: Bool) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if isLua {
            return trimmed.hasPrefix("--")
        }
        return trimmed.hasPrefix("#")
    }

    private func comment(_ line: String, isLua: Bool) -> String {
        if isCommented(line, isLua: isLua) {
            return line
        }

        let marker = isLua ? "-- " : "# "
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        return indent + marker + String(line.dropFirst(indent.count))
    }

    private func uncomment(_ line: String, isLua: Bool) -> String {
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        var rest = String(line.dropFirst(indent.count))
        if isLua {
            if rest.hasPrefix("-- ") {
                rest.removeFirst(3)
            } else if rest.hasPrefix("--") {
                rest.removeFirst(2)
            }
        } else if rest.hasPrefix("# ") {
            rest.removeFirst(2)
        } else if rest.hasPrefix("#") {
            rest.removeFirst(1)
        }
        return indent + rest
    }

    /// Loader targets that select this file. Bare names only count for files
    /// in the config root: SketchyBar resolves `require("battery")` to
    /// `<root>/battery.lua`, never to `items/battery.lua`.
    private func matchTargets(fileURL: URL, rootURL: URL) -> Set<String> {
        let relative = ConfigPath.relativePath(of: fileURL, from: rootURL) ?? fileURL.lastPathComponent
        let noExtension = (relative as NSString).deletingPathExtension
        let dotted = noExtension.replacingOccurrences(of: "/", with: ".")

        var targets = Set([
            relative.lowercased(),
            noExtension.lowercased(),
            dotted.lowercased()
        ])

        // A module folder is loaded by its name: `require("helpers")` loads
        // `helpers/init.lua`.
        if let moduleName = moduleName(for: relative) {
            targets.insert(moduleName)
        }

        if !relative.contains("/") {
            targets.insert(fileURL.lastPathComponent.lowercased())
            targets.insert(fileURL.deletingPathExtension().lastPathComponent.lowercased())
        }

        return targets.filter { !$0.isEmpty }
    }

    /// The name a module folder is required by: `helpers/init.lua` is
    /// required as `helpers`.
    private func moduleName(for relative: String) -> String? {
        let components = relative.split(separator: "/").map(String.init)
        guard components.count > 1 else { return nil }
        let last = components[components.count - 1].lowercased()
        guard ConfigGraphService.folderInitNames.contains(last) else { return nil }
        let folder = components.dropLast().joined(separator: ".").lowercased()
        return folder.isEmpty ? nil : folder
    }

    private func loaderTarget(in line: String, isLua: Bool) -> String? {
        var statement = line.trimmingCharacters(in: .whitespaces)

        if isLua, statement.hasPrefix("--") {
            statement.removeFirst(2)
            statement = statement.trimmingCharacters(in: .whitespaces)
        } else if !isLua, statement.hasPrefix("#") {
            statement.removeFirst()
            statement = statement.trimmingCharacters(in: .whitespaces)
        }

        let patterns = isLua ? LoaderLine.luaPatterns : LoaderLine.shellPatterns
        let range = NSRange(statement.startIndex..<statement.endIndex, in: statement)
        return LoaderLine.firstCapture(in: patterns, text: statement, range: range)
    }

    /// The names a loader target can match, folded to lower case.
    ///
    /// The loader text is stripped of the config root and the
    /// config-location variables by `LoaderTarget`, then folded because the
    /// names it is compared against (`matchTargets`) are folded too.
    private func normalizedTargetForms(_ loaderTarget: String, rootURL: URL) -> Set<String> {
        var raw = loaderTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        // A Lua literal can carry a shell-looking command; the old matching
        // dropped it, so it stays dropped.
        let commandPrefixes = ["source ", ". ", "bash ", "zsh ", "sh "]
        if let prefix = commandPrefixes.first(where: { raw.lowercased().hasPrefix($0) }) {
            raw.removeFirst(prefix.count)
            raw = raw.trimmingCharacters(in: .whitespaces)
        }

        let target = LoaderTarget.relativeTarget(raw, rootURL: rootURL).lowercased()
        guard !target.isEmpty else { return [] }
        var forms: Set<String> = [target]
        let pathExtension = (target as NSString).pathExtension
        if LoaderLine.knownExtensions.contains(pathExtension) {
            forms.insert((target as NSString).deletingPathExtension)
        }
        return forms
    }

    private func canToggle(fileURL: URL, rootURL: URL) -> Bool {
        let relative = (ConfigPath.relativePath(of: fileURL, from: rootURL) ?? fileURL.lastPathComponent).lowercased()
        let coreFiles = Set(ConfigGraphService.entrypointNames)
            .union(["bar.lua", "colors.lua", "theme.lua", "themes.lua"])

        return !coreFiles.contains(relative)
    }
}

private struct ActivationLookupCandidate {
    let fileURL: URL
    let targets: Set<String>
}
