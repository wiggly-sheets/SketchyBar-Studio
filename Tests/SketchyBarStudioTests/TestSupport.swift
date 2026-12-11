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

/// The files of a config root, as the render reads them.
func files(of root: URL) -> [BarRenderFile] {
    let locator = SketchyBarConfigLocator()
    return locator.configFiles(in: root).compactMap { url in
        guard let kind = locator.kind(for: url) else { return nil }
        return BarRenderFile(url: url, kind: kind, contents: nil)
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
                        using scaffolder: ItemScaffolder) -> String {
    scaffolder.fileContents(
        template: template,
        alias: alias,
        position: "right",
        icon: scaffolder.defaultIcon(for: template),
        label: "Hello",
        updateFreq: scaffolder.defaultUpdateFreq(for: template)
    )
}
