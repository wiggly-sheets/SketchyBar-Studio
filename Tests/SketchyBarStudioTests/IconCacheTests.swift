import AppKit
import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the cache of the icon images.
///
/// Only a value that looks like a bundle id is looked up, each one once, and
/// the cache drops the oldest entry when it is full.
final class IconCacheTests: XCTestCase {

    func testOnlyValuesWithADotCanBeBundleIdentifiers() {
        XCTAssertTrue(SketchyBarIcon.canBeBundleIdentifier("com.apple.Safari"))
        XCTAssertFalse(SketchyBarIcon.canBeBundleIdentifier("Safari"))
        XCTAssertFalse(SketchyBarIcon.canBeBundleIdentifier(""))
        XCTAssertFalse(SketchyBarIcon.canBeBundleIdentifier("com apple Safari"))
    }

    func testAValueThatIsNotABundleIdIsNeverLookedUp() {
        var lookups = 0
        let cache = SketchyBarIconImageCache(lookup: { _ in
            lookups += 1
            return nil
        })

        let image = cache.image(for: SketchyBarIcon.parse("app.notabundleid"))

        XCTAssertNil(image)
        XCTAssertEqual(lookups, 0, "the system must not be asked for a value that is no bundle id")
    }

    func testABundleIdIsLookedUpOnce() {
        var lookups = 0
        let cache = SketchyBarIconImageCache(lookup: { _ in
            lookups += 1
            return nil
        })
        let icon = SketchyBarIcon.parse("app.com.apple.Safari")

        _ = cache.image(for: icon)
        _ = cache.image(for: icon)

        XCTAssertEqual(lookups, 1)
    }

    func testTheCacheDropsTheOldestEntryWhenItIsFull() {
        var lookups = 0
        let cache = SketchyBarIconImageCache(lookup: { _ in
            lookups += 1
            return nil
        })

        for index in 0..<100 {
            _ = cache.image(for: SketchyBarIcon.parse("app.com.example.app\(index)"))
        }
        XCTAssertEqual(lookups, 100)

        // The oldest entries were dropped, so they are looked up again.
        _ = cache.image(for: SketchyBarIcon.parse("app.com.example.app0"))
        XCTAssertEqual(lookups, 101)
    }
}
