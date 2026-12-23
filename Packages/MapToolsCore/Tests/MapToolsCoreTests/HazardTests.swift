import XCTest
import StormRadioCore
import HazardsCore
@testable import MapToolsCore

/// A source that takes `seconds` and can't be stopped, like a download that ignores being cancelled.
private struct Stubborn: RoadHazardProviding {
    var seconds: Double
    var kinds: [RoadHazards.Kind] = RoadHazards.Kind.allCases
    func roadHazards(near point: GeoPoint, miles: Double, now: Date) async -> RoadHazards {
        await withCheckedContinuation { c in DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { c.resume() } }
        return RoadHazards(checks: Dictionary(uniqueKeysWithValues: kinds.map { ($0, .current(asOf: now)) }))
    }
}

final class HazardTimeoutTests: XCTestCase {
    /// How the app did it first: racing in a task group. The group waits for the slow source anyway.
    func testTaskGroupDoesNotTimeOut() async {
        let source = Stubborn(seconds: 1.5), start = Date()
        let h = await withTaskGroup(of: RoadHazards?.self) { g -> RoadHazards? in
            g.addTask { await source.roadHazards(near: Grid.p(0, 0), miles: 90, now: Grid.now) }
            g.addTask { try? await Task.sleep(nanoseconds: 100_000_000); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        XCTAssertNil(h)
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 1.4, "it gave up after 0.1 s but still waited for the source")
    }

    func testSlowSourceIsNotWaitedFor() async {
        let start = Date()
        let h = await RoadHazards.gather(from: [Stubborn(seconds: 0.01), Stubborn(seconds: 4)], near: Grid.p(0, 0), now: Grid.now, timeout: 0.5)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.5)
        for k in RoadHazards.Kind.allCases { XCTAssertEqual(h.check(k), .notChecked(why: "it took too long")) }
    }

    func testSourcesRunTogether() async {
        let start = Date()
        let h = await RoadHazards.gather(from: [Stubborn(seconds: 0.6, kinds: [.mud]), Stubborn(seconds: 0.6, kinds: [.closures]), Stubborn(seconds: 0.6, kinds: [])],
                                         near: Grid.p(0, 0), now: Grid.now, timeout: 5)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.7)
        XCTAssertTrue(h.check(.mud).isCurrent && h.check(.closures).isCurrent)
        XCTAssertFalse(h.check(.winter).isCurrent)
    }
}
