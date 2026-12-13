import Foundation

extension SketchyBarStore {
    // MARK: - Item creation (forwarded to ItemCreationController)

    /// The source text of a clone, from the session of the file.
    func cloneSourceText(for file: ConfigFile) -> String? {
        itemCreationController.cloneSourceText(for: file)
    }

    /// True when the copy of a file with that name already exists.
    func cloneTargetExists(for file: ConfigFile, newName: String) -> Bool {
        itemCreationController.cloneTargetExists(for: file, newName: newName)
    }

    /// Copies an item file with a new name and a new alias.
    @discardableResult
    func cloneItem(file: ConfigFile, newName: String, newAlias: String) -> CloneItemResult? {
        itemCreationController.cloneItem(file: file, newName: newName, newAlias: newAlias)
    }

    /// Creates a new config from a template.
    @discardableResult
    func createConfig(
        name: String,
        in folder: URL,
        style: ConfigScaffolder.Style,
        starterItems: [ConfigScaffolder.StarterItem],
        overwrite: Bool = false
    ) -> NewConfigResult? {
        itemCreationController.createConfig(name: name, in: folder, style: style, starterItems: starterItems, overwrite: overwrite)
    }

    /// Creates a new config file with the given contents.
    @discardableResult
    func createItemFile(contents: String, at url: URL, overwrite: Bool = false, undoTitle: String? = nil) -> Bool {
        itemCreationController.createItemFile(contents: contents, at: url, overwrite: overwrite, undoTitle: undoTitle)
    }

    /// Removes a file the app created, when it still holds the text the app
    /// wrote.
    @discardableResult
    func removeCreatedItemFile(at url: URL, contents: String, previousBytes: Data? = nil) -> Bool {
        itemCreationController.removeCreatedItemFile(at: url, contents: contents, previousBytes: previousBytes)
    }

    /// Adds a loader line to a loader file.
    @discardableResult
    func insertLoaderLine(_ line: String, into entrypointURL: URL, forItemFile itemFileURL: URL? = nil) -> Bool {
        itemCreationController.insertLoaderLine(line, into: entrypointURL, forItemFile: itemFileURL)
    }
}
