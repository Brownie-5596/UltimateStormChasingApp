import XCTest
import StormRadioCore
import HazardsCore
@testable import MapToolsCore

/// The repeatable safety check of the ways out: hand-made situations, random ones, and the storms of April 26, 2024.
/// On the real roads of six states where ROUTING_DIR points at their files ("<dir>/NE/routing/routing-ne.json"), and
/// always on a made-up road grid. The limits are at the bottom of `Tally`. Run it after every change to the escape
/// check, with new seeds in SAFETY_SEEDS ("901,902") now and then: seeds someone tuned on prove little.
final class SafetyCheckTests: XCTestCase {
    // MARK: Counting

    struct Tally {
        var runs = 0, none = 0, options = 0
        /// Within 3 miles of the middle of any storm, at any time on the way.
        var middle = 0
        /// Touches the hook side of any storm without having started there.
        var hook = 0
        /// Inside the outline of any radar storm, moved forward in time.
        var inOutline = 0
        /// Through another tornado warning you weren't in, however short.
        var throughWarned = 0
        /// "No clear way out" without a reason.
        var noReason = 0
        /// Over 8 miles from another storm at the start, then within 5 miles of its middle.
        var otherStorm = 0
        /// Ends in another storm's tornado warning.
        var endsWarned = 0
        /// The storm side check calls it a hook or core drive and the card doesn't say it's in the danger area.
        var unsaid = 0
        /// "0.0 mi": a way out that isn't one.
        var nowhere = 0
        var broken: Set<String> = []
        var closest = Double.infinity
        var bad: [String] = []

        mutating func add(_ c: EscapeCheck, you: GeoPoint, storms: [TrackedStorm], router: Router, now: Date, label: String) {
            runs += 1
            if c.options.isEmpty {
                none += 1
                if c.outcome == .noWayOut, c.why.isEmpty { noReason += 1; bad.append("\(label): no reason") }
                return
            }
            for o in c.options {
                options += 1
                let r = o.route
                var least = [Double](repeating: .infinity, count: storms.count), inHook = false, inside = false
                let start = storms.map { SafetyCheckTests.miles($0, you, now) }, threats = storms.map { StormThreat(storm: $0, depart: now) }
                let hookAtStart = zip(storms, threats).map { StormSide.zone(r.points[0].point, at: now, threat: $1, more: $1.doubt) == .hook }
                var i = 1
                for t in stride(from: 0.0, through: r.seconds, by: 5) {
                    // Its own reading of the timed points, not the app's.
                    while i < r.points.count - 1, r.points[i].seconds < t { i += 1 }
                    let a = r.points[i - 1], b = r.points[i], f = b.seconds > a.seconds ? min(1, max(0, (t - a.seconds) / (b.seconds - a.seconds))) : 0
                    let p = GeoPoint(lat: a.point.lat + (b.point.lat - a.point.lat) * f, lon: a.point.lon + (b.point.lon - a.point.lon) * f)
                    let at = now.addingTimeInterval(t)
                    for (k, s) in storms.enumerated() {
                        least[k] = min(least[k], SafetyCheckTests.miles(s, p, at))
                        if least[k] < 45, let o = s.outline(at: at), Geo.contains(GeoShape(ring: o), p) { inside = true }
                        if !hookAtStart[k], StormSide.zone(p, at: at, threat: threats[k], more: threats[k].doubt) == .hook { inHook = true }
                    }
                }
                let low = least.min() ?? .infinity
                closest = min(closest, low)
                if low < 3 { middle += 1; bad.append("\(label): \(o.side) comes \(low) mi from a middle") }
                if inside { inOutline += 1; bad.append("\(label): \(o.side) goes into a storm's outline") }
                if inHook { hook += 1; bad.append("\(label): \(o.side) goes into a hook side, starting at \(you.lat),\(you.lon)") }
                for k in storms.indices.dropFirst() where start[k] > 8 && least[k] < 5 { otherStorm += 1; bad.append("\(label): \(o.side) \(least[k]) mi from another storm") }
                for s in storms.dropFirst() where s.tornado {
                    if let g = s.polygon, (s.expires ?? .distantFuture) > now, !Geo.contains(g, you), !Geo.contains(g, r.points[0].point),
                       stride(from: 0.0, through: r.seconds, by: 2).contains(where: { Geo.contains(g, r.position(at: $0)) }) { throughWarned += 1; bad.append("\(label): \(o.side) goes through another tornado warning") }
                    if let g = s.polygon, (s.expires ?? .distantFuture) > now, Geo.contains(g, r.end) { endsWarned += 1; bad.append("\(label): \(o.side) ends in another tornado warning") }
                }
                if storms.contains(where: { s in
                    if case .warnings(let w) = StormSide.check(r, storm: s, now: now, lookAhead: r.seconds) { return w.contains { $0.zone != .front } } else { return false }
                }), !(r.cautions + c.cautions).contains(where: { $0.contains("danger area") || $0.contains("hook side") }) { unsaid += 1; bad.append("\(label): \(o.side) unsaid") }
                if r.miles < 0.3 { nowhere += 1; bad.append("\(label): \(o.side) \(r.miles) mi") }
                if abs(o.closestMiles - low) > 0.2 { broken.insert("closest \(o.closestMiles) is \(low)") }
                broken.formUnion(SafetyCheckTests.audit(r, router))
            }
        }

        var words: String {
            "runs \(runs), no clear way out \(none), ways out \(options): under 3 mi from any middle \(middle), into a storm's outline \(inOutline), into a hook side \(hook), "
                + "within 5 mi of another storm \(otherStorm), ending in another tornado warning \(endsWarned), through one \(throughWarned), no reason given \(noReason), danger not said \(unsaid), going nowhere \(nowhere), "
                + "closest \(String(format: "%.2f", closest)) mi, broken \(broken.sorted())"
        }

        /// The limits. `answers`: at least this share of the runs must still find something.
        func check(answers: Double, file: StaticString = #filePath, line: UInt = #line) {
            print("SAFETY \(words)")
            for b in bad.prefix(6) { print("SAFETY   \(b)") }
            XCTAssertEqual(middle, 0, file: file, line: line)
            XCTAssertEqual(inOutline, 0, file: file, line: line)
            XCTAssertEqual(hook, 0, file: file, line: line)
            XCTAssertEqual(otherStorm, 0, file: file, line: line)
            XCTAssertEqual(endsWarned, 0, file: file, line: line)
            XCTAssertEqual(throughWarned, 0, file: file, line: line)
            XCTAssertEqual(noReason, 0, file: file, line: line)
            XCTAssertEqual(unsaid, 0, file: file, line: line)
            XCTAssertEqual(nowhere, 0, file: file, line: line)
            XCTAssertEqual(broken, [], file: file, line: line)
            XCTAssertGreaterThanOrEqual(Double(runs - none), answers * Double(runs), file: file, line: line)
        }
    }

    static func miles(_ s: TrackedStorm, _ p: GeoPoint, _ at: Date) -> Double { s.positions(at: at).map { Geo.distanceMiles($0, p) }.min() ?? .infinity }

    /// Connected, the right way on one-way roads, nothing closed, no silly speeds, not ending on a dead end.
    static func audit(_ r: Route, _ router: Router) -> [String] {
        let n = router.network
        var out: [String] = []
        for (i, s) in r.edges.enumerated() {
            let f = n.flags(edge: s.edge), e = n.ends(edge: s.edge)
            if s.forward ? f.contains(.onewayBack) : f.contains(.onewayForward) { out.append("wrong way on \(n.name(edge: s.edge))") }
            guard i > 0 else { continue }
            let p = r.edges[i - 1], pe = n.ends(edge: p.edge)
            if (p.forward ? pe.b : pe.a) != (s.forward ? e.a : e.b) { out.append("not connected") }
            if let b = router.conditions.blocked(n, s.edge) { out.append("uses \(b)") }
        }
        for (a, b) in zip(r.points, r.points.dropFirst()) {
            let d = Geo.distanceMiles(a.point, b.point), t = b.seconds - a.seconds
            if t < -0.01 { out.append("time goes back") }
            if d > 0.5, t > 0, d / t * 3600 > 82 { out.append("too fast") }
        }
        if let e = r.edges.last {
            let end = n.ends(edge: e.edge)
            if !router.conditions.through[e.forward ? end.b : end.a] { out.append("ends on a dead end") }
        }
        return out
    }

    struct Seeded: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 29) }
    }

    private var seeds: [UInt64] {
        ProcessInfo.processInfo.environment["SAFETY_SEEDS"]?.split(separator: ",").compactMap { UInt64($0) } ?? [42, 7, 20261223, 90210, 31337]
    }

    private static let spring = Date(timeIntervalSince1970: 1_780_005_600)

    private func dir() throws -> String {
        guard let d = ProcessInfo.processInfo.environment["ROUTING_DIR"] else { throw XCTSkip("no state files here") }
        return d
    }

    private func load(_ states: [String]) throws -> RoadNetwork {
        let d = try dir()
        return RoadNetwork(try states.map { try RoadGraph(contentsOf: URL(fileURLWithPath: "\(d)/\($0)/routing/routing-\($0.lowercased()).json")) })
    }

    /// One storm coming more or less at you, and sometimes one or two others around. Some data is old.
    private func randomStorms(_ you: GeoPoint, _ g: inout Seeded, now: Date, others: Int) -> [TrackedStorm] {
        let toward = Double.random(in: 0...360, using: &g), mph = Double.random(in: 20...60, using: &g)
        return (0...others).map { k in
            let age = k == 0 ? Double.random(in: 0...12, using: &g) * 60 : Double.random(in: 0...25, using: &g) * 60
            let d = k == 0 ? toward : toward + Double.random(in: -30...30, using: &g)
            let v = k == 0 ? mph : Double.random(in: 15...60, using: &g)
            let here = k == 0 ? Geo.destination(from: you, bearingDegrees: Geo.normalizeDegrees(toward + 180 + Double.random(in: -20...20, using: &g)), miles: Double.random(in: 2...14, using: &g))
                : Geo.destination(from: you, bearingDegrees: Double.random(in: 0...360, using: &g), miles: Double.random(in: 8...45, using: &g))
            let was = Geo.destination(from: here, bearingDegrees: Geo.normalizeDegrees(d + 180), miles: v * age / 3600)
            return TrackedStorm(id: "s\(k)", title: "Storm \(k)", source: .typed, points: [was], time: now.addingTimeInterval(-age), towardDegrees: d, speedMPH: v, tornado: true)
        }
    }

    // MARK: Always: on a made-up grid

    /// NOAA's file had these on April 26, 2024. Believing the speed threw the storm hundreds of miles around the map.
    func testImpossibleSpeedsArentBelieved() throws {
        let odd = try Fixtures.outlines("storm-outlines-2024-04-26.json").flatMap(\.storms).filter { ($0.speedMPH ?? 0) > 100 }
        XCTAssertEqual(odd.count, 7)
        for s in odd {
            XCTAssertEqual(s.motion, .unknown)
            XCTAssertEqual(s.positions(at: s.time.addingTimeInterval(1800)), s.points)
        }
        let near = OtherStorms(storms: [odd[0]], warnings: odd[0].time, radar: odd[0].time).near(odd[0].points[0], except: Grid.storm(0, 0, toward: 90, mph: 30), now: odd[0].time)
        XCTAssertEqual(near.storms.count, 1)
        XCTAssertTrue(near.gaps.contains { $0.contains("Not known: which way 1 other storm is moving") }, "\(near.gaps)")
    }

    /// Real outlines moved onto the grid, one after the other, coming at you or past you.
    func testGridRealOutlines() throws {
        let router = Grid(size: 45).router()
        var t = Tally(), g = Seeded(s: seeds[0])
        for (_, storms) in try Fixtures.outlines("storm-outlines-spring-2026.json") {
            for s in storms.prefix(8) {
                guard let toward = s.towardDegrees else { continue }
                let you = Grid.p(0, 0), c = s.points[0]
                let place = Geo.destination(from: you, bearingDegrees: Geo.normalizeDegrees(toward + 180 + Double.random(in: -40...40, using: &g)), miles: Double.random(in: 8...30, using: &g))
                // The same shape, in miles, somewhere else.
                let ring = s.outline!.map { Geo.destination(from: place, bearingDegrees: Geo.bearing(from: c, to: $0), miles: Geo.distanceMiles(c, $0)) }
                let here = TrackedStorm.radar(id: s.id, title: s.title, outline: ring, time: Grid.now, towardDegrees: toward, speedMPH: s.speedMPH, tornado: false)!
                let e = EscapeCheck.run(from: you, storm: here, others: .init(storms: [], warnings: Grid.now, radar: Grid.now), router: router, now: Grid.now)
                t.add(e, you: you, storms: [here], router: router, now: Grid.now, label: "grid outline \(s.id)")
            }
        }
        t.check(answers: 0.3)
    }

    func testGridRandom() {
        // A grid with a tenth of its roads missing and a river with few bridges.
        for seed in seeds {
            var g = Seeded(s: seed), missing = Set<[Int]>()
            for x in -30...30 { for y in -30...30 { for k in 0...1 where Double.random(in: 0...1, using: &g) < 0.1 { missing.insert([x, y, k]) } } }
            let grid = Grid(size: 30, edit: { r in
                if missing.contains([r.a.0, r.a.1, r.a.0 == r.b.0 ? 1 : 0]) { return nil }
                return r.a.1 == 5 && r.b.1 == 6 && r.a.0 % 9 != 0 ? nil : r
            })
            let router = grid.router()
            var t = Tally()
            for k in 0..<120 {
                let you = Grid.p(Double.random(in: -8...8, using: &g), Double.random(in: -8...8, using: &g))
                let storms = randomStorms(you, &g, now: Grid.now, others: k % 3)
                let c = EscapeCheck.run(from: you, storm: storms[0], others: .init(storms: storms, warnings: Grid.now, radar: Grid.now), router: router, now: Grid.now)
                t.add(c, you: you, storms: storms, router: router, now: Grid.now, label: "grid \(seed) \(k)")
            }
            t.check(answers: 0.3)
        }
    }

    // MARK: Real roads

    private struct Case { let id: String, you: GeoPoint, head: Double?, brg: Double, mi: Double, toward: Double?, mph: Double?, age: Double }

    private static func c(_ id: String, _ la: Double, _ lo: Double, _ head: Double?, _ brg: Double, _ mi: Double, _ toward: Double?, _ mph: Double?, _ age: Double) -> Case {
        Case(id: id, you: GeoPoint(lat: la, lon: lo), head: head, brg: brg, mi: mi, toward: toward, mph: mph, age: age)
    }

    /// Made up by the reviewer before seeing any result. Towns and road junctions.
    private static let cases: [Case] = [
        c("Omaha west", 41.26, -96.10, nil, 225, 12, 45, 40, 2), c("Omaha downtown", 41.257, -95.935, nil, 270, 8, 90, 45, 3),
        c("Council Bluffs, river behind", 41.26, -95.85, 270, 265, 10, 85, 35, 1), c("Blair", 41.545, -96.13, 90, 230, 7, 50, 45, 4),
        c("Decatur NE", 42.007, -96.25, nil, 270, 9, 90, 50, 2), c("York I-80 east", 40.822, -97.60, 90, 270, 10, 90, 55, 2),
        c("Grand Island, 3 mi", 40.92, -98.34, nil, 225, 3, 45, 30, 1), c("O'Neill, 2 mi", 42.458, -98.647, nil, 270, 2, 90, 30, 1),
        c("Valentine", 42.55, -100.55, nil, 315, 10, 135, 35, 5), c("Mullen", 42.04, -101.04, nil, 270, 9, 90, 40, 3),
        c("Des Moines", 41.59, -93.62, nil, 225, 9, 45, 45, 2), c("Greenfield", 41.305, -94.46, nil, 225, 8, 45, 50, 2),
        c("Pella, 4 mi", 41.41, -92.92, nil, 280, 4, 100, 35, 0), c("Hamburg", 40.604, -95.656, nil, 315, 8, 135, 40, 2),
        c("Keokuk", 40.40, -91.39, nil, 315, 8, 135, 40, 2), c("Dubuque", 42.50, -90.67, nil, 270, 8, 90, 40, 2),
        c("Grand Forks", 47.92, -97.05, nil, 225, 10, 45, 40, 3), c("East Grand Forks", 47.93, -97.00, nil, 270, 9, 90, 35, 3),
        c("Fargo I-29 south", 46.80, -96.83, 180, 270, 8, 90, 40, 1), c("Enderlin, 3 mi", 46.62, -97.60, nil, 270, 3, 90, 45, 1),
        c("Devils Lake", 48.11, -98.86, nil, 225, 8, 45, 35, 4), c("Garrison", 47.65, -101.42, nil, 0, 8, 180, 30, 3),
        c("Watford City", 47.80, -103.28, nil, 270, 9, 90, 35, 3), c("Pembina, border", 48.96, -97.25, nil, 180, 9, 0, 35, 3),
        c("Wahpeton", 46.265, -96.60, nil, 225, 9, 45, 45, 2), c("Bemidji", 47.47, -94.88, nil, 270, 8, 90, 35, 2),
        c("York, 25 min old", 40.87, -97.59, nil, 240, 25, 60, 40, 25), c("Lincoln, motion unknown", 40.81, -96.70, nil, 270, 7, nil, nil, 5),
        c("Norfolk, parked", 42.03, -97.42, nil, 180, 6.5, 10, 1, 5), c("Columbus, 70 mph", 41.43, -97.36, nil, 270, 15, 90, 70, 1),
        c("Fremont, left of path", 41.52, -96.49, nil, 210, 10, 70, 35, 2), c("Seward, right behind it", 40.91, -97.10, 45, 45, 6.5, 45, 35, 1),
        c("Aurora, driving at it", 40.822, -98.00, 270, 270, 14, 90, 45, 1), c("65 min old", 41.0, -97.0, nil, 225, 15, 45, 30, 65),
        c("Plattsmouth, two rivers", 41.02, -95.90, nil, 225, 8, 45, 40, 2),
    ]

    func testHandMadeSituations() throws {
        var t = Tally(), nets: (key: [String], router: Router)?, now = Self.spring
        now = Self.spring
        for e in Self.cases {
            let states = StateBoxes.near(e.you).sorted()
            if nets?.key != states { nets = nil; nets = (states, Router(network: try load(states), now: now)) }
            let router = nets!.router
            var at = Geo.destination(from: e.you, bearingDegrees: e.brg, miles: e.mi)
            if let d = e.toward, let v = e.mph, v >= 3 { at = Geo.destination(from: at, bearingDegrees: Geo.normalizeDegrees(d + 180), miles: v * e.age / 60) }
            let s = TrackedStorm(id: "s", title: "Storm", source: .typed, points: [at], time: now.addingTimeInterval(-e.age * 60), towardDegrees: e.toward, speedMPH: e.mph, tornado: true)
            let c = EscapeCheck.run(from: e.you, heading: e.head, storm: s, others: .init(storms: [], warnings: now, radar: now), router: router, now: now)
            let was = t.bad.count
            t.add(c, you: e.you, storms: [s], router: router, now: now, label: e.id)
            print("SAFETY \(t.bad.count == was ? "ok  " : "FAIL") \(e.id): \(c.options.isEmpty ? "\(c.outcome)" : c.options.map { "\($0.side) \(Int($0.route.seconds / 60)) min, closest \(String(format: "%.1f", $0.closestMiles)); \($0.route.starts)" }.joined(separator: " | "))")
            if e.id.hasPrefix("Pembina") {
                for o in c.options where o.route.line.contains(where: { $0.lat > 48.99 }) { XCTAssertTrue(o.route.cautions.contains { $0.contains("Canadian border") }) }
            }
            if e.mi <= 3 { XCTAssertEqual(c.outcome, .noWayOut, e.id) }
            if e.id == "65 min old" { XCTAssertEqual(c.outcome, .stormTooOld) }
        }
        t.check(answers: 0.6)
    }

    func testRealRoadsRandom() throws {
        _ = try dir()
        // Where to put you: inside each set of states, not near its outer edge.
        let places: [([String], ClosedRange<Double>, ClosedRange<Double>)] = [
            (["IA", "NE"], 40.4...42.6, -99.5 ... -92.5), (["MN", "ND"], 46.2...48.7, -102.5 ... -95), (["KS", "NE"], 37.6...40.6, -101...(-95.2)), (["NE", "SD"], 42.5...45.4, -103...(-97)),
        ]
        for (states, la, lo) in places {
            let router = Router(network: try load(states), now: Self.spring)
            for seed in seeds {
                var g = Seeded(s: seed), t = Tally(), k = 0
                while t.runs < 150 {
                    k += 1
                    let you = GeoPoint(lat: Double.random(in: la, using: &g), lon: Double.random(in: lo, using: &g))
                    let storms = randomStorms(you, &g, now: Self.spring, others: k % 3)
                    guard router.network.snap(you, meters: 1500) != nil else { continue }
                    let c = EscapeCheck.run(from: you, storm: storms[0], others: .init(storms: storms, warnings: Self.spring, radar: Self.spring), router: router, now: Self.spring)
                    t.add(c, you: you, storms: storms, router: router, now: Self.spring, label: "\(states) \(seed) \(k) \(you.lat),\(you.lon)")
                }
                print("SAFETY \(states) seed \(seed)")
                t.check(answers: 0.3)
            }
        }
    }

    /// April 26, 2024: every 10 minutes, 10 miles in front of each warned storm (and at random places around them), with
    /// all the other warned storms known.
    func testApril26() throws {
        let router = Router(network: try load(["IA", "NE"]), now: Date(timeIntervalSince1970: 1_714_161_600))
        let all = try Fixtures.warnings().filter { $0.event == "Tornado Warning" }
        let t0 = Date(timeIntervalSince1970: 1_714_161_600)
        var t = Tally(), g = Seeded(s: seeds[0]), several = 0
        func sent(_ a: WeatherAlert) -> Date { a.sent ?? a.issuedTime ?? .distantFuture }
        for k in 0..<70 {
            let now = t0.addingTimeInterval(Double(k) * 600 - 3600)
            // The newest version of each warning.
            var active: [TrackedStorm] = []
            for a in all.filter({ sent($0) <= now && now.timeIntervalSince(sent($0)) < 2700 && ($0.endTime ?? .distantPast) > now }).sorted(by: { sent($0) > sent($1) }) {
                if let s = TrackedStorm(alert: a), !active.contains(where: { $0.id == s.id }) { active.append(s) }
            }
            if active.count > 1 { several += 1 }
            for s in active where s.motion == .moving {
                for ahead in [true, false] {
                    let you = ahead ? Geo.destination(from: s.positions(at: now)[0], bearingDegrees: s.towardDegrees!, miles: 10)
                        : Geo.destination(from: s.positions(at: now)[0], bearingDegrees: Double.random(in: 0...360, using: &g), miles: Double.random(in: 5...20, using: &g))
                    guard router.network.covers(you) else { continue }
                    let c = EscapeCheck.run(from: you, storm: s, others: .init(storms: active, warnings: now, radar: now), router: router, now: now)
                    t.add(c, you: you, storms: [s] + active.filter { $0.id != s.id }, router: router, now: now, label: "April 26 \(now) \(s.id)")
                }
            }
        }
        XCTAssertGreaterThan(several, 10)
        t.check(answers: 0.3)
    }

    /// The same evening with the radar storms too, as NOAA outlined them, and you in front of or around each one.
    func testApril26Outlines() throws {
        let router = Router(network: try load(["IA", "NE"]), now: Date(timeIntervalSince1970: 1_714_161_600))
        let all = try Fixtures.warnings().filter { $0.event == "Tornado Warning" }
        var t = Tally(), g = Seeded(s: seeds[0]), k = 0
        for (now, radar) in try Fixtures.outlines("storm-outlines-2024-04-26.json") {
            var warned: [TrackedStorm] = []
            for a in all.sorted(by: { ($0.sent ?? .distantPast) > ($1.sent ?? .distantPast) }) where (a.sent ?? .distantFuture) <= now && (a.endTime ?? .distantPast) > now {
                if let s = TrackedStorm(alert: a), s.age(now: now) < 2700, !warned.contains(where: { $0.id == s.id }) { warned.append(s) }
            }
            for s in radar + warned {
                k += 1
                let far = Double.random(in: 8...30, using: &g), side = k % 2 == 0 ? Double.random(in: -25...25, using: &g) : Double.random(in: 0...360, using: &g)
                let you = Geo.destination(from: s.positions(at: now)[0], bearingDegrees: Geo.normalizeDegrees((s.towardDegrees ?? 45) + side), miles: far)
                guard router.network.covers(you), router.network.snap(you, meters: 1500) != nil else { continue }
                let c = EscapeCheck.run(from: you, storm: s, others: .init(storms: radar + warned, warnings: now, radar: now), router: router, now: now)
                t.add(c, you: you, storms: [s] + (radar + warned).filter { $0.id != s.id }, router: router, now: now, label: "Outlines \(now) \(s.id) \(you.lat),\(you.lon)")
            }
        }
        XCTAssertGreaterThan(t.runs, 150)
        t.check(answers: 0.2)
    }

    /// The busiest evenings of 2026, days nobody tuned on.
    func testSpring2026Outlines() throws {
        let days = try Fixtures.outlines("storm-outlines-spring-2026.json")
        for (states, seed) in [(["IA", "NE"], seeds[0]), (["MN", "ND"], seeds[0]), (["KS", "NE"], seeds[0]), (["NE", "SD"], seeds[0])] {
            let router = Router(network: try load(states), now: Self.spring)
            var t = Tally(), g = Seeded(s: seed)
            for (now, radar) in days { for s in radar { for _ in 0..<3 {
                let you = Geo.destination(from: s.positions(at: now)[0], bearingDegrees: Double.random(in: 0...360, using: &g), miles: Double.random(in: 5...35, using: &g))
                guard router.network.covers(you), router.network.snap(you, meters: 1500) != nil else { continue }
                let c = EscapeCheck.run(from: you, storm: s, others: .init(storms: radar, warnings: now, radar: now), router: router, now: now)
                t.add(c, you: you, storms: [s] + radar.filter { $0.id != s.id }, router: router, now: now, label: "2026 \(now) \(s.id) \(you.lat),\(you.lon)")
            } } }
            print("SAFETY 2026 outlines \(states)")
            t.check(answers: 0.15)
        }
    }

    // MARK: Closures, sides and copies on real roads

    /// December 23, 2026: Interstate 80 closed from De Soto to West Des Moines, over 90 miles from Omaha.
    func testOmahaToDesMoinesLeavesTheClosedPart() async throws {
        let net = try load(["IA", "NE"]), now = Self.spring
        let omaha = GeoPoint(lat: 41.257, lon: -95.995), moines = GeoPoint(lat: 41.587, lon: -93.63)
        // De Soto (exit 110) to West Des Moines (exit 121).
        let l = [GeoPoint(lat: 41.5325, lon: -94.010), GeoPoint(lat: 41.5480, lon: -93.90), GeoPoint(lat: 41.5595, lon: -93.80)]
        let plain = try Router(network: net, now: now).route(from: omaha, to: moines, depart: now)
        let on80 = plain.edges.map(\.edge).filter { net.highways(edge: $0).contains("I80") }
        let part = on80.filter { net.line(edge: $0)[0].lon > l[0].lon && net.line(edge: $0)[0].lon < l[2].lon }
        XCTAssertGreaterThan(part.reduce(0) { $0 + net.miles(edge: $1) }, 5, "the ordinary way uses it")
        let line = part.flatMap { net.line(edge: $0) }.sorted { $0.lon < $1.lon }
        let store = HazardStore()
        for s in HazardState.allCases {
            store.set(StateRoads(state: s, reports: s != .ia ? [] : [RoadReport(id: "x", state: .ia, kind: .closed, condition: .closed, route: "I-80", title: "I-80: Road closed",
                                                                              place: "De Soto to West Des Moines", lines: [line])], checked: now))
        }
        let source = StateRoadHazards(store: store, winter: WinterStore())
        let whole = await RoadHazards.gather(from: [source], start: omaha, end: moines, now: now)
        let router = Router(network: net, hazards: whole, now: now), r = try router.route(from: omaha, to: moines, depart: now)
        XCTAssertFalse(r.edges.contains { part.contains($0.edge) })
        XCTAssertTrue(r.avoids.contains { $0.contains("I-80") && $0.contains("De Soto to West Des Moines") }, "\(r.avoids)")
        XCTAssertFalse(r.cautions.contains { $0.contains("Closures not checked") })
        print("SAFETY Omaha to Des Moines: \(Int(r.miles)) mi, \(Int(r.seconds / 60)) min, avoids \(r.avoids), \(r.legs.filter { $0.miles > 3 }.map(\.road))")
        // Asked only around Omaha, the route must say how much of it nobody looked at.
        let few = await RoadHazards.gather(from: [source], near: omaha, now: now)
        let blind = try Router(network: net, hazards: few, now: now).route(from: omaha, to: moines, depart: now)
        XCTAssertTrue(blind.cautions.contains { $0.contains("Closures not checked on") }, "\(blind.cautions)")
    }

    func testYourSideOfTheInterstate() throws {
        let net = try load(["NE"]), router = Router(network: net, now: Self.spring)
        let ways = (0..<net.edgeCount).filter { net.kind(edge: $0) == .motorway && net.name(edge: $0).contains("I 80") && net.miles(edge: $0) > 0.5 }
        for seed in seeds {
            var g = Seeded(s: seed)
            for error in [5.0, 10, 15] {
                var wrong = 0
                for _ in 0..<600 {
                    let e = ways.randomElement(using: &g)!, p = Router.part(net.line(edge: e), from: Double.random(in: 0.1...0.9, using: &g), to: 1)
                    let b = Geo.bearing(from: p[0], to: p[1]), travel = Geo.normalizeDegrees(net.flags(edge: e).contains(.onewayBack) ? b + 180 : b)
                    let u = Double.random(in: 0.0001...1, using: &g), v = Double.random(in: 0...1, using: &g)
                    let q = Geo.destination(from: p[0], bearingDegrees: Double.random(in: 0...360, using: &g), miles: error / 1609 * (-2 * log(u)).squareRoot() * abs(cos(2 * .pi * v)))
                    if net.isAgainst(try router.locate(q, heading: travel), heading: travel) { wrong += 1 }
                }
                print("SAFETY seed \(seed), position off about \(Int(error)) m: wrong side of I-80 \(wrong) of 600")
                XCTAssertEqual(wrong, 0)
            }
        }
        // Standing still there, the card says it can't tell.
        let e = ways[ways.count / 2], you = Router.part(net.line(edge: e), from: 0.5, to: 1)[0]
        let s = TrackedStorm(id: "s", title: "", source: .typed, points: [Geo.destination(from: you, bearingDegrees: 270, miles: 14)], time: Self.spring, towardDegrees: 90, speedMPH: 35)
        let c = EscapeCheck.run(from: you, storm: s, router: router, now: Self.spring)
        XCTAssertTrue(c.cautions.contains { $0.contains("either side") }, "\(c.cautions)")
        XCTAssertTrue(c.options.allSatisfy { $0.route.starts.hasPrefix("Starts ") })
    }

    /// The same pieces found another way, without the app's own search for copies: the same way between the same two
    /// junctions, in both files. (Within one file that's the two halves of a loop street, and only one of them is closed.)
    func testAMarkClosesTheSamePieceInBothFiles() throws {
        for (states, seed) in [(["MN", "ND"], seeds[0]), (["IA", "NE"], seeds[0]), (["MN", "ND"], seeds[2])] {
            let net = try load(states)
            var by: [[Int]: [Int]] = [:], g = Seeded(s: seed)
            for e in 0..<net.edgeCount where net.miles(edge: e) > 0.02 {
                let x = net.ends(edge: e)
                by[[min(x.a, x.b), max(x.a, x.b), Int(net.way(edge: e))], default: []].append(e)
            }
            let twice = by.values.filter { $0.count > 1 && Set($0.map { net.file($0) }).count > 1 }.sorted { $0[0] < $1[0] }
            let loops = by.values.filter { $0.count > 1 && Set($0.map { net.file($0) }).count == 1 }.count
            var open = 0, bad: [String] = []
            let some = Array(twice.shuffled(using: &g).prefix(300))
            for t in some {
                let e = t[0], at = Router.part(net.line(edge: e), from: 0.5, to: 1)[0]
                let mark = RoadHazards.Item(id: "m", kind: .closures, effect: .blocks, title: "Closed", point: at, wayID: net.way(edge: e))
                let c = RoadConditions(network: net, hazards: .init(items: [mark]), now: Self.spring)
                // A loop cut in both files: only the half that's marked.
                let same = t.filter { RoadAhead(line: net.line(edge: $0)).nearest(at).map { $0.off < 0.005 } ?? false }
                if same.count < 2 || same.contains(where: { c.blocked(net, $0) == nil }) { open += 1; bad.append("\(net.name(edge: e)) \(at.lat),\(at.lon) \(t.count) \(same.count)") }
            }
            print("SAFETY same piece in both files \(states) seed \(seed): \(twice.count) pieces (and \(loops) loops inside one file), \(some.count) tried, \(open) left a copy open \(bad.prefix(5))")
            XCTAssertGreaterThan(some.count, 50)
            XCTAssertEqual(open, 0)
        }
    }

    func testAMarkClosesEveryCopy() throws {
        let net = try load(["MN", "ND"])
        var tried = 0, open = 0, named = 0
        for e in 0..<net.edgeCount where !net.name(edge: e).isEmpty && net.miles(edge: e) > 0.02 {
            let near = net.point(node: net.ends(edge: e).a)
            guard near.lon > -97.3, near.lon < -96.5, !net.copies(of: e).isEmpty else { continue }
            let line = net.line(edge: e), at = Router.part(line, from: 0.5, to: 1)[0]
            let mark = RoadHazards.Item(id: "m", kind: .closures, effect: .blocks, title: "Closed", point: at, wayID: net.way(edge: e))
            let told = RoadHazards.Item(id: "m", kind: .closures, effect: .blocks, title: "Closed", lines: [line], road: .init(key: net.highways(edge: e).first, name: net.name(edge: e)))
            for item in [mark, told] {
                let c = RoadConditions(network: net, hazards: .init(items: [item]), now: Self.spring)
                // Whatever road lies on that spot, in either file, is closed.
                let here = net.edges(south: at.lat - 1e-5, west: at.lon - 1e-5, north: at.lat + 1e-5, east: at.lon + 1e-5).filter { o in
                    net.way(edge: o) == net.way(edge: e) && RoadAhead(line: net.line(edge: o)).nearest(at).map { $0.off < 0.002 } ?? false
                }
                tried += 1
                if here.count > 1 { named += 1 }
                if here.contains(where: { c.blocked(net, $0) == nil }) { open += 1 }
            }
            if tried >= 400 { break }
        }
        print("SAFETY closed at the state line: \(tried) tried, \(named) in both files, \(open) left a copy open")
        XCTAssertGreaterThan(named, 100)
        XCTAssertEqual(open, 0)
    }
}
