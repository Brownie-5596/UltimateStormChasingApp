import XCTest
import StormRadioCore
@testable import MapToolsCore
@testable import CoreCheckCore

/// Real storms against real roads, and what the card said before a warning, a report or a jump in hail. "Real middle" is
/// worked out here from the outline and never taken from the code under test. Runs only where CORE_REPLAY (storm days, see
/// ReplayTests) and, for the roads, ROUTING_FILES are set. Not in CI. The numbers are in docs/decisions/2E.md.
final class RoadReplayTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
    }

    private func days() throws -> [URL] {
        guard let root = ProcessInfo.processInfo.environment["CORE_REPLAY"] else { throw XCTSkip("no storm days here") }
        return try list(URL(fileURLWithPath: root)).filter { $0.pathExtension.isEmpty }.map { $0.resolvingSymlinksInPath() }
    }
    private func list(_ d: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("20") }.sorted { $0.path < $1.path }
    }

    /// Shoelace formula in flat miles.
    static func middle(_ o: [GeoPoint]) -> GeoPoint {
        let p = o[0], kx = 69.09 * cos(p.lat * .pi / 180)
        let q = o.map { (x: ($0.lon - p.lon) * kx, y: ($0.lat - p.lat) * 69.09) }
        var a = 0.0, x = 0.0, y = 0.0
        for i in q.indices { let u = q[i], v = q[(i + 1) % q.count], c = u.x * v.y - v.x * u.y; a += c; x += (u.x + v.x) * c; y += (u.y + v.y) * c }
        return abs(a) < 1e-9 ? p : GeoPoint(lat: p.lat + y / (3 * a) / 69.09, lon: p.lon + x / (3 * a) / kx)
    }

    /// Miles ahead of and to the right of the storm's real middle.
    private static func seen(_ p: GeoPoint, _ c: CoreStorm, _ at: Date) -> (ahead: Double, right: Double) {
        let m = Geo.moved(c, at), r = Geo.distanceMiles(m, p), b = (Geo.bearing(from: m, to: p) - c.towardDegrees!) * .pi / 180
        return (r * cos(b), r * sin(b))
    }

    func testRoads() throws {
        guard let files = ProcessInfo.processInfo.environment["ROUTING_FILES"] else { throw XCTSkip("no state files here") }
        let net = RoadNetwork(try files.split(separator: ":").map { try RoadGraph(file: Data(contentsOf: URL(fileURLWithPath: String($0)))) })
        var dice = Dice(s: 2727), pool: [(CoreStorm, [CoreStorm])] = []
        for d in try days() { for f in try list(d) where f.pathExtension == "json" {
            let all = try CoreFeed.parse(Data(contentsOf: f)).storms
            for c in all where (c.mesh ?? 0) >= 0.3 && (c.speedMPH ?? 0) >= 5 && c.towardDegrees != nil {
                let g = Self.middle(c.outline)
                if (40.2...42.8).contains(g.lat), (-102.0 ... -91.5).contains(g.lon) { pool.append((c, all.filter { $0.id != c.id && Geo.distanceMiles($0.outline[0], g) < 60 })) }
            }
        } }
        guard !pool.isEmpty else { return print("ROADS no storms") }
        let start = pool[0].0.time
        let cond = RoadConditions(network: net, rules: RoadRules(), hazards: RoadHazards(checks: Dictionary(uniqueKeysWithValues: RoadHazards.Kind.allCases.map { ($0, .current(asOf: start)) })), now: start)
        var n = 0, tried = 0, hook = 0, right = 0, missed = 0, shown = 0, through = 0, other = 0, bent = 0, ways = 0, wayCore = 0, wayOther = 0, examples: [String] = []
        while n < 2500, tried < 14000 {
            tried += 1
            let (c, others) = pool.randomElement(using: &dice)!, now = c.time.addingTimeInterval(180), mid = Self.middle(c.outline)
            let p = Geo.destination(from: mid, bearingDegrees: Double.random(in: 0..<360, using: &dice), miles: Double.random(in: 5...20, using: &dice))
            guard let s = net.snap(p, meters: 1500) else { continue }
            let l = net.line(edge: s.edge), k = max(1, l.count / 2), you = l[k - 1]
            guard Geo.distanceMiles(you, l[k]) > 0.001 else { continue }
            var way = Geo.bearing(from: you, to: l[k])
            if cos((way - Geo.bearing(from: you, to: mid)) * .pi / 180) < 0 { way = Geo.normalizeDegrees(way + 180) }
            guard let d = try? Self.drive(you, way, c, others, net, cond, now), d.meeting != .misses, let e = d.enter else { continue }
            n += 1
            // In the back right quarter within 5 miles of the real middle, or going in from the right.
            let inHook = d.line.contains { q in let r = Self.seen(q.point, c, now.addingTimeInterval(q.seconds)); return r.ahead <= 0 && r.right >= 0 && hypot(r.ahead, r.right) <= 5 }
            let r = Self.seen(e.point, c, now.addingTimeInterval(e.seconds)), side = atan2(r.right, r.ahead) * 180 / .pi, fromRight = side > 40 && side < 150
            if inHook { hook += 1 }
            if fromRight { right += 1 }
            if inHook || fromRight, !(d.hook != nil || d.side == .right) {
                missed += 1
                if examples.count < 5 { examples.append("\(c.time) \(c.id) \(you.lat),\(you.lon) going \(Int(way)): shown \(d.side?.rawValue ?? "-"), really \(r)") }
            }
            let off = abs(Geo.normalizeDegrees(Geo.bearing(from: you, to: Self.card(c, now)) - Geo.bearing(from: you, to: Geo.moved(c, now)) + 180) - 180)
            if off > 45 { bent += 1 }
            // The ways out on the card, driven 5 miles at 45 mph.
            for x in [d.before, d.after].compactMap({ $0 }) {
                shown += 1
                guard let a = net.ahead(from: x.at.point, heading: x.heading, miles: 5) else { continue }
                var run = 0.0, bad = false, next = false
                for (u, v) in zip(a.line, a.line.dropFirst()) {
                    run += Geo.distanceMiles(u, v)
                    let t = now.addingTimeInterval(x.at.seconds + run / 45 * 3600)
                    if run > 4.9 { break }
                    let r = Self.seen(v, c, t)
                    if c.miles(to: v, at: t) <= 0 || r.ahead <= 0 && r.right >= 0 && hypot(r.ahead, r.right) <= 5 { bad = true }
                    if others.contains(where: { ($0.mesh ?? 0) >= 0.5 && $0.miles(to: v, at: t) <= 0 }) { next = true }
                }
                if bad { through += 1 }
                if next { other += 1 }
            }
            // The spoken way out.
            if ways < 400, c.miles(to: you, at: now) > 0, c.miles(to: you, at: now) <= 5 {
                guard let o = Self.escape(you, way, c, others, Router(network: net, conditions: cond), now) else { continue }
                ways += 1
                var t = 0.0, core = false, next = false
                while t <= o.seconds {
                    let q = o.position(at: t), at = now.addingTimeInterval(t)
                    if c.miles(to: q, at: at) <= 0 { core = true }
                    if others.contains(where: { ($0.mesh ?? 0) >= 0.5 && $0.miles(to: q, at: at) <= 0 }) { next = true }
                    t += 10
                }
                if core { wayCore += 1 }
                if next { wayOther += 1 }
            }
        }
        print("ROADS \(pool.count) storms, \(n) drives that meet a core")
        print("ROADS through the real hook side \(hook), in from the real right side \(right); not warned about: \(missed)")
        print("ROADS direction to the storm off by over 45 degrees: \(bent)")
        print("ROADS ways out on the card \(shown): into the core or hook side \(through), into another storm \(other)")
        print("ROADS spoken ways out \(ways): through the core \(wayCore), through another storm \(wayOther)")
        examples.forEach { print("ROADS   \($0)") }
    }

    /// How early the card says it, and which storm an open card goes on with when NOAA drops its number.
    func testLead() throws {
        var vanished = 0, went = 0, far = 0, joined = 0, wrong = 0, soon: [CoreVerdict.Level: Int] = [:], up: [CoreVerdict.Level: Int] = [:], all: [CoreVerdict.Level: Int] = [:]
        let iso = ISO8601DateFormatter()
        for day in try days() {
            let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: ReplayTests.warningsFile(day))) as? [String: Any]
            let tornado: [(area: GeoShape, from: Date, to: Date, new: Bool)] = (raw?["features"] as? [[String: Any]] ?? []).compactMap { f in
                guard let p = f["properties"] as? [String: Any], p["phenomena"] as? String == "TO", p["significance"] as? String == "W",
                      let b = (p["polygon_begin"] as? String).flatMap({ iso.date(from: $0) }), let x = (p["expire"] as? String).flatMap({ iso.date(from: $0) }),
                      let g = (f["geometry"] as? [String: Any])?["coordinates"] as? [[[[Double]]]] else { return nil }
                return (GeoShape(polygons: g.compactMap { $0.first.map { GeoPolygon(outer: $0.map { GeoPoint(lat: $0[1], lon: $0[0]) }) } }), b, x, p["status"] as? String == "NEW")
            }
            let scans = try list(day).filter { $0.pathExtension == "json" }.map { try CoreFeed.parse(Data(contentsOf: $0)) }
            var h = CoreHistory()
            for (k, scan) in scans.enumerated() {
                let before = h.latest
                h.add(scan)
                if let b = before, scan.time.timeIntervalSince(b.time) < 420 {
                    let ids = Set(scan.storms.map(\.id))
                    for o in b.storms where !ids.contains(o.id) && (o.mesh ?? 0) >= 0.5 && o.towardDegrees != nil {
                        vanished += 1
                        guard let f = h.follow(o.id) else { continue }
                        went += 1
                        if f.miles(to: Geo.moved(o, scan.time), at: scan.time) > 3 { far += 1 }
                    }
                }
                let now = scan.time.addingTimeInterval(180)
                for c in scan.storms where (36.0...49).contains(c.outline[0].lat) && (-104.5 ... -89.5).contains(c.outline[0].lon) {
                    let t = h.track(c)
                    for (a, b) in zip(t, t.dropFirst()) where a.id != b.id && a.towardDegrees != nil {
                        joined += 1
                        if b.miles(to: Geo.moved(a, b.time), at: b.time) > 5 { wrong += 1 }
                    }
                    let warned = tornado.contains { $0.from <= now && $0.to > now && Geo.intersects($0.area, c.shape) }
                    let v = Self.level(c, h, scan.storms, now)
                    all[v, default: 0] += 1
                    if !warned, tornado.contains(where: { $0.new && $0.from > now && $0.from <= now.addingTimeInterval(900) && Geo.intersects($0.area, GeoShape(ring: c.moved(to: $0.from).outline)) }) { soon[v, default: 0] += 1 }
                    if (c.mesh ?? 0) < 1.75, let m = scans[(k + 1)...].prefix(while: { $0.time.timeIntervalSince(scan.time) <= 960 }).compactMap({ s in s.storms.first { $0.id == c.id }?.mesh }).max(), m >= 1.75 { up[v, default: 0] += 1 }
                }
            }
        }
        func words(_ d: [CoreVerdict.Level: Int]) -> String { "\(d.values.reduce(0, +)): \(d[.lower] ?? 0) lower, \(d[.high] ?? 0) high, \(d[.stayOut] ?? 0) stay out" }
        print("LEAD radar only, all \(words(all))")
        print("LEAD tornado warning comes within 15 min \(words(soon))")
        print("LEAD estimated hail reaches 1.75 in within 15 min \(words(up))")
        print("LEAD storms whose number vanished \(vanished), card went on with another \(went), of those over 3 mi from where it should be \(far)")
        print("LEAD earlier scans joined to another number \(joined), over 5 mi off \(wrong)")
    }
}

private extension Geo {
    /// Where the storm's real middle should be.
    static func moved(_ c: CoreStorm, _ at: Date) -> GeoPoint {
        Geo.destination(from: RoadReplayTests.middle(c.outline), bearingDegrees: c.towardDegrees!, miles: (c.speedMPH ?? 0) * at.timeIntervalSince(c.time) / 3600)
    }
}
