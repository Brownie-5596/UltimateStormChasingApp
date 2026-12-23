import XCTest
import StormRadioCore
import ChaseKit
import MapCore
@testable import MapToolsCore
import HazardsCore
@testable import CoreCheckCore

/// 3 PM in Omaha.
private let now = Grid.now

/// A quiet, fully known storm: a square 4 miles across, going `toward` at `mph`.
private func storm(_ x: Double = 0, _ y: Double = 0, toward: Double? = 90, mph: Double? = 25, age: TimeInterval = 60, id: String = "1", half: Double = 2) -> CoreStorm {
    var c = CoreStorm(id: id, time: now.addingTimeInterval(-age), center: Grid.p(x, y),
                      outline: [Grid.p(x - half, y - half), Grid.p(x + half, y - half), Grid.p(x + half, y + half), Grid.p(x - half, y + half)], towardDegrees: toward, speedMPH: mph)
    c.probHail = 1; c.probTor = 0; c.probWind = 1; c.mesh = 0.2; c.echoTop50 = 5; c.top50AboveFreezing = 1; c.vil = 10; c.maxDBZ = 52
    c.lowShear = 0.002; c.lowShear98 = 0.001; c.beamKft = 3; c.pwat = 1.2
    return c
}

private func trend(_ c: CoreStorm, hail: Double = 0, top: Double = 0) -> CoreTrend? {
    CoreTrend([3.0, 2, 1, 0].map { k in
        var o = c
        o.time = c.time.addingTimeInterval(-300 * k)
        o.mesh = c.mesh.map { $0 - hail * k / 3 }
        o.echoTop50 = c.echoTop50.map { $0 - top * k / 3 }
        return o
    })
}

/// Everything checked and nothing wrong: the only kind of core that can be "Lower risk".
private func situation(_ c: CoreStorm = storm(), change: (inout CoreSituation) -> Void = { _ in }) -> CoreSituation {
    var s = CoreSituation(storm: c, trend: trend(c), now: now, warnings: [], warningsAsOf: now, reports: [], reportsAsOf: now, drive: ReplayTests.easyRoad)
    change(&s)
    return s
}

private func check(_ c: CoreStorm = storm(), change: (inout CoreSituation) -> Void = { _ in }) -> CoreVerdict { CoreVerdict.check(situation(c, change: change)) }

private func warning(_ event: String, _ x: Double = 0, _ y: Double = 0, change: (inout WeatherAlert) -> Void = { _ in }) -> WeatherAlert {
    var a = WeatherAlert(id: event, event: event)
    a.ends = now.addingTimeInterval(1800)
    a.geometry = GeoShape(ring: [Grid.p(x - 3, y - 3), Grid.p(x + 3, y - 3), Grid.p(x + 3, y + 3), Grid.p(x - 3, y + 3)])
    change(&a)
    return a
}

private func report(_ k: ReportCategory, _ mag: Double?, at p: GeoPoint = Grid.p(-2, 0), minutes: Double = 10) -> StormReport {
    StormReport(id: "r", source: .nwsLSR, category: k, typeText: "", magnitude: mag, unit: k == .hail ? "inch" : "mph", point: p, eventTime: now.addingTimeInterval(-minutes * 60), releasedTime: now)
}

final class FeedTests: XCTestCase {
    func testRealFile() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "probsevere-20260517_230041", withExtension: "json", subdirectory: "Fixtures"))
        let scan = try CoreFeed.parse(Data(contentsOf: url))
        XCTAssertEqual(scan.time, ISO8601DateFormatter().date(from: "2026-05-17T23:00:41Z"))
        XCTAssertEqual(scan.storms.count, 6)
        for c in scan.storms {
            XCTAssertNotNil(c.mesh); XCTAssertNotNil(c.probTor); XCTAssertNotNil(c.lowShear); XCTAssertNotNil(c.echoTop50); XCTAssertNotNil(c.beamKft)
            XCTAssertTrue((36...50).contains(c.center.lat))
        }
        XCTAssertGreaterThan(try XCTUnwrap(scan.storms.first?.probTor), 20)
    }

    func testMissingIsNotZeroAndNoTimeIsRefused() throws {
        func file(_ props: String, time: String = #""validTime":"20260517_230041 UTC","#) -> Data {
            Data(#"{\#(time)"features":[{"properties":{"ID":"7",\#(props)},"geometry":{"coordinates":[[[-96,41],[-95.9,41],[-95.9,41.1],[-96,41]]]}}]}"#.utf8)
        }
        let c = try XCTUnwrap(CoreFeed.parse(file(#""MESH":"N/A","ProbTor":"-999","MOTION_EAST":"10","MOTION_SOUTH":"-10","AVG_BEAM_HGT":"4.57 kft / 1.39 km""#)).storms.first)
        XCTAssertNil(c.mesh); XCTAssertNil(c.probTor); XCTAssertNil(c.vil)
        XCTAssertEqual(try XCTUnwrap(c.towardDegrees), 45, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(c.speedMPH), 31.6, accuracy: 0.1)
        XCTAssertEqual(c.beamKft, 4.57)
        XCTAssertThrowsError(try CoreFeed.parse(file(#""MESH":"1""#, time: ""))) { XCTAssertEqual($0 as? CoreFeed.ReadError, .noTime) }
        XCTAssertThrowsError(try CoreFeed.parse(Data("<html>".utf8)))
    }

    func testListing() {
        let names = stride(from: 0, through: 20, by: 2).map { String(format: "MRMS_PROBSEVERE_20260517_23%02d41.json", $0) }
        let files = CoreFeed.files(inListing: Data(names.map { "<a href=\"\($0)\">\($0)</a>" }.joined().utf8))
        XCTAssertEqual(files.count, 11)
        let want = CoreFeed.wanted(files, have: [])
        XCTAssertEqual(want.count, 4)
        XCTAssertEqual(want.first?.lastPathComponent, names.last)
        XCTAssertEqual(CoreFeed.wanted(files, have: files.map(\.time)), [])
    }

    func testTrendFollowsRenumberedStorm() throws {
        var h = CoreHistory()
        for (k, mesh) in [0.5, 0.75, 1.0, 1.5].enumerated() {
            var c = storm(-6 + Double(k) * 2.08, 0, age: 960 - Double(k) * 300, id: k < 2 ? "a" : "b")
            c.mesh = mesh; c.echoTop50 = 6 + Double(k)
            h.add(CoreScan(time: c.time, storms: [c, storm(15, 15, age: 960 - Double(k) * 300, id: "far")]))
        }
        let t = try XCTUnwrap(h.trend(h.latest!.storms[0]))
        XCTAssertEqual(try XCTUnwrap(t.hail), 1, accuracy: 0.001)
        XCTAssertEqual(t.core, .growing)
        XCTAssertEqual(h.ids(h.latest!.storms[0]), ["b", "a"])
        XCTAssertEqual(h.follow("a")?.id, "b")
        XCTAssertNil(h.follow("gone"))
        // A split: the strong half that covers it, not the first or the nearest in the list.
        func at(_ id: String, _ x: Double, _ age: Double, half: Double = 2) -> CoreStorm { storm(x, 0, mph: 0.5, age: age, id: id, half: half) }
        var split = CoreHistory()
        split.add(CoreScan(time: now.addingTimeInterval(-360), storms: [at("A", 0, 360)]))
        split.add(CoreScan(time: now.addingTimeInterval(-60), storms: [at("weak", 3.2, 60, half: 1), at("strong", 0.3, 60)]))
        XCTAssertEqual(split.follow("A")?.id, "strong")
        // Only a neighbor left: it's gone, and the neighbor doesn't get its past.
        var gone = CoreHistory()
        gone.add(CoreScan(time: now.addingTimeInterval(-360), storms: [at("A", 0, 360)]))
        gone.add(CoreScan(time: now.addingTimeInterval(-60), storms: [at("B", 4.5, 60)]))
        XCTAssertNil(gone.follow("A"))
        XCTAssertEqual(gone.ids(gone.latest!.storms[0]), ["B"])
        // A new storm that covers one that still has its number isn't that one.
        var both = CoreHistory()
        both.add(CoreScan(time: now.addingTimeInterval(-360), storms: [at("A", 0, 360)]))
        both.add(CoreScan(time: now.addingTimeInterval(-60), storms: [at("A", 0, 60, half: 1), at("C", 0, 60)]))
        XCTAssertEqual(both.ids(both.latest!.storms[1]), ["C"])
        XCTAssertNil(CoreTrend([storm()]))
        var tall = storm(age: 960); tall.echoTop50 = 9
        XCTAssertEqual(CoreTrend([tall, storm()])?.core, .collapsing)
    }
}

final class VerdictTests: XCTestCase {
    private func assertOut(_ v: CoreVerdict, _ id: String, line: UInt = #line) {
        XCTAssertEqual(v.level, .stayOut, "\(v.reasons)", line: line)
        XCTAssertTrue(v.reasons.contains { $0.id == id && $0.level == .stayOut }, "\(v.reasons.map(\.id))", line: line)
    }

    func testQuietStormIsLowerAndNeverSafe() {
        let v = check()
        XCTAssertEqual(v.level, .lower, "\(v.reasons)")
        XCTAssertEqual(v.level.title, "Lower risk, not safe")
        for l in [CoreVerdict.Level.lower, .high, .stayOut] { XCTAssertFalse(["safe", "go", "ok"].contains(l.title.lowercased())) }
    }

    /// Hail (inches) at 15, 10, 5 and 0 minutes ago.
    private func hail(_ m: [Double]) -> CoreVerdict {
        var c = storm(); c.mesh = m.last
        return check(c) { $0.trend = CoreTrend(m.enumerated().map { i, v in var o = c; o.mesh = v; o.time = c.time.addingTimeInterval(-Double(m.count - 1 - i) * 300); return o }) }
    }

    func testGrowthThatJustStarted() {
        for m in [[0.6, 0.6, 0.6, 1.1], [0.2, 0.2, 0.2, 0.9], [1.3, 0.7, 1.0, 1.4], [0.6, 0.8, 1.0, 1.2]] { assertOut(hail(m), "hail.growing") }
        XCTAssertGreaterThanOrEqual(hail([0, 0, 0, 0.45]).level, .high)
        XCTAssertEqual(hail([0.2, 0.2, 0.2, 0.2]).level, .lower)
        XCTAssertEqual(hail([1.2, 1, 0.8, 0.6]).level, .high, "shrinking is no reason by itself")
        // Without a look 5 minutes back, growth isn't known.
        var c = storm(); c.time = now.addingTimeInterval(-960)
        XCTAssertEqual(check { $0.trend = CoreTrend([c, storm()]) }.level, .high)
    }

    /// Another storm or its warning on your road counts like the one you tapped.
    func testOtherStormsOnYourRoad() {
        func road(_ change: (inout CoreSituation) -> Void) -> CoreVerdict {
            check { $0.drive!.line = (0...20).map { .init(point: Grid.p(Double($0), 0), miles: Double($0), seconds: Double($0) * 65) }; change(&$0) }
        }
        XCTAssertEqual(road { _ in }.level, .lower)
        func other(_ x: Double, _ f: (inout CoreStorm) -> Void) -> CoreVerdict {
            var o = storm(x, 0, toward: 270, mph: 5, id: "2"); f(&o)
            return road { $0.others = [o]; $0.trends = ["2": trend(o)!] }
        }
        assertOut(other(12) { $0.mesh = 3 }, "next.hail")
        assertOut(other(12) { $0.probWind = 90 }, "next.wind")
        assertOut(other(12) { $0.probTor = 30 }, "next.rotation")
        XCTAssertEqual(other(12) { $0.mesh = 0.8 }.level, .high)
        XCTAssertEqual(other(12) { $0.mesh = nil }.level, .high)
        XCTAssertEqual(other(12) { _ in }.level, .lower)
        XCTAssertEqual(other(40) { $0.mesh = 3 }.level, .lower, "far past your road")
        assertOut(road { $0.warnings = [warning("Severe Thunderstorm Warning", 15, 0) { $0.maxHailInches = 2.5 }] }, "hail.warned.path")
        assertOut(road { $0.warnings = [warning("Flash Flood Warning", 15, 0)] }, "flood")
        assertOut(road { $0.warnings = [warning("Tornado Warning", 15, 7)] }, "tornado.path")
        XCTAssertEqual(road { $0.warnings = [warning("Severe Thunderstorm Warning", 15, 0)] }.level, .high)
        XCTAssertEqual(road { $0.warnings = [warning("Severe Thunderstorm Warning", 15, 15) { $0.maxHailInches = 2.5 }] }.level, .lower)
    }

    func testCloseCallsRaise() {
        var c = storm(); c.lowShear98 = 0.0079
        XCTAssertEqual(check(c).level, .high)
        assertOut(check { $0.gone = true }, "data.gone")
    }

    func testStayOutList() {
        assertOut(check { $0.warnings = [warning("Tornado Warning")] }, "tornado")
        assertOut(check { $0.warnings = [warning("Flash Flood Warning")] }, "flood")
        assertOut(check { $0.warnings = [warning("Severe Thunderstorm Warning") { $0.maxHailInches = 2 }] }, "hail.warned")
        assertOut(check { $0.warnings = [warning("Severe Thunderstorm Warning") { $0.maxWindMPH = 80 }] }, "wind.warned")
        assertOut(check { $0.warnings = [warning("Severe Thunderstorm Warning") { $0.tornadoDetection = .possible }] }, "tornado.possible")
        assertOut(check { $0.warnings = [warning("Severe Thunderstorm Warning") { $0.thunderstormDamage = .destructive }] }, "destructive")
        var c = storm(); c.mesh = 1.75
        assertOut(check(c), "hail")
        c = storm(); c.mesh = 1.2
        assertOut(check(c) { $0.trend = trend(c, hail: 0.7) }, "hail.growing")
        c = storm(); c.probTor = 5
        assertOut(check(c), "rotation")
        c = storm(); c.lowShear = 0.012
        assertOut(check(c), "rotation")
        c = storm(); c.probWind = 80
        assertOut(check(c), "wind")
        assertOut(check(storm(age: 301)), "data.old")
        assertOut(check(storm(age: -600)), "data.old")
        assertOut(check { $0.online = false }, "data.signal")
        assertOut(check { $0.warnings = nil }, "data.warnings")
        assertOut(check { $0.warningsAsOf = now.addingTimeInterval(-400) }, "data.warnings")
        assertOut(check { $0.reports = [report(.hail, 2)] }, "report.hail")
        assertOut(check { $0.reports = [report(.tornado, nil)] }, "report.tornado")
        var next = storm(4, 0, id: "2"); next.probTor = 30
        assertOut(check { $0.others = [next]; $0.drive = nil }, "next.rotation")
    }

    func testRoadList() {
        func road(_ f: @escaping (inout CoreDrive) -> Void) -> CoreVerdict { check { f(&$0.drive!) } }
        assertOut(road { $0.side = .right }, "side")
        assertOut(road { $0.hook = $0.enter }, "side")
        assertOut(road { $0.surfaces = [.paved: 4, .dirt: 0.5] }, "surface")
        assertOut(road { $0.before = nil; $0.after = nil }, "exits")
        assertOut(road { $0.endsInCore = true }, "ends")
        assertOut(road { $0.blockedWhat = "Closed: US 81"; $0.blockedAt = $0.enter }, "closed")
        XCTAssertEqual(road { $0.after = nil }.level, .high)
        XCTAssertEqual(road { $0.surfaces = [.gravel: 3] }.level, .high)
        XCTAssertEqual(road { $0.surfaces = [.paved: 3, .unknown: 1] }.level, .high)
        XCTAssertEqual(road { $0.gaps = ["Not checked: road closures."] }.level, .high, "not checked is never clear")
        XCTAssertEqual(road { $0.side = .unknown }.level, .high)
        XCTAssertEqual(road { $0.meeting = .misses }.level, .high)
        XCTAssertEqual(check { $0.drive = nil }.level, .high)
    }

    func testEveryMissingPieceRaisesIt() {
        let drop: [(inout CoreStorm) -> Void] = [{ $0.probHail = nil }, { $0.probTor = nil }, { $0.probWind = nil }, { $0.mesh = nil }, { $0.echoTop50 = nil },
                                                 { $0.top50AboveFreezing = nil }, { $0.vil = nil }, { $0.lowShear = nil }, { $0.lowShear98 = nil }, { $0.beamKft = 12 }, { $0.beamKft = nil },
                                                 { $0.towardDegrees = nil; $0.speedMPH = nil }]
        for (i, d) in drop.enumerated() {
            var c = storm(); d(&c)
            XCTAssertGreaterThanOrEqual(check(c).level, .high, "missing \(i)")
        }
        XCTAssertEqual(check { $0.trend = nil }.level, .high)
        XCTAssertEqual(check { $0.reports = nil }.level, .high)
        assertOut(check { $0.warnings = [warning("Tornado Warning") { $0.geometry = nil }] }, "tornado.area")
        XCTAssertEqual(check { $0.warnings = [warning("Severe Thunderstorm Warning") { $0.geometry = nil }] }.level, .high)
        XCTAssertEqual(check { $0.warnings = [warning("Tornado Warning") { $0.geometry = nil; $0.ugc = ["NDC035"] }] }.level, .lower, "a North Dakota warning isn't for a storm by Omaha")
        XCTAssertEqual(check { $0.reportsAsOf = nil }.level, .high)
        // And missing data never takes away a "Stay out".
        var c = storm(); c.mesh = 2.5; c.probHail = nil; c.vil = nil
        assertOut(check(c) { $0.trend = nil; $0.reports = nil; $0.drive = nil }, "hail")
    }

    func testNight() {
        let night = now.addingTimeInterval(9 * 3600)
        XCTAssertFalse(CoreVerdict.isDark(now, at: Grid.p(0, 0)))
        XCTAssertTrue(CoreVerdict.isDark(night, at: Grid.p(0, 0)))
        // 8 PM CDT is 1 UTC the next day: still light in June.
        XCTAssertFalse(CoreVerdict.isDark(ISO8601DateFormatter().date(from: "2026-06-21T01:00:00Z")!, at: Grid.p(0, 0)))
        var c = storm(age: -9 * 3600 + 60); c.lowShear = 0.008
        func at(_ c: CoreStorm, _ limits: CoreLimits = CoreCheckSettings.defaults.limits) -> CoreVerdict {
            CoreVerdict.check(situation(c) { $0.now = night; $0.warningsAsOf = night; $0.reportsAsOf = night }, limits: limits)
        }
        assertOut(at(c), "night")
        c.lowShear = 0.001
        XCTAssertEqual(at(c).level, .high)
        assertOut(at(c, CoreCheckSettings(neverAtNight: true).limits), "night")
    }

    func testSettingsOnlyGetStricter() throws {
        let loose = CoreCheckSettings(hailInches: 4, tornadoPercent: 90, windMPH: 200, oldMinutes: 60).limits
        XCTAssertEqual(loose, CoreCheckSettings.defaults.limits)
        XCTAssertEqual(CoreCheckSettings(hailInches: .nan).limits.hail, 1.75)
        let strict = CoreCheckSettings(hailInches: 1, pavedOnly: true).limits
        var c = storm(); c.mesh = 1.1
        XCTAssertEqual(check(c).level, .high)
        assertOut(CoreVerdict.check(situation(c), limits: strict), "hail")
        assertOut(CoreVerdict.check(situation { $0.drive!.surfaces = [.gravel: 1] }, limits: strict), "surface")
    }

    func testReportsFollowTheStorm() {
        // 30 minutes ago the storm (25 mph east) was 12.5 miles west.
        let c = storm()
        XCTAssertEqual(CoreVerdict.reports([report(.hail, 1, at: Grid.p(-12, 0), minutes: 30)], on: c, now: now).first?.text, "1 in hail reported 30 min ago")
        XCTAssertTrue(CoreVerdict.reports([report(.hail, 1, at: Grid.p(0, 0), minutes: 30)], on: c, now: now).isEmpty)
        XCTAssertTrue(CoreVerdict.reports([report(.hail, 1, minutes: 60)], on: c, now: now).isEmpty)
    }

    func testCard() {
        var c = storm(); c.mesh = 1; c.echoTop50 = 9; c.top50AboveFreezing = 4.5
        let s = CoreCard.sections(situation(c))
        XCTAssertEqual(s.count, 5)
        XCTAssertEqual(s[0].lines[0], "Largest hail (radar estimate): about 1 in, could be 2 in.")
        XCTAssertTrue(s[1].lines[0].contains("29,500 ft above sea level, 15,000 ft above the freezing level"), s[1].lines[0])
        XCTAssertEqual(CoreCard.rain(53), 4.09, accuracy: 0.05)
        let blank = CoreStorm(id: "x", time: now, center: Grid.p(0, 0), outline: c.outline)
        let empty = CoreCard.sections(CoreSituation(storm: blank, now: now))
        XCTAssertFalse(empty.flatMap(\.lines).contains { $0.contains("0%") || $0.contains("0 in") })
        XCTAssertEqual(CoreVerdict.check(CoreSituation(storm: blank, now: now)).level, .stayOut)
    }
}

final class DriveTests: XCTestCase {
    private func drive(_ g: Grid = Grid(), from: (Double, Double) = (-8, 0.0), heading: Double = 90, storm c: CoreStorm, hazards: RoadHazards = .unknown) throws -> CoreDrive {
        let net = RoadNetwork([g.graph()])
        return try CoreDrive.check(from: Grid.p(from.0, from.1), heading: heading, storm: c, network: net,
                                   conditions: RoadConditions(network: net, rules: RoadRules(), hazards: hazards, now: now), now: now)
    }

    func testMeetsStormHeadOn() throws {
        // Driving east at 55; the storm comes west at 25 from 8 miles east. Its edge starts 14 miles away.
        let d = try drive(from: (-8.5, 0), storm: storm(8, 0, toward: 270))
        XCTAssertEqual(d.meeting, .ahead)
        XCTAssertEqual(d.side, .front)
        let e = try XCTUnwrap(d.enter)
        XCTAssertEqual(e.miles, 9, accuracy: 1.5)
        // About 5 to 6 miles of core at 40 + 25 mph.
        XCTAssertEqual(try XCTUnwrap(d.minutesInside), 5.5, accuracy: 1.5)
        XCTAssertEqual(d.surfaces.keys.map { $0 }, [.paved])
        let b = try XCTUnwrap(d.before), a = try XCTUnwrap(d.after), l = try XCTUnwrap(d.leave)
        XCTAssertFalse(b.behind)
        XCTAssertLessThan(b.at.miles, e.miles)
        XCTAssertGreaterThan(a.at.miles, l.miles)
        XCTAssertTrue(a.text.contains("Avenue"), a.text)
        XCTAssertFalse(d.gaps.isEmpty, "nothing was checked, so it must say so")
    }

    func testSides() throws {
        // Storm going north, road going west into its right (east) side.
        let right = try drive(from: (10, 0), heading: 270, storm: storm(0, 0, toward: 0, mph: 15))
        XCTAssertEqual(right.side, .right)
        XCTAssertEqual(try drive(from: (-10, 0), storm: storm(0, 0, toward: 0, mph: 10)).side, .left)
        XCTAssertEqual(try drive(from: (-10, 0), storm: storm(0, 0, toward: 90, mph: 10)).side, .behind)
        XCTAssertEqual(try drive(from: (-10, 0), storm: storm(0, 0, toward: nil, mph: nil)).side, .unknown)
    }

    /// The storm crosses your road ahead: exits on its hook side, or into another storm, aren't ways out.
    func testExitsStayClear() throws {
        let c = storm(4, 2.8, toward: 270, mph: 10, half: 3), net = RoadNetwork([Grid().graph()])
        let cond = RoadConditions(network: net, rules: RoadRules(), hazards: .unknown, now: now)
        func go(_ o: [CoreStorm]) throws -> CoreDrive { try CoreDrive.check(from: Grid.p(-8.5, 0), heading: 90, storm: c, others: o, network: net, conditions: cond, now: now) }
        let alone = try go([])
        let a = try XCTUnwrap(alone.after), b = try XCTUnwrap(alone.before)
        for e in [a, b] {
            for m in stride(from: 0.0, through: 5, by: 0.25) {
                let q = Geo.destination(from: e.at.point, bearingDegrees: e.heading, miles: m), t = now.addingTimeInterval(e.at.seconds + m / 45 * 3600)
                XCTAssertGreaterThan(c.miles(to: q, at: t), 0.3)
                XCTAssertNotEqual(StormSide.zone(q, at: t, threat: StormThreat(storm: c.tracked, depart: now)), .hook)
            }
        }
        // A big storm over every road past the core.
        var big = storm(18, 0, toward: 270, mph: 10, id: "2", half: 8); big.mesh = 2
        XCTAssertNil(try go([big]).after)
        // A harmless shower there doesn't count.
        XCTAssertNotNil(try go([storm(18, 0, toward: 270, mph: 10, id: "2", half: 8)]).after)
    }

    func testInsideAndMisses() throws {
        // On its left side: turning around leads out behind it. Straight behind it is its hook side, no way out.
        let i = try drive(from: (0.5, 1), storm: storm(0, -0.7))
        XCTAssertEqual(i.meeting, .inside)
        XCTAssertNotNil(i.leave)
        XCTAssertTrue(try XCTUnwrap(i.before).behind)
        XCTAssertNil(try drive(from: (0.5, 0), storm: storm(0, 0)).before)
        XCTAssertEqual(try drive(from: (0.5, 10), heading: 270, storm: storm(0, -8, toward: 180)).meeting, .misses)
    }

    func testDirtAndDeadEnds() throws {
        var g = Grid()
        g.edit = { r in var r = r; if r.a.1 == 0, r.b.1 == 0, (3...4).contains(r.a.0) { r.surface = .dirt }; return r }
        let c = storm(4, 0, toward: 270, mph: 10)
        XCTAssertGreaterThan(try drive(g, from: (-8.5, 0), storm: c).surfaces[.dirt] ?? 0, 1)
        // The road stops inside.
        g.edit = { r in r.a.1 == 0 && r.b.1 == 0 && r.a.0 >= 3 ? nil : (r.a.0 == 3 && r.b.0 == 3 && abs(r.a.1) < 1) ? nil : r }
        let e = try drive(g, from: (-8.5, 0), storm: c)
        XCTAssertTrue(e.endsInCore || e.leave == nil, "\(e)")
        // It stops long before: it says so.
        g.edit = { r in r.a.1 == 0 && r.b.1 == 0 && r.a.0 >= -6 ? nil : r }
        let s = try drive(g, from: (-8.5, 0), storm: storm(8, 0, toward: 90))
        XCTAssertEqual(s.meeting, .misses)
        XCTAssertNotNil(s.stopsAt)
    }

    // MARK: Road reports

    private let allChecked = Dictionary(uniqueKeysWithValues: RoadHazards.Kind.allCases.map { ($0, RoadHazards.Check.current(asOf: now)) })
    /// Going west with the road through its left (south) edge. Through the middle would come out by the hook side.
    private let calm = storm(4, 2.8, toward: 270, mph: 10, half: 3)

    private func level(_ h: RoadHazards) throws -> CoreVerdict {
        let d = try drive(from: (-8.5, 0), storm: calm, hazards: h)
        return CoreVerdict.check(situation(calm) { $0.drive = d })
    }

    /// The whole way from reports to verdict: only "all checked, current and clear" can be lower risk.
    func testNotCheckedNeverLowers() throws {
        XCTAssertNotNil(try drive(from: (-8.5, 0), storm: storm(4, 0, toward: 270, mph: 10)).hook)
        let clear = try level(RoadHazards(checks: allChecked))
        XCTAssertEqual(clear.level, .lower, "\(clear.reasons)")
        XCTAssertEqual(try level(.unknown).level, .high)
        XCTAssertEqual(try level(.tooSlow).level, .high)
        let bad: [RoadHazards.Check] = [.notChecked(why: "no signal"), .old(asOf: now.addingTimeInterval(-7200)), .partial(asOf: now, missing: "Iowa")]
        // April: ice counts. Mud doesn't on a paved road.
        for k in [RoadHazards.Kind.closures, .flooding, .winter] {
            for b in bad {
                var c = allChecked
                c[k] = b
                XCTAssertEqual(try level(RoadHazards(checks: c)).level, .high, "\(k) \(b)")
            }
            var none = allChecked
            none[k] = nil
            XCTAssertEqual(try level(RoadHazards(checks: none)).level, .high, "\(k) missing")
        }
        // A second source that says "checked" doesn't hide the first one's "not checked".
        XCTAssertEqual(try level(RoadHazards.tooSlow.merged(with: RoadHazards(checks: allChecked))).level, .high)
    }

    func testReportsRaise() throws {
        func item(_ e: RoadHazards.Item.Effect, _ line: [GeoPoint], road: RoadHazards.Road? = nil) -> RoadHazards {
            RoadHazards(checks: allChecked, items: [.init(id: "x", kind: .closures, effect: e, title: "Test report", lines: [line], road: road)])
        }
        let on = [Grid.p(-3, 0), Grid.p(2, 0)], far = [Grid.p(-3, 15), Grid.p(2, 15)]
        let closed = try level(item(.blocks, on))
        XCTAssertEqual(closed.level, .stayOut)
        XCTAssertTrue(closed.reasons.contains { $0.id == "closed" }, "\(closed.reasons)")
        for e in [RoadHazards.Item.Effect.slows(3), .mention] {
            let v = try level(item(e, on))
            XCTAssertEqual(v.level, .high)
            XCTAssertTrue(v.reasons.contains { $0.text.contains("Test report") }, "\(v.reasons)")
            XCTAssertEqual(try level(item(e, far)).level, .lower)
        }
        // A closed highway that isn't on any road here: it could be this one.
        let lost = item(.blocks, [Grid.p(-3.5, 0.5), Grid.p(-3.5, 0.52)], road: .init(key: "US999"))
        let net = RoadNetwork([Grid().graph()])
        XCTAssertEqual(RoadConditions(network: net, rules: RoadRules(), hazards: lost, now: now).unplaced.count, 1)
        let v = try level(lost)
        XCTAssertEqual(v.level, .high)
        XCTAssertTrue(v.reasons.contains { $0.kind == .data && $0.text.contains("Test report") }, "\(v.reasons)")
    }

    /// "Water over the road here", marked by you: never on a way out, never a way through, and never "Lower risk".
    func testYourOwnWaterMarks() throws {
        func marks(_ p: [(Double, Double)], _ k: HazardMark.Kind = .flooded) -> RoadHazards {
            MarkedRoads.hazards(p.map { HazardMark(kind: k, point: Grid.p($0.0, $0.1), at: now.addingTimeInterval(-3600)) }, near: Grid.p(0, 0), miles: 90, now: now)
        }
        // On the road through, and ahead on the road piece you're on.
        for x in [-3.5, -8.2] {
            let v = try level(RoadHazards(checks: allChecked).merged(with: marks([(x, 0)])))
            XCTAssertEqual(v.level, .stayOut)
            XCTAssertTrue(v.reasons.contains { $0.id == "closed" && $0.text.contains("Water you marked 1 hr") }, "\(v.reasons)")
        }
        // Behind you it doesn't close the way ahead. A mark somewhere else checks nothing: flooded roads stay "not checked".
        XCTAssertNil(try drive(from: (-8.5, 0), storm: calm, hazards: marks([(-8.9, 0)])).blocked)
        var noFloods = allChecked
        noFloods[.flooding] = nil
        for k in HazardMark.Kind.allCases {
            let v = try level(RoadHazards(checks: noFloods).merged(with: marks([(-3.5, 12)], k)))
            XCTAssertEqual(v.level, .high)
            XCTAssertTrue(v.reasons.contains { $0.text.hasPrefix("Not checked: flooded roads") }, "\(v.reasons)")
            XCTAssertEqual(try level(marks([(-3.5, 12)], k)).level, .high)
        }
        // Ways out: not onto a road that runs into it, also a mile or two on.
        let after = try XCTUnwrap(try drive(from: (-8.5, 0), storm: calm).after), e = Grid.xy(after.at.point), way = after.heading * .pi / 180
        for d in [0.5, 2.5] {
            let w = try drive(from: (-8.5, 0), storm: calm, hazards: marks([(e.x + sin(way) * d, e.y + cos(way) * d)]))
            XCTAssertFalse(w.after?.at.point == after.at.point && w.after?.heading == after.heading, "\(d)")
        }
        // Behind you: not back through it.
        XCTAssertTrue(try XCTUnwrap(drive(from: (0.5, 1), storm: storm(0, -0.7)).before).behind)
        XCTAssertNil(try drive(from: (0.5, 1), storm: storm(0, -0.7), hazards: marks([(0.2, 1)])).before)
    }

    func testNoRoads() {
        XCTAssertThrowsError(try drive(from: (300, 300), storm: storm())) { XCTAssertEqual($0 as? CoreDrive.Failure, .noRoads) }
        XCTAssertThrowsError(try drive(from: (0.5, 0.5), storm: storm()))
    }

    /// Times on real state files. Runs only where ROUTING_FILES lists some ("a.json:b.json"), so not in CI.
    func testRealRoads() throws {
        guard let list = ProcessInfo.processInfo.environment["ROUTING_FILES"] else { throw XCTSkip("no state files here") }
        let net = RoadNetwork(try list.split(separator: ":").map { try RoadGraph(file: Data(contentsOf: URL(fileURLWithPath: String($0)))) })
        let cond = RoadConditions(network: net, rules: RoadRules(), hazards: .unknown, now: now)
        // On highways outside towns, with a storm 12 miles ahead coming the other way.
        for (name, p, h) in [("I-80 east of Atlantic IA", GeoPoint(lat: 41.4965, lon: -94.9), 90.0), ("US 30 west of Ames", GeoPoint(lat: 42.0080, lon: -93.75), 270.0),
                             ("US 6 near Atlantic", GeoPoint(lat: 41.404, lon: -95.05), 90.0)] {
            guard let s = net.snap(p, meters: 1500, heading: h) else { print("REAL \(name): no road"); continue }
            let line = net.line(edge: s.edge), q = line[line.count / 2]
            let m = Geo.destination(from: q, bearingDegrees: h, miles: 12)
            var c = storm(toward: h + 180 >= 360 ? h - 180 : h + 180)
            c.center = m
            c.outline = [0, 90, 180, 270].map { Geo.destination(from: m, bearingDegrees: $0, miles: 3) }
            let t = Date()
            do {
                let d = try CoreDrive.check(from: q, heading: h, storm: c, network: net, conditions: cond, now: now)
                print("REAL \(name): \(Int(Date().timeIntervalSince(t) * 1000)) ms"); CoreCard.sections(situation(c) { $0.drive = d }).last!.lines.forEach { print("REAL   \($0)") }
            } catch { print("REAL \(name): \(error)") }
        }
    }
}

final class WatchTests: XCTestCase {
    private let bad = CoreVerdict(reasons: [.init(id: "tornado", level: .stayOut, kind: .storm, text: "Tornado warning on this storm.", spoken: "it has a tornado warning")])
    private let old = CoreVerdict(reasons: [.init(id: "data.old", level: .stayOut, kind: .data, text: "Old.", spoken: "the radar data is too old to trust")])
    private let high = CoreVerdict(reasons: [.init(id: "hail", level: .high, kind: .storm, text: "Hail.", spoken: "hail")])

    private let dirt = CoreVerdict(reasons: [.init(id: "surface", level: .stayOut, kind: .road, text: "Dirt.", spoken: "the road through it is dirt")])

    private func say(_ w: inout CoreWatch, _ v: CoreVerdict, _ place: CoreWatch.Place = .near, ids: [String] = ["1"], opened: Bool = false) -> [String] {
        w.update(ids: ids, verdict: v, place: place, opened: opened, now: now)
    }

    func testSaysEachDangerOnce() {
        var w = CoreWatch()
        XCTAssertEqual(say(&w, high), [])
        XCTAssertEqual(say(&w, bad), ["tornado"])
        XCTAssertEqual(say(&w, bad, .inside, opened: true), [])
        XCTAssertEqual(say(&w, high), [])
        XCTAssertEqual(say(&w, bad), [])
        XCTAssertEqual(say(&w, bad, .inside, ids: ["2", "1"]), [], "a new number isn't a new storm")
        XCTAssertEqual(say(&w, bad, .inside, ids: ["3"]), ["tornado"], "another storm is")
    }

    func testNewDangerIsSaidWhateverWasSaidBefore() {
        // No signal first, then a tornado, with no card open.
        var w = CoreWatch()
        XCTAssertEqual(say(&w, high), [])
        XCTAssertEqual(say(&w, old), ["data.old"])
        XCTAssertEqual(say(&w, bad), ["tornado"])
        XCTAssertEqual(say(&w, old), [], "missing data doesn't repeat")
        // First seen without signal.
        w = CoreWatch()
        XCTAssertEqual(say(&w, old), [])
        XCTAssertEqual(say(&w, bad), ["tornado"])
        // A dirt road doesn't use up the tornado.
        w = CoreWatch()
        XCTAssertEqual(say(&w, dirt), ["surface"])
        XCTAssertEqual(say(&w, CoreVerdict(reasons: dirt.reasons + bad.reasons)), ["tornado"])
        // Already "Stay out" when first seen.
        w = CoreWatch()
        XCTAssertEqual(say(&w, bad), ["tornado"])
    }

    func testFarThenNear() {
        var w = CoreWatch()
        XCTAssertEqual(say(&w, bad, .far), [])
        XCTAssertEqual(say(&w, bad), ["tornado"])
        XCTAssertEqual(CoreWatch.Place(milesFromCore: 0, drive: nil), .inside)
        XCTAssertEqual(CoreWatch.Place(milesFromCore: 12, drive: nil), .far)
    }

    func testSpeedNotKnownIsNeverParked() {
        func fix(_ age: Double, _ mph: Double?, _ x: Double = 0, m: Double = 20) -> PositionFix { PositionFix(point: Grid.p(x, 0), time: now.addingTimeInterval(-age), accuracyMeters: m, speedMPH: mph)! }
        XCTAssertEqual(CoreMotion.state([], now: now), .unknown)
        XCTAssertEqual(CoreMotion.state([fix(5, nil)], now: now), .unknown)
        XCTAssertEqual(CoreMotion.state([fix(5, 60)], now: now), .moving)
        XCTAssertEqual(CoreMotion.state([fix(5, 0)], now: now), .parked)
        XCTAssertEqual(CoreMotion.state([fix(100, 0)], now: now), .unknown, "you may have driven off since")
        XCTAssertEqual(CoreMotion.state([fix(90, 60)], now: now), .unknown)
        XCTAssertEqual(CoreMotion.state([fix(200, nil), fix(100, nil), fix(5, nil)], now: now), .parked, "measured in the same place for 3 minutes")
        XCTAssertEqual(CoreMotion.state([fix(200, nil, -3), fix(100, nil, -1.5), fix(5, nil)], now: now), .moving)
        XCTAssertEqual(CoreMotion.state([fix(200, nil, m: 2000), fix(100, nil, m: 2000), fix(5, nil, m: 2000)], now: now), .unknown)
    }

    func testPositionSaysWhatIsWrong() {
        func fix(_ age: Double, _ mph: Double?, m: Double = 20) -> PositionFix { PositionFix(point: Grid.p(0, 0), time: now.addingTimeInterval(-age), accuracyMeters: m, speedMPH: mph)! }
        XCTAssertEqual(CorePosition.of(nil, now: now), .missing)
        XCTAssertEqual(CorePosition.of(fix(50, 60), now: now), .good)
        XCTAssertEqual(CorePosition.of(fix(70, nil), now: now), .old(70))
        XCTAssertEqual(CorePosition.of(fix(80, 0), now: now), .good)
        XCTAssertEqual(CorePosition.of(fix(100, 0), now: now), .old(100), "one stop doesn't count for 5 minutes")
        let rough = CorePosition.of(fix(5, nil, m: 1609.344), now: now)
        XCTAssertEqual(rough, .rough(1))
        let t = CoreWatch.spoken(bad, place: .near, miles: 4, bearing: 270, escape: nil, position: rough)
        XCTAssertTrue(t.contains("only good to within about 1 mile") && !t.contains("old") && !t.contains("ago"), t)
        XCTAssertFalse(rough.problem!.contains("old"))
        print("SPOKEN \(t)")
        var l = CoreLostPosition()
        XCTAssertEqual([100, 901, 1000, 5, 2000].map { l.say(age: $0, storms: true) }, [false, true, false, false, true])
        l = CoreLostPosition()
        XCTAssertFalse(l.say(age: nil, storms: false))
        XCTAssertTrue(l.say(age: nil, storms: true))
        XCTAssertFalse(l.say(age: nil, storms: true))
    }

    func testWhichStormHasWhat() {
        func r(_ id: String, _ s: String) -> CoreVerdict.Reason { .init(id: id, level: .stayOut, kind: .storm, text: "", spoken: s) }
        let n = CoreVerdict.named
        let by = "another storm by your road"
        XCTAssertEqual(n("it has a tornado warning", by), "another storm by your road has a tornado warning")
        XCTAssertEqual(n("its hail is growing quickly", by), "the hail in another storm by your road is growing quickly")
        XCTAssertEqual(n("its warning says destructive", by), "the warning on another storm by your road says destructive")
        XCTAssertEqual(n("radar estimates 2 inch hail", by), "radar estimates 2 inch hail in another storm by your road")
        XCTAssertEqual(n("a funnel cloud was reported with it", by), "a funnel cloud was reported with another storm by your road")
        XCTAssertEqual(n("flash flooding was reported", by), "flash flooding was reported with another storm by your road")
        let v = CoreVerdict(reasons: [r("tornado", "it has a tornado warning"), r("next.hail.growing", n("its hail is growing quickly", by))])
        let t = CoreWatch.spoken(v, new: ["next.hail.growing"], place: .near, miles: 4, bearing: 270, escape: nil, short: true)
        XCTAssertTrue(t.contains("This storm has a tornado warning. The hail in another storm by your road is growing quickly"), t)
        XCTAssertFalse(t.contains("way out"))
        print("SPOKEN \(t)")
    }

    func testCutOffCountsAsNewAgain() {
        var w = CoreWatch()
        XCTAssertEqual(say(&w, bad), ["tornado"])
        w.notSaid(ids: ["1"], reasons: ["tornado"], from: now.addingTimeInterval(600))
        XCTAssertEqual(say(&w, bad), [])
        w.notSaid(ids: ["1"], reasons: ["tornado"], from: now.addingTimeInterval(-1))
        XCTAssertEqual(say(&w, bad), ["tornado"])
        XCTAssertEqual(say(&w, bad), [])
    }

    func testWords() throws {
        let c = storm(0, 0, mph: 20)
        let esc = EscapeCheck.run(from: Grid.p(6, 0), heading: 270, storm: c.tracked, router: Grid().router(), now: now)
        let t = CoreWatch.spoken(bad, place: .near, miles: 4, bearing: 270, escape: esc)
        XCTAssertTrue(t.hasPrefix("Core check. Stay out of the storm"), t)
        XCTAssertTrue(t.contains("It has a tornado warning"), t)
        XCTAssertTrue(t.contains("way out"), t)
        XCTAssertFalse(t.contains("mi "), t)
        print("SPOKEN \(t)")
        // What's new comes first, and an old position gives no directions.
        let both = CoreVerdict(reasons: bad.reasons + dirt.reasons)
        XCTAssertTrue(CoreWatch.spoken(both, new: ["surface"], place: .near, miles: 4, bearing: 270, escape: esc).contains("The road through it is dirt and it has a tornado warning"))
        let past = CoreWatch.spoken(bad, place: .near, miles: 4, bearing: 270, escape: esc, position: .old(240))
        XCTAssertTrue(past.contains("of where you were 4 minutes ago") && past.contains("too old to give a way out"), past)
        print("SPOKEN \(past)")
        print("SPOKEN \(CoreWatch.spoken(old, place: .inside, miles: 0, bearing: 0, escape: nil))")
        XCTAssertEqual(CoreWatch.roadName("US 81 / ND 5"), "U S 81")
        XCTAssertEqual(CoreWatch.roadName("I 29"), "Interstate 29")
        XCTAssertEqual(CoreWatch.roadName("gravel road"), "the gravel road")
    }
}

final class SampleTests: XCTestCase {
    func testCompareAndSummary() throws {
        var c = storm(); c.mesh = 1.5
        var s = CoreSample(time: now, point: Grid.p(0, 0), hailInches: 1)
        s.compare(with: [CoreScan(time: now.addingTimeInterval(-3600), storms: [c])])
        XCTAssertFalse(s.radarChecked, "no scan near that time isn't an answer")
        s.compare(with: [CoreScan(time: c.time, storms: [c])])
        XCTAssertEqual(s.radarInches, 1.5)
        var none = CoreSample(time: now, point: Grid.p(15, 15), hailInches: 0)
        none.compare(with: [CoreScan(time: c.time, storms: [c])])
        XCTAssertTrue(none.radarChecked); XCTAssertNil(none.radarInches)
        let low = CoreSample(time: now, point: nil, hailInches: 2.5, radarInches: 1, radarChecked: true)
        let sum = try XCTUnwrap(SampleSummary([s, none, low]))
        XCTAssertEqual([sum.count, sum.ranHigh, sum.ranLow], [2, 1, 1])
        XCTAssertEqual(sum.worstLow, low)
        XCTAssertNil(SampleSummary([none]))
    }

    func testArchive() {
        let s = CoreSample(time: ISO8601DateFormatter().date(from: "2026-05-18T00:02:00Z")!, point: nil, hailInches: 1)
        XCTAssertTrue(s.archiveListings()[0].absoluteString.hasSuffix("prefix=ProbSevere/20260517/MRMS_PROBSEVERE_20260517_235"), "\(s.archiveListings())")
        XCTAssertTrue(s.archiveListings()[1].absoluteString.hasSuffix("20260518_000"))
        let xml = ["20260517/MRMS_PROBSEVERE_20260517_235200.json", "20260518/MRMS_PROBSEVERE_20260518_000200.json"].map { "<Key>ProbSevere/\($0)</Key>" }.joined()
        XCTAssertEqual(s.archiveFiles(listings: [Data(xml.utf8)]).count, 2)
    }

    func testStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let st = SampleStore(root: root), s = CoreSample(time: now, point: Grid.p(0, 0), hailInches: 1, photos: [try XCTUnwrap(SampleStore(root: root).savePhoto(Data([1])))])
        try st.save([s])
        XCTAssertEqual(st.load().samples, [s]); XCTAssertNil(st.load().problem)
        let file = root.appendingPathComponent("samples.json")
        func kept() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("samples-unreadable") }.count }
        // One damaged sample of three: the others stay, it says so, and the original is kept.
        try st.save((1...3).map { CoreSample(id: "\($0)", time: now, point: nil, hailInches: Double($0)) })
        try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\"hailInches\" : 2", with: "\"hailInches\" : \"x\"").write(to: file, atomically: true, encoding: .utf8)
        let two = st.load()
        XCTAssertEqual(two.samples.count, 2)
        XCTAssertTrue(two.problem?.hasPrefix("1 of 3 samples") ?? false, two.problem ?? "nil")
        XCTAssertEqual(try kept(), 1)
        XCTAssertNil(st.load().problem, "said once, then the clean file is used")
        try Data("junk".utf8).write(to: file)
        XCTAssertNotNil(st.load().problem)
        XCTAssertEqual(try kept(), 2)
        // Can't be read at all (a folder stands in for a locked file): it says so, and saving is refused.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        XCTAssertNotNil(st.load().problem)
        XCTAssertThrowsError(try st.save([s]))
    }
}

final class LayerTests: XCTestCase {
    func testLayers() throws {
        let store = CoreStore()
        store.scan = CoreScan(time: storm().time, storms: [storm()])
        let env = MapEnvironment()
        for l in [StormCoresLayer(store: store), EchoTopsLayer()] as [any MapLayerModule] {
            for x in l.sources(in: env) { XCTAssertTrue(x.id.hasPrefix(l.info.id)) }
            for x in l.styleLayers(in: env) { XCTAssertTrue(x.id.hasPrefix(l.info.id)) }
        }
        let card = try XCTUnwrap(StormCoresLayer(store: store).card(id: "1", now: now))
        XCTAssertFalse(card.actions.isEmpty)
        let lim = CoreCheckSettings.defaults.limits
        XCTAssertTrue(String(decoding: StormCoresLayer.geoJSON(store.scan, near: nil, limits: lim, now: now).data, as: UTF8.self).contains("#FF9F0A"))
        XCTAssertFalse(String(decoding: StormCoresLayer.geoJSON(store.scan, near: nil, limits: lim, now: now.addingTimeInterval(1200)).data, as: UTF8.self).contains("Polygon"))
    }
}
