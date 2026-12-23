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

    func testNoWayOutFromTheMiddle() {
        // A mile in front of the middle: nothing leads out without going through the core.
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-1, 0, toward: 90, mph: 30), router: Grid(size: 30).router(), now: Grid.now)
        XCTAssertEqual(c.situation, .inside)
        XCTAssertEqual(c.outcome, .noWayOut)
        XCTAssertTrue(EscapeCheck.shelter.contains("No clear way out was found") && EscapeCheck.shelter.contains("sturdy building"))
    }

    func testInsideTheEdgeSaysSoAndStaysOutOfTheCore() {
        // 4.5 miles left of the path, even with the storm: in its danger area, out of its core.
        let s = Grid.storm(0, -4.5, toward: 90, mph: 20)
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: s, router: Grid(size: 30).router(), now: Grid.now)
        XCTAssertEqual(c.situation, .inside)
        XCTAssertFalse(c.options.isEmpty)
        XCTAssertTrue(c.cautions.contains { $0.contains("danger area now") }, "\(c.cautions)")
        XCTAssertTrue(c.options.allSatisfy { $0.closestMiles >= 3 })
    }

    func testBehindItInTheHookSideLeadsStraightAway() {
        let s = Grid.storm(6, 0, toward: 90, mph: 30)
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: s, router: Grid(size: 30).router(), now: Grid.now)
        XCTAssertEqual(c.situation, .inside, "the storm side check calls this the hook side too")
        XCTAssertEqual(StormSide.zone(Grid.p(0, 0), at: Grid.now, threat: StormThreat(storm: s, depart: Grid.now)), .hook)
        XCTAssertFalse(c.options.isEmpty)
        for o in c.options { XCTAssertGreaterThan(o.route.miles, 0.5); XCTAssertGreaterThanOrEqual(o.closestMiles, 5.7) }
    }

    func testOtherStormsAreAvoidedAndSaid() {
        let router = Grid(size: 30).router(), you = Grid.p(0, 0), s = Grid.storm(-14, 0, toward: 90, mph: 30)
        let alone = EscapeCheck.run(from: you, storm: s, router: router, now: Grid.now)
        XCTAssertTrue(alone.notChecked.contains { $0.contains("other storms") })
        XCTAssertTrue(alone.options.contains { $0.side == .right })
        // Another storm sits where the right side's ways out end.
        var other = Grid.storm(-6, -14, toward: 90, mph: 20)
        other.id = "other"; other.tornado = true
        let both = EscapeCheck.run(from: you, storm: s, others: .init(storms: [s, other], warnings: Grid.now, radar: Grid.now), router: router, now: Grid.now)
        XCTAssertFalse(both.options.isEmpty)
        for o in both.options {
            for t in stride(from: 0, through: o.route.seconds, by: 10) {
                let d = Geo.distanceMiles(o.route.position(at: t), other.positions(at: Grid.now.addingTimeInterval(t))[0])
                XCTAssertGreaterThan(d, 5)
            }
        }
        XCTAssertFalse(both.notChecked.contains { $0.contains("other storms") })
        let old = EscapeCheck.run(from: you, storm: s, others: .init(storms: [s], warnings: Grid.now.addingTimeInterval(-1500), radar: nil), router: router, now: Grid.now)
        XCTAssertTrue(old.notChecked.contains { $0.contains("other storms' warnings: 25 min ago") }, "\(old.notChecked)")
        XCTAssertTrue(old.notChecked.contains { $0.contains("radar storms") })
        // Its warned area isn't a place to end up either.
        var warned = Grid.storm(-6, -26, toward: 90, mph: 20, polygon: GeoShape(ring: [Grid.p(-30, -30), Grid.p(30, -30), Grid.p(30, -6), Grid.p(-30, -6)]))
        warned.id = "warned"; warned.tornado = true
        let c = EscapeCheck.run(from: you, storm: s, others: .init(storms: [warned], warnings: Grid.now, radar: Grid.now), router: router, now: Grid.now)
        XCTAssertTrue(c.options.allSatisfy { !Geo.contains(warned.polygon!, $0.route.end) })
    }

    func testNeverThroughAnotherTornadoWarning() {
        let router = Grid(size: 30).router(), you = Grid.p(0, 0), s = Grid.storm(-14, 0, toward: 90, mph: 30)
        // A warned strip half a mile wide between two roads, all the way across the south, for a storm far off.
        func strip(_ tornado: Bool) -> TrackedStorm {
            var w = Grid.storm(-60, -60, toward: 270, mph: 20, polygon: GeoShape(ring: [Grid.p(-40, -2.7), Grid.p(40, -2.7), Grid.p(40, -2.2), Grid.p(-40, -2.2)]))
            w.id = "strip"; w.tornado = tornado; w.tornadoPossible = !tornado
            return w
        }
        func run(_ o: [TrackedStorm]) -> EscapeCheck { EscapeCheck.run(from: you, storm: s, others: .init(storms: o, warnings: Grid.now, radar: Grid.now), router: router, now: Grid.now) }
        XCTAssertTrue(run([]).options.contains { $0.route.end.lat < you.lat }, "south is a way out without it")
        let c = run([strip(true)])
        XCTAssertFalse(c.options.isEmpty)
        XCTAssertTrue(c.options.allSatisfy { $0.route.end.lat > you.lat - 0.04 }, "\(c.options.map { ($0.route.end.lat - you.lat, $0.route.end.lon - you.lon, $0.route.miles) })")
        // Only "tornado possible" in a severe warning: said, with its right name.
        let soft = run([strip(false)])
        XCTAssertFalse((soft.cautions + soft.options.flatMap(\.route.cautions)).contains { $0.contains("tornado warning") })
        for o in soft.options where o.route.end.lat < you.lat - 0.05 { XCTAssertTrue(o.route.cautions.contains { $0.contains("says a tornado is possible") }) }
        // Strips on every side: nothing left, and it says what's in the way.
        var ring = strip(true)
        ring.polygon = GeoShape(polygons: [[(-40, -2.7), (40, -2.7), (40, -2.2), (-40, -2.2)], [(-40, 2.2), (40, 2.2), (40, 2.7), (-40, 2.7)],
                                           [(2.2, -3), (2.7, -3), (2.7, 3), (2.2, 3)], [(-2.7, -3), (-2.2, -3), (-2.2, 3), (-2.7, 3)]].map { p in .init(outer: p.map { Grid.p($0.0, $0.1) }) })
        let none = run([ring])
        XCTAssertEqual(none.outcome, .noWayOut)
        XCTAssertTrue(none.why.contains { $0.contains("Other storms or their warnings") }, "\(none.why)")
    }

    func testBrokenNumbersCountAsUnknownMotion() {
        let router = Grid(size: 20).router()
        for (d, v) in [(Double.nan, 40.0), (90, .nan), (90, .infinity), (.infinity, 40), (90, 400)] {
            for x in [-10.0, -2] {
                let s = Grid.storm(x, 0, toward: d, mph: v)
                XCTAssertEqual(s.motion, .unknown)
                let c = EscapeCheck.run(from: Grid.p(0, 0), storm: s, router: router, now: Grid.now)
                XCTAssertTrue(c.cautions.contains { $0.contains("motion isn't known") })
                XCTAssertTrue(c.options.allSatisfy { $0.closestMiles >= 3 })
            }
        }
        XCTAssertEqual(RouteWords.miles(.nan), "an unknown distance")
    }

    func testTornadoPossibleIsNotATornadoWarning() throws {
        var a = try XCTUnwrap(Fixtures.warnings().first { $0.event == "Tornado Warning" && $0.motion != nil })
        XCTAssertEqual(TrackedStorm(alert: a)?.tornado, true)
        a.event = "Severe Thunderstorm Warning"
        a.tornadoDetection = .possible
        let s = try XCTUnwrap(TrackedStorm(alert: a))
        XCTAssertFalse(s.tornado)
        XCTAssertTrue(s.tornadoPossible)
    }

    func testSaysWhyThereIsNoWayOut() {
        let router = Grid(size: 30).router()
        func why(_ s: TrackedStorm, _ r: Router? = nil) -> [String] {
            let c = EscapeCheck.run(from: Grid.p(0, 0), storm: s, others: .init(storms: [], warnings: Grid.now, radar: Grid.now), router: r ?? router, now: Grid.now)
            XCTAssertEqual(c.outcome, .noWayOut)
            return c.why
        }
        XCTAssertTrue(why(Grid.storm(-1, 0, toward: 90, mph: 30))[0].contains("storm's core"))
        // Seven miles from the middle, but inside what radar outlines.
        let wide = TrackedStorm.radar(id: "r", title: "Radar storm", outline: [Grid.p(-16, -4), Grid.p(2, -4), Grid.p(2, 4), Grid.p(-16, 4)], time: Grid.now,
                                      towardDegrees: 90, speedMPH: 30, tornado: false)!
        XCTAssertTrue(why(wide)[0].contains("inside a storm's outline"), "\(why(wide))")
        // The only road, straight down the path.
        let line = (-20..<20).map { Grid.Road(a: ($0, 0), b: ($0 + 1, 0), name: "Only Road") }
        let only = Router(network: RoadNetwork([Grid.graph(line)]), now: Grid.now)
        XCTAssertTrue(why(Grid.storm(-14, 0, toward: 90, mph: 45), only)[0].contains("in time"))
        // Every road but that one closed.
        let shut = RoadHazards.Item(id: "x", kind: .closures, effect: .blocks, title: "Closed: everything around",
                                    areas: [GeoPolygon(outer: [Grid.p(-31, 0.4), Grid.p(31, 0.4), Grid.p(31, 31), Grid.p(-31, 31)])])
        let shut2 = RoadHazards.Item(id: "y", kind: .closures, effect: .blocks, title: "Closed: everything around",
                                     areas: [GeoPolygon(outer: [Grid.p(-31, -31), Grid.p(31, -31), Grid.p(31, -0.4), Grid.p(-31, -0.4)])])
        let r = Router(network: router.network, hazards: .init(items: [shut, shut2]), now: Grid.now), w = why(Grid.storm(-14, 0, toward: 90, mph: 45), r)
        XCTAssertTrue(w.contains { $0.contains("Closed or bad roads are in the way: Closed: everything around") }, "\(w)")
        // Old: more room.
        let old = why(Grid.storm(-42, 0, toward: 90, mph: 40, age: 45 * 60))
        XCTAssertTrue(old.contains { $0.contains("old") }, "\(old)")
    }

    func testStayingPutIsMentionedOnlyWhenItMissesYou() {
        let router = Grid(size: 20).router(), far = Grid.storm(-5, 25, toward: 90, mph: 30)
        func run(_ s: TrackedStorm, _ o: [TrackedStorm] = []) -> EscapeCheck {
            EscapeCheck.run(from: Grid.p(0, 0), storm: s, others: .init(storms: o, warnings: Grid.now, radar: Grid.now), router: router, now: Grid.now)
        }
        let text = run(far).staying ?? ""
        XCTAssertTrue(text.contains("may be the better choice") && text.contains("isn't a promise"))
        XCTAssertFalse(text.lowercased().contains("safe"))
        XCTAssertNil(run(Grid.storm(-14, 0, toward: 90, mph: 30)).staying, "in its path")
        XCTAssertNil(run(Grid.storm(-5, 11, toward: 90, mph: 30)).staying, "a near miss")
        XCTAssertNil(run(Grid.storm(-5, 25, toward: 90, mph: 30, age: 20 * 60)).staying, "old position")
        var other = Grid.storm(-14, 0, toward: 90, mph: 30)
        other.id = "other"
        XCTAssertNil(run(far, [other]).staying, "another storm is coming")
    }

    func testAnUpdateIsTheSameStorm() throws {
        let all = try Fixtures.warnings().filter { $0.event == "Tornado Warning" && $0.motion != nil && $0.primaryVTEC != nil }
        let (_, list) = try XCTUnwrap(Dictionary(grouping: all, by: \.eventKey).first { Set($0.value.map(\.id)).count > 1 })
        XCTAssertEqual(Set(list.compactMap { TrackedStorm(alert: $0)?.id }).count, 1)
    }

    func testPositionFix() {
        let now = Grid.now
        func fix(_ age: Double, _ mph: Double?, _ meters: Double = 10) -> PositionFix { PositionFix(point: Grid.p(0, 0), time: now.addingTimeInterval(-age), accuracyMeters: meters, speedMPH: mph)! }
        XCTAssertNil(PositionFix(point: Grid.p(0, 0), time: now, accuracyMeters: -1))
        XCTAssertNil(fix(20, 60).problem(now: now))
        XCTAssertNotNil(fix(90, 60).problem(now: now))
        XCTAssertNotNil(fix(90, nil).problem(now: now), "speed not known: it may be moving")
        XCTAssertNil(fix(300, 0).problem(now: now))
        XCTAssertTrue(fix(300, 0).notes(now: now).contains { $0.contains("5 min ago") })
        XCTAssertNotNil(fix(3600, 0).problem(now: now))
        XCTAssertNotNil(fix(5, 60, 1500).problem(now: now))
        XCTAssertEqual(fix(5, 60).notes(now: now), [])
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
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-7, 0, toward: nil, mph: nil), router: Grid(size: 30).router(), now: Grid.now)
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
        XCTAssertEqual(StormSide.zone(Grid.p(1, 4.5), at: Grid.now, threat: t), .core)
        XCTAssertEqual(StormSide.zone(Grid.p(6, 0), at: Grid.now, threat: StormThreat(storm: Grid.storm(0, 0, toward: 90, mph: 40), depart: Grid.now)), .front)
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
