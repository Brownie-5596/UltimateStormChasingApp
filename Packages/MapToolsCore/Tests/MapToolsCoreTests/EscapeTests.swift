import XCTest
import StormRadioCore
@testable import MapToolsCore

final class EscapeTests: XCTestCase {
    private func inDanger(_ r: Route, _ s: TrackedStorm) -> Bool {
        let t = StormThreat(storm: s, depart: Grid.now)
        return stride(from: 0, through: r.seconds, by: 10).contains { t.clearanceMiles(r.position(at: $0), at: Grid.now.addingTimeInterval($0)) < 0 }
    }

    /// Storms coming from every side: no way out may run ahead of the storm or into it.
    func testNeverDownThePathWhateverTheDirection() {
        let router = Grid(size: 30).router()
        for toward in stride(from: 0.0, to: 360, by: 30) {
            // 14 miles off, coming straight at you.
            let back = (toward + 180) * .pi / 180
            let s = Grid.storm(14 * sin(back), 14 * cos(back), toward: toward, mph: 30)
            let c = EscapeCheck.run(from: Grid.p(0.02, 0), storm: s, router: router, now: Grid.now)
            guard case .inPath(let m)? = c.situation else { XCTFail("\(toward): \(String(describing: c.situation))"); continue }
            XCTAssertGreaterThan(m, 5); XCTAssertLessThan(m, 28)
            XCTAssertFalse(c.options.isEmpty, "\(toward)")
            for o in c.options {
                XCTAssertFalse(inDanger(o.route, s), "\(toward) \(o.side)")
                let off = abs((o.bearing - toward).truncatingRemainder(dividingBy: 360)), d = min(off, 360 - off)
                XCTAssertGreaterThan(d, 30, "toward \(toward): sent \(o.bearing), down the storm's path")
                let turn = Geo.normalizeDegrees(o.bearing - toward)
                if o.side == .right { XCTAssertLessThan(turn, 180) }
                if o.side == .left { XCTAssertGreaterThan(turn, 180) }
                XCTAssertGreaterThanOrEqual(o.clearMiles, 1)
            }
        }
    }

    func testRightSideComesFirstOnATie() {
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-14, 0, toward: 90, mph: 30), router: Grid(size: 25).router(), now: Grid.now)
        XCTAssertEqual(c.options.first?.side, .right)
        XCTAssertLessThan(Grid.xy(c.options[0].route.end).y, 0)
    }

    func testInsideTheStormSaysSo() {
        let s = Grid.storm(-1, 0, toward: 90, mph: 30)
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: s, router: Grid(size: 30).router(), now: Grid.now)
        XCTAssertEqual(c.situation, .inside)
        XCTAssertFalse(c.options.isEmpty)
        XCTAssertTrue(c.options.allSatisfy { $0.route.cautions.contains { $0.contains("already in this storm") } })
    }

    func testDeadEndIsNotAWayOut() {
        // The only road right (south) is a dead end: nothing joins it.
        var g = Grid(size: 20, edit: { r in min(r.a.1, r.b.1) < 0 ? nil : r }, openEdge: false)
        g.extra = (0..<18).map { .init(a: (0, -$0), b: (0, -$0 - 1), name: "Spur") }
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-14, 0, toward: 90, mph: 25), router: g.router(), now: Grid.now)
        XCTAssertFalse(c.options.isEmpty)
        XCTAssertTrue(c.options.allSatisfy { $0.side != .right })
        XCTAssertTrue(c.options.allSatisfy { !$0.route.legs.contains { $0.road == "Spur" } })
    }

    func testRiverBlocksASide() {
        // No bridge over the river 2 miles south.
        var g = Grid(size: 20, edit: { r in r.a.1 == -3 && r.b.1 == -2 ? nil : r })
        g.rivers = [.init(name: "Platte River", line: [Grid.p(-25, -2.5), Grid.p(25, -2.5)])]
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-14, 0, toward: 90, mph: 30), router: g.router(), now: Grid.now)
        XCTAssertTrue(c.options.allSatisfy { $0.side == .left || $0.side == .behind })
        XCTAssertTrue(c.barriers.contains { $0.contains("Platte River") && $0.contains("no route across it") }, "\(c.barriers)")
    }

    func testNoWayOut() {
        // One road, straight down the storm's path.
        let roads = (-20..<20).map { Grid.Road(a: ($0, 0), b: ($0 + 1, 0), name: "Only Road") }
        let router = Router(network: RoadNetwork([Grid.graph(roads)]), now: Grid.now)
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-14, 0, toward: 90, mph: 45), router: router, now: Grid.now)
        XCTAssertEqual(c.outcome, .noWayOut)
    }

    func testOldStormIsRefusedAndOlderIsWider() {
        let router = Grid(size: 25).router()
        let old = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-60, 0, toward: 90, mph: 30, age: 61 * 60), router: router, now: Grid.now)
        XCTAssertEqual(old.outcome, .stormTooOld)
        let aging = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-26.5, 0, toward: 90, mph: 25, age: 30 * 60), router: router, now: Grid.now)
        XCTAssertTrue(aging.cautions.contains { $0.contains("30 minutes old") })
        let fresh = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-14, 0, toward: 90, mph: 25), router: router, now: Grid.now)
        XCTAssertGreaterThan(aging.options[0].route.miles, fresh.options[0].route.miles)
    }

    func testUnknownMotionOnlyLeadsAway() {
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-4, 0, toward: nil, mph: nil), router: Grid(size: 30).router(), now: Grid.now)
        XCTAssertTrue(c.cautions.contains { $0.contains("motion isn't known") })
        XCTAssertFalse(c.options.isEmpty)
        XCTAssertTrue(c.options.allSatisfy { $0.side == .away })
    }

    func testNotInItsPath() {
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-5, 25, toward: 90, mph: 30), router: Grid(size: 20).router(), now: Grid.now)
        guard case .outside(let miles)? = c.situation else { return XCTFail("\(String(describing: c.situation))") }
        XCTAssertGreaterThan(miles, 8)
    }

    func testWarnedAreaIsNotAWayOut() {
        // A warned area far wider than the storm's own core on the right side.
        let poly = GeoShape(ring: [Grid.p(-16, -16), Grid.p(20, -16), Grid.p(20, 3), Grid.p(-16, 3)])
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-14, 0, toward: 90, mph: 25, polygon: poly), router: Grid(size: 25).router(), now: Grid.now)
        XCTAssertFalse(c.options.isEmpty)
        XCTAssertTrue(c.options.allSatisfy { !Geo.contains(poly, $0.route.end) })
    }

    // MARK: Storm side

    func testStormSides() {
        // Going east: the hook side is southwest of the middle.
        let s = Grid.storm(0, 0, toward: 90, mph: 30), t = StormThreat(storm: s, depart: Grid.now)
        XCTAssertEqual(StormSide.zone(Grid.p(-3, -3), at: Grid.now, threat: t), .hook)
        XCTAssertEqual(StormSide.zone(Grid.p(1, 2.5), at: Grid.now, threat: t), .core)
        XCTAssertEqual(StormSide.zone(Grid.p(4, 0), at: Grid.now, threat: t), .front)
        XCTAssertNil(StormSide.zone(Grid.p(5, -6), at: Grid.now, threat: t))
        XCTAssertNil(StormSide.zone(Grid.p(-3, 8), at: Grid.now, threat: t))
        // The same place relative to a storm going west is its front left.
        let west = StormThreat(storm: Grid.storm(0, 0, toward: 270, mph: 30), depart: Grid.now)
        XCTAssertNotEqual(StormSide.zone(Grid.p(-3, -3), at: Grid.now, threat: west), .hook)
        XCTAssertEqual(StormSide.zone(Grid.p(3, 3), at: Grid.now, threat: west), .hook)
    }

    func testDrivingIntoTheHookFromBehind() {
        let s = Grid.storm(0, 0, toward: 45, mph: 20)
        // From the south, driving north into its back right side.
        guard case .warnings(let w) = StormSide.check(from: Grid.p(-1, -12), heading: 0, mph: 60, storm: s, now: Grid.now) else { return XCTFail() }
        XCTAssertEqual(w.first?.zone, .hook)
        XCTAssertEqual(StormSide.check(from: Grid.p(10, -12), heading: 180, mph: 60, storm: s, now: Grid.now), .nothingFound)
        guard case .unknown = StormSide.check(from: Grid.p(0, -12), heading: 0, mph: 60, storm: Grid.storm(0, 0, toward: nil, mph: nil), now: Grid.now)
        else { return XCTFail() }
    }

    // MARK: Intercept

    func testInterceptIsAheadOnTheRightWithTimeToSpare() {
        let router = Grid(size: 40).router()
        let s = Grid.storm(-25, 0, toward: 90, mph: 25)
        let p = InterceptPlan.run(from: Grid.p(0, -12), storm: s, router: router, now: Grid.now, fuel: .init(gallons: 5, mpg: 14),
                                  timeZone: TimeZone(identifier: "America/Chicago")!)
        XCTAssertFalse(p.candidates.isEmpty)
        for c in p.candidates {
            let q = Grid.xy(c.route.end)
            XCTAssertEqual(q.y, -6, accuracy: 2.1)
            XCTAssertGreaterThanOrEqual(c.waitMinutes, 10)
            XCTAssertEqual(c.beforeSunset, true)
            XCTAssertGreaterThan(c.waysOut, 0)
            if case .notKnown = c.fuel { XCTFail() }
        }
    }

    func testInterceptNeedsMotionAndSaysWhenItCannotCatchUp() {
        let router = Grid(size: 30).router()
        let none = InterceptPlan.run(from: Grid.p(0, 0), storm: Grid.storm(-10, 0, toward: nil, mph: nil), router: router, now: Grid.now)
        XCTAssertTrue(none.candidates.isEmpty)
        let gone = InterceptPlan.run(from: Grid.p(-28, 0), storm: Grid.storm(20, 0, toward: 90, mph: 70), router: router, now: Grid.now)
        XCTAssertTrue(gone.candidates.isEmpty)
        // After dark.
        let night = Grid.now.addingTimeInterval(6 * 3600)
        var s = Grid.storm(-25, 0, toward: 90, mph: 25)
        s.time = night
        let late = InterceptPlan.run(from: Grid.p(0, -12), storm: s, router: router, now: night, timeZone: TimeZone(identifier: "America/Chicago")!)
        XCTAssertEqual(late.candidates.first?.beforeSunset, false)
        XCTAssertEqual(late.candidates.first?.fuel, .notKnown)
    }
}
