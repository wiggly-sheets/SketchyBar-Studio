import CoreGraphics
import Foundation
@testable import SketchyBarStudio
import XCTest

/// Writes text to a file, creating its folder first.
///
/// The shared copy of the helper each suite used to declare privately.
func writeTestFile(_ contents: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try contents.write(to: url, atomically: true, encoding: .utf8)
}

/// The render plan of a config root.
func renderPlan(of root: URL) -> BarRenderPlan {
    let request = BarRenderRequest(files: files(of: root), root: root, displayWidthPoints: 480, displayHeightPoints: 25)
    return BarRendererService.plan(for: request)
}

/// The files of a config root, as the render reads them.
///
/// The key of the drafts is the path of the file relative to the root of
/// the config, the way the sidebar names a file.
func files(of root: URL, drafts: [String: String] = [:]) -> [BarRenderFile] {
    let locator = SketchyBarConfigLocator()
    return locator.configFiles(in: root).compactMap { url in
        guard let kind = locator.kind(for: url) else { return nil }
        let relative = ConfigPath.relativePath(of: url, from: root) ?? url.lastPathComponent
        return BarRenderFile(url: url, kind: kind, contents: drafts[relative])
    }
}

/// A fresh folder under the temporary directory, removed when the test ends.
///
/// The folder is a named folder with a UUID folder inside it, so a run never
/// shares a path with another. Pass the test case so it can register the
/// removal: `try makeTestDirectory(prefix: "MyTests", on: self)`.
func makeTestDirectory(prefix: String, on testCase: XCTestCase) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(prefix)
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    testCase.addTeardownBlock {
        try? FileManager.default.removeItem(at: url)
    }
    return url
}

extension XCTestCase {
    /// Defaults in a suite of their own, removed when the test ends.
    func makeDefaults(_ prefix: String = "Tests") throws -> UserDefaults {
        let name = "\(prefix)-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    /// A store on a config of the test, with defaults of its own.
    ///
    /// The defaults are a suite of the test, removed when the test ends, so
    /// a test never writes the settings of the user and the order of the
    /// tests does not matter. A test that reads what the store saved passes
    /// its own suite with `defaults`; every other test gets a fresh one.
    @MainActor
    func makeTestStore(
        configRoot: URL,
        undoStack: UndoStack? = nil,
        libraryURL: URL? = nil,
        defaults: UserDefaults? = nil,
        liveBarRunner: LiveBarRunning = SketchyBarRunner(),
        liveBarSnapshotStore: LiveBarSnapshotStore = LiveBarSnapshotStore(),
        liveSketchyBarConfigURL: URL? = nil,
        liveBarDebounceInterval: TimeInterval = LiveBarDebouncer.interval
    ) throws -> SketchyBarStore {
        SketchyBarStore(
            configRoot: configRoot,
            undoStack: undoStack,
            libraryURL: libraryURL,
            defaults: try defaults ?? makeDefaults(),
            liveBarRunner: liveBarRunner,
            liveBarSnapshotStore: liveBarSnapshotStore,
            liveSketchyBarConfigURL: liveSketchyBarConfigURL,
            liveBarDebounceInterval: liveBarDebounceInterval
        )
    }

    /// The root of a fixture of the tests.
    ///
    /// The path is relative to TestSupport.swift, so the test files stay in
    /// the same folder as it.
    func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent(name, isDirectory: true)
    }

    /// The plan of a fixture, resolved with Lua.
    func plan(of name: String) -> BarRenderPlan {
        renderPlan(of: fixture(name))
    }

    /// The aliases of the items of a plan, in the order of the plan.
    func aliases(_ plan: BarRenderPlan) -> [String] {
        plan.items.map(\.alias)
    }
}

// MARK: - The measurement of the process

/// The number of open file descriptors of the process.
func openFileDescriptorCount() -> Int {
    // The flavour of proc_pidinfo for the list of file descriptors. The
    // Darwin module of Swift does not export the macros of <sys/proc_info.h>.
    let procPidListFds: Int32 = 1
    let capacity = 1024
    let stride = MemoryLayout<proc_fdinfo>.stride
    let size = Int32(stride * capacity)
    let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                                  alignment: MemoryLayout<proc_fdinfo>.alignment)
    defer { buffer.deallocate() }

    let count = proc_pidinfo(getpid(), procPidListFds, 0, buffer, size)
    return Int(count) / stride
}

/// The resident size of the process, in bytes.
func residentSize() -> UInt64 {
    // The flavour of proc_pidinfo for the task info.
    let procPidTaskInfo: Int32 = 4
    var info = proc_taskinfo()
    let size = Int32(MemoryLayout<proc_taskinfo>.stride)
    let written = withUnsafeMutablePointer(to: &info) { pointer in
        proc_pidinfo(getpid(), procPidTaskInfo, 0, pointer, size)
    }
    return written == size ? info.pti_resident_size : 0
}

/// The pixels of an image in one format, so two images can be compared.
///
/// The colour space is sRGB and the alpha is premultiplied.
func pixels(of image: CGImage) -> [UInt8] {
    let width = image.width
    let height = image.height
    let bytesPerRow = width * 4
    var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
    bytes.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data: buffer.baseAddress,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return bytes
}

/// Splits a "key=value" property. The value keeps everything after the
/// first "=".
func splitProperty(_ property: String) -> (String, String)? {
    guard let separator = property.firstIndex(of: "=") else { return nil }
    return (String(property[property.startIndex..<separator]),
            String(property[property.index(after: separator)...]))
}

/// The raw value of a key path of an item.
func itemValue(_ keyPath: String, in item: StructuredItem) -> String? {
    item.values.first { $0.keyPath == keyPath }?.rawValue
}

/// The value of a property of an item of a plan.
func planValue(_ plan: BarRenderPlan, _ alias: String, _ key: String) -> String? {
    plan.items
        .first { $0.alias == alias }?
        .properties
        .first { $0.key == key }?
        .value
}

/// The text of an item file the tests generate, with the values they use.
func scaffolderContents(for template: ItemScaffolder.Template,
                        alias: String,
                        using scaffolder: ItemScaffolder = ItemScaffolder()) -> String {
    scaffolder.fileContents(
        template: template,
        alias: alias,
        position: "right",
        icon: scaffolder.defaultIcon(for: template),
        label: "Hello",
        updateFreq: scaffolder.defaultUpdateFreq(for: template)
    )
}

// MARK: - The shared fixtures

/// A config file of the tests, under a root that is not on disk.
func file(_ relativePath: String, values: [LuaEditableValue] = [], kind: ConfigFileKind = .lua) -> ConfigFile {
    ConfigFile(
        url: URL(fileURLWithPath: "/tmp/root/\(relativePath)"),
        rootURL: URL(fileURLWithPath: "/tmp/root"),
        kind: kind,
        values: values,
        activationReference: nil
    )
}

/// The serialized tree of an item, the text `sketchybar --query <item>`
/// answers with.
///
/// It is nil when the core has no item with that alias, the way the daemon
/// creates no item for an event.
func serialization(of plan: BarRenderPlan, alias: String) throws -> String? {
    let handle = try XCTUnwrap(SketchyBarPreviewC.create())
    defer { SketchyBarPreviewC.destroy(handle) }

    PreviewConfigBridge.apply(plan, to: handle)

    return BarPreviewTestAccessors.itemSerialization(handle, alias: alias)
}

/// The place of the red pixels of an image.
struct RedPixelBounds {
    let originX: Double
    let width: Double
}

/// The place of the red pixels of an image, or nil when the image holds no
/// red pixel.
func redPixelBounds(of image: CGImage) -> RedPixelBounds? {
    let bytes = pixels(of: image)
    let width = image.width
    var minX = width
    var maxX = -1
    for y in 0..<image.height {
        for x in 0..<width {
            let offset = (y * width + x) * 4
            guard bytes[offset] > 200, bytes[offset + 1] < 60, bytes[offset + 2] < 60 else { continue }
            minX = min(minX, x)
            maxX = max(maxX, x)
        }
    }
    guard maxX >= minX else { return nil }
    return RedPixelBounds(originX: Double(minX), width: Double(maxX - minX + 1))
}

// MARK: - The concurrency

/// A counter that several threads can use.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        count += 1
    }
}

// MARK: - The live values

/// A test case that stops the timer of the scripts of the items when the
/// tests are done.
///
/// The timer of the preview runs the scripts of the items in the background,
/// and the vendored core holds one preview at a time: a timer that runs while
/// another test holds a preview would make that test fail. The timer is the
/// only background work of the app, so it stops here.
class LiveValuesTestCase: XCTestCase {
    override func tearDown() async throws {
        await BarRendererService.shared.stopLiveValues()
    }
}
