import Foundation
@testable import SketchyBarStudio
import XCTest

final class ResolvedPlanCacheTests: XCTestCase {
    private let plan = BarRenderPlan(defaults: [], bar: [], items: [], warnings: [])

    /// A root that did not change is not run again.
    ///
    /// The run of the Lua is the expensive half of a render, and the pane
    /// renders again on every keystroke of a draft. The resolution is kept
    /// while the files on disk are the same, so the second plan of the
    /// same root reuses the first one.
    func testAnUnchangedRootRunsOnce() throws {
        let cache = ResolvedPlanCache()
        var runs = 0
        let run = { () throws -> BarRenderPlan in
            runs += 1
            return self.plan
        }

        _ = try cache.plan(for: "/config", signature: 1, run: run)
        _ = try cache.plan(for: "/config", signature: 1, run: run)

        XCTAssertEqual(runs, 1)
    }

    /// A timeout is cached too.
    ///
    /// A config whose Lua hits the deadline would otherwise run the
    /// interpreter and time out on every keystroke of a draft. The timeout
    /// failure is kept while the files on disk are the same.
    func testATimeoutRunsOnce() {
        let cache = ResolvedPlanCache()
        var runs = 0
        let run = { () throws -> BarRenderPlan in
            runs += 1
            throw LuaConfigRunner.Failure.timedOut("the deadline")
        }

        XCTAssertThrowsError(try cache.plan(for: "/config", signature: 1, run: run))
        XCTAssertThrowsError(try cache.plan(for: "/config", signature: 1, run: run))

        XCTAssertEqual(runs, 1)
    }
}
