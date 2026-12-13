import Foundation

extension SketchyBarStore {
    @discardableResult
    func moveItem(fileID: ConfigFile.ID, direction: MoveDirection) -> Bool {
        loaderOrderController.moveItem(fileID: fileID, direction: direction)
    }

    @discardableResult
    func moveItem(fileID: ConfigFile.ID, before targetFileID: ConfigFile.ID) -> Bool {
        loaderOrderController.moveItem(fileID: fileID, before: targetFileID)
    }

    @discardableResult
    func moveItem(fileID: ConfigFile.ID, after targetFileID: ConfigFile.ID) -> Bool {
        loaderOrderController.moveItem(fileID: fileID, after: targetFileID)
    }

    @discardableResult
    func moveItem(fileID: ConfigFile.ID, before targetFileID: ConfigFile.ID?, to position: String) -> Bool {
        loaderOrderController.moveItem(fileID: fileID, before: targetFileID, to: position)
    }

    @discardableResult
    func moveItem(fileID: ConfigFile.ID, after targetFileID: ConfigFile.ID?, to position: String) -> Bool {
        loaderOrderController.moveItem(fileID: fileID, after: targetFileID, to: position)
    }

    func loaderRanks() -> [ConfigFile.ID: Int] {
        loaderOrderController.loaderRanks()
    }

    func stagedPosition(for file: ConfigFile) -> Int? {
        loaderOrderController.stagedPosition(for: file)
    }

    func setActive(_ isActive: Bool, fileID: ConfigFile.ID) {
        loaderOrderController.setActive(isActive, fileID: fileID)
    }

    func loaderKey(for file: ConfigFile) -> String? {
        loaderOrderController.loaderKey(for: file)
    }

    func baseLoaderOrder(forKey key: String) -> [ConfigFile.ID] {
        loaderOrderController.baseLoaderOrder(forKey: key)
    }

    func loaderOrderIndexes() -> [String: [ConfigFile.ID: Int]] {
        loaderOrderController.loaderOrderIndexes()
    }

    func discardStagedLoaderChange(fileID: ConfigFile.ID) {
        loaderOrderController.discardStagedLoaderChange(fileID: fileID)
    }

    func pruneStagedLoaderOrders() {
        loaderOrderController.pruneStagedLoaderOrders()
    }

    func applyStagedLoaderOrder(forKey key: String) throws {
        try loaderOrderController.applyStagedLoaderOrder(forKey: key)
    }

    func canMutateLoader(for file: ConfigFile) -> Bool {
        loaderOrderController.canMutateLoader(for: file)
    }

    func canMutateLoader(at entrypointURL: URL) -> Bool {
        loaderOrderController.canMutateLoader(at: entrypointURL)
    }
}
