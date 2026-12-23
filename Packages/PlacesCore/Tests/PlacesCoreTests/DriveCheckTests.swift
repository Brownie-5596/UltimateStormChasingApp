import XCTest
import Foundation
import ChaseKit
import StormRadioCore
import MapCore
@testable import PlacesCore

/// Drives real highways on the real published files, both ways, and checks every gas warning against the stations that
/// are really along the route. Runs only when `PLACES_FILES` names a folder with the `layers-places` files of ND and NE
/// (`places-nd-points.json`, `places-nd-fuelgraph.json`, …):
///
///     PLACES_FILES=/path/to/files swift test --package-path Packages/PlacesCore --filter DriveCheck
///
/// The route and the truth come from the files by their own code here, not from `FuelGraph`.
final class DriveCheckTests: XCTestCase {
    struct Drive { var name: String; var state: String; var from: (Double, Double); var to: (Double, Double) }

    /// The routes of the pull request's review: the rules were worked out on these.
    static let reviewed: [Drive] = [
        Drive(name: "US-85 Belfield-Bowman", state: "nd", from: (46.885, -103.2), to: (46.183, -103.39)),
        Drive(name: "ND-200 Killdeer-Washburn", state: "nd", from: (47.37, -102.75), to: (47.29, -101.03)),
        Drive(name: "US-2 Minot-Grand Forks", state: "nd", from: (48.23, -101.29), to: (47.92, -97.03)),
        Drive(name: "ND-1806 Bismarck-Fort Yates", state: "nd", from: (46.82, -100.8), to: (46.09, -100.63)),
        Drive(name: "US-52 Jamestown-Harvey", state: "nd", from: (46.9, -98.7), to: (47.77, -99.93)),
        Drive(name: "US-83 Bismarck-Minot", state: "nd", from: (46.85, -100.78), to: (48.2, -101.29)),
        Drive(name: "I-94 Dickinson-Beach", state: "nd", from: (46.9, -102.78), to: (46.92, -104.0)),
        Drive(name: "NE-2 Grand Island-Alliance", state: "ne", from: (40.92, -98.34), to: (42.1, -102.87)),
        Drive(name: "NE-97 Valentine-North Platte", state: "ne", from: (42.87, -100.55), to: (41.12, -100.76)),
        Drive(name: "US-20 Valentine-Chadron", state: "ne", from: (42.87, -100.55), to: (42.83, -103.0)),
        Drive(name: "NE-61 Hyannis-Ogallala", state: "ne", from: (42.0, -101.76), to: (41.13, -101.72)),
        Drive(name: "NE-61 Merriman-Hyannis", state: "ne", from: (42.92, -101.7), to: (42.0, -101.76)),
        Drive(name: "US-83 Valentine-Thedford", state: "ne", from: (42.87, -100.55), to: (41.98, -100.57)),
        Drive(name: "US-385 Alliance-Sidney", state: "ne", from: (42.1, -102.87), to: (41.14, -102.98)),
    ]

    /// Not used while working out the rules.
    static let heldOut: [Drive] = [
        Drive(name: "US-85 Williston-Belfield", state: "nd", from: (48.15, -103.62), to: (46.885, -103.2)),
        Drive(name: "US-281 Jamestown-Rolla", state: "nd", from: (46.91, -98.71), to: (48.86, -99.62)),
        Drive(name: "ND-3 Dawson-Rugby", state: "nd", from: (46.87, -99.75), to: (48.37, -99.99)),
        Drive(name: "ND-5 Crosby-Cavalier", state: "nd", from: (48.91, -103.29), to: (48.79, -97.62)),
        Drive(name: "I-94 Bismarck-Fargo", state: "nd", from: (46.82, -100.78), to: (46.87, -96.85)),
        Drive(name: "ND-20 Jamestown-Langdon", state: "nd", from: (46.91, -98.71), to: (48.76, -98.37)),
        Drive(name: "ND-21 New England-Flasher", state: "nd", from: (46.54, -102.87), to: (46.45, -101.23)),
        Drive(name: "ND-13 Linton-Wahpeton", state: "nd", from: (46.27, -100.23), to: (46.27, -96.61)),
        Drive(name: "US-281 Grand Island-O'Neill", state: "ne", from: (40.92, -98.34), to: (42.46, -98.65)),
        Drive(name: "US-20 O'Neill-Valentine", state: "ne", from: (42.46, -98.65), to: (42.87, -100.55)),
        Drive(name: "NE-27 Ellsworth-Gordon", state: "ne", from: (42.06, -102.28), to: (42.8, -102.2)),
        Drive(name: "NE-92 Ansley-Oshkosh", state: "ne", from: (41.29, -99.38), to: (41.41, -102.34)),
        Drive(name: "US-6 McCook-Imperial", state: "ne", from: (40.2, -100.62), to: (40.52, -101.64)),
        Drive(name: "NE-12 Niobrara-Valentine", state: "ne", from: (42.75, -98.03), to: (42.87, -100.55)),
        Drive(name: "NE-2 Broken Bow-Crawford", state: "ne", from: (41.4, -99.64), to: (42.68, -103.41)),
        Drive(name: "NE-7 Burwell-Springview", state: "ne", from: (41.78, -99.13), to: (42.82, -99.75)),
    ]

    struct Tally: CustomStringConvertible {
        var drives = 0, messages = 0, wrong = 0, gaps = 0, warned = 0, sideRoad = 0, stateLine = 0, missed = 0
        var description: String {
            "\(drives) drives, \(messages) messages, \(wrong) wrong; \(gaps) gaps of 45+ miles on the route: \(warned) warned, "
                + "\(sideRoad) quiet with gas ahead down another road, \(stateLine) quiet with a road out of the files ahead, \(missed) missed"
        }
    }

    func testReviewedDrives() throws { try check(Self.reviewed, "REVIEWED") }
    func testHeldOutDrives() throws { try check(Self.heldOut, "HELD OUT") }

    private func check(_ drives: [Drive], _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["PLACES_FILES"] else { throw XCTSkip("PLACES_FILES isn't set") }
        let base = URL(fileURLWithPath: dir, isDirectory: true)
        let urls = ["nd", "ne"].flatMap { s in ["points", "fuelgraph"].map { base.appendingPathComponent("places-\(s)-\($0).json") } }
        var maps: [String: RoadMap] = [:]
        for s in ["nd", "ne"] { maps[s] = try RoadMap(FuelGraphFile.read(Data(contentsOf: base.appendingPathComponent("places-\(s)-fuelgraph.json")))) }
        let store = PlacesStore(mine: MyPlacesStore(url: nil))
        XCTAssertEqual(store.load(urls), [:])
        var t = Tally()
        for d in drives {
            let route = try XCTUnwrap(maps[d.state]!.route(d.from, d.to), d.name)
            for back in [false, true] {
                try drive(d.name + (back ? " (back)" : ""), back ? route.reversed() : route, map: maps[d.state]!, store: store, tally: &t)
            }
        }
        print("DRIVES \(name): \(t)")
        XCTAssertGreaterThanOrEqual(t.drives, 28)
        XCTAssertEqual(t.wrong, 0, "a warning claimed no gas where there is some on the route")
        XCTAssertEqual(t.missed, 0, "a real gap without a warning")
        XCTAssertLessThanOrEqual(Double(t.messages) / Double(t.drives), 2, "too many messages")
    }

    private func drive(_ name: String, _ route: [GeoPoint], map: RoadMap, store: PlacesStore, tally: inout Tally) throws {
        store.forgetDrive()
        let path = Self.sample(route, every: 0.1), start = at("2026-12-23 14:00")
        func time(_ mile: Double) -> Date { start.addingTimeInterval(mile * 60) }             // 60 mph
        // Stations within half a mile of the route that will be open when he gets there.
        var on: [(mile: Double, id: String)] = []
        for s in store.items where s.kind == .gas {
            guard let near = stride(from: 0, to: path.count, by: 2).map({ (Double($0) / 10, Geo.distanceMiles(path[$0], s.point)) }).min(by: { $0.1 < $1.1 }),
                  near.1 <= 0.5, LastGas.usable(s, mark: nil, miles: 0, speedMPH: 60, now: time(near.0)) else { continue }
            on.append((near.0, s.id))
        }
        on.sort { $0.mile < $1.mile }

        var fixes: [TrackPoint] = [], said: [Double] = [], gate = DrivingAlertGate(), wrong = 0
        print("DRIVE \(name), \(Int(Double(path.count) / 10)) mi")
        for (i, p) in path.enumerated() {
            let mile = Double(i) / 10
            let ahead = path[min(i + 1, path.count - 1)], behind = path[max(0, i - 1)]
            fixes.append(TrackPoint(time: time(mile), lat: p.lat, lon: p.lon, speed: 26.8, course: Geo.bearing(from: behind, to: ahead), accuracy: 5))
            if fixes.count > 30 { fixes.removeFirst() }
            guard let ctx = AheadOfMe.context(from: fixes) else { continue }
            _ = store.lastGasAlerts(ctx, milesSinceFill: { nil })
            store.waitForCheck()
            guard let a = gate.next(store.lastGasAlerts(ctx, milesSinceFill: { nil }), now: ctx.time, mayTalk: true).say else { continue }
            said.append(mile)
            let claim = Self.miles(in: a.spoken)
            // "Last gas" is about the road after that station, "no gas ahead" about the road from here.
            let from = mile + (a.spoken.hasPrefix("Last gas") ? a.miles : 0)
            let bad = on.first { $0.mile > from + 0.7 && $0.mile + 3 < from + claim }
            if bad != nil { wrong += 1 }
            print(String(format: "  mile %.1f (%.4f,%.4f) ", mile, p.lat, p.lon) + a.spoken
                    + (bad.map { String(format: "   <-- WRONG: %@ at %.0f", $0.id, $0.mile - from) } ?? ""))
        }
        tally.drives += 1
        tally.messages += said.count
        tally.wrong += wrong
        // Real gaps: from one station on the route to the next.
        for (a, b) in zip(on, on.dropFirst()) where b.mile - a.mile >= 45 {
            tally.gaps += 1
            if said.contains(where: { $0 >= a.mile - 8 && $0 <= b.mile - 30 }) { tally.warned += 1; continue }
            let i = Int((a.mile + 2) * 10)
            if let side = map.sideGas(path[i], toward: path[i + 3], under: 40, usable: { id, miles in
                store.item(id).map { LastGas.usable($0, mark: nil, miles: miles, speedMPH: 60, now: time(a.mile + 2)) } ?? false
            }) {
                if side.hasPrefix("the files") { tally.stateLine += 1 } else { tally.sideRoad += 1 }
                print(String(format: "  quiet gap at mile %.0f, %.0f mi long: ", a.mile, b.mile - a.mile) + side)
            } else {
                tally.missed += 1
                print(String(format: "  MISSED gap at mile %.0f, %.0f mi long", a.mile, b.mile - a.mile))
            }
        }
    }

    private static func miles(in s: String) -> Double {
        let words = s.split(separator: " ")
        guard let i = words.firstIndex(where: { $0.hasPrefix("mile") }), i > 0 else { return 0 }
        return Double(words[i - 1]) ?? 0
    }

    private static func sample(_ pts: [GeoPoint], every step: Double) -> [GeoPoint] {
        var out: [GeoPoint] = [], next = 0.0, run = 0.0
        for (p, q) in zip(pts, pts.dropFirst()) {
            let d = Geo.distanceMiles(p, q)
            while d > 0, next <= run + d {
                let f = (next - run) / d
                out.append(GeoPoint(lat: p.lat + (q.lat - p.lat) * f, lon: p.lon + (q.lon - p.lon) * f))
                next += step
            }
            run += d
        }
        return out
    }
}

/// The road file read a second, simple way, so the check doesn't lean on the code it checks.
private struct RoadMap {
    var node: [GeoPoint] = []
    var edges: [(a: Int, b: Int, miles: Double, shape: [GeoPoint])] = []
    var at: [[Int]] = []
    var ends: [Int] = []
    var gas: [Int: [(id: String, along: Double, off: Double)]] = [:]

    init(_ f: FuelGraphFile) throws {
        var la = 0, lo = 0, g = 0
        for (a, o) in zip(f.lat, f.lon) { la += a; lo += o; node.append(GeoPoint(lat: Double(la) / 1e5, lon: Double(lo) / 1e5)) }
        ends = f.end
        at = [[Int]](repeating: [], count: node.count)
        for i in f.a.indices {
            var y = Int((node[f.a[i]].lat * 1e5).rounded()), x = Int((node[f.a[i]].lon * 1e5).rounded())
            var pts = [node[f.a[i]]]
            for _ in 0..<f.n[i] { y += f.g[g]; x += f.g[g + 1]; g += 2; pts.append(GeoPoint(lat: Double(y) / 1e5, lon: Double(x) / 1e5)) }
            pts.append(node[f.b[i]])
            edges.append((f.a[i], f.b[i], Double(f.m[i]) / 1609.344, pts))
            at[f.a[i]].append(i)
            at[f.b[i]].append(i)
        }
        for i in f.sid.indices { gas[f.se[i], default: []].append((f.sid[i], Double(f.sm[i]) / 1609.344, Double(f.so[i]) / 1609.344)) }
    }

    /// Shortest ways from some nodes, never over `not`.
    private func ways(_ from: [Int: Double], not: Int? = nil, limit: Double = .infinity) -> (miles: [Int: Double], via: [Int: Int]) {
        var miles = from, via: [Int: Int] = [:], done = Set<Int>()
        var open = from
        while let (n, d) = open.min(by: { $0.value < $1.value }), d <= limit {
            open[n] = nil
            done.insert(n)
            for e in at[n] where e != not {
                let o = edges[e].a == n ? edges[e].b : edges[e].a, x = d + edges[e].miles
                if !done.contains(o), x < miles[o] ?? .infinity { miles[o] = x; open[o] = x; via[o] = e }
            }
        }
        return (miles, via)
    }

    func route(_ from: (Double, Double), _ to: (Double, Double)) -> [GeoPoint]? {
        func far(_ n: Int, _ p: (Double, Double)) -> Double { Geo.distanceMiles(node[n], GeoPoint(lat: p.0, lon: p.1)) }
        // Nearest junctions that are joined to the rest of the state's roads.
        for s in node.indices.sorted(by: { far($0, from) < far($1, from) }).prefix(10) {
            let w = ways([s: 0])
            if w.miles.count > 1000, let t = w.miles.keys.min(by: { (far($0, to), $0) < (far($1, to), $1) }) { return points(s, t, w.via) }
        }
        return nil
    }

    private func points(_ s: Int, _ t: Int, _ via: [Int: Int]) -> [GeoPoint] {
        var pts: [GeoPoint] = [], n = t
        while n != s {
            let e = edges[via[n]!]
            pts += e.b == n ? e.shape.reversed() : e.shape
            n = e.b == n ? e.a : e.b
        }
        return pts.reversed()
    }

    /// What keeps a claim from being made: gas down any road ahead, nearer than turning around for it, or a road that
    /// leaves the files.
    func sideGas(_ p: GeoPoint, toward q: GeoPoint, under limit: Double, usable: (String, Double) -> Bool) -> String? {
        // The road under the truck: the edge whose shape passes nearest both points.
        func off(_ e: Int) -> Double {
            zip(edges[e].shape, edges[e].shape.dropFirst()).map { a, b in max(Self.off(p, a, b), Self.off(q, a, b)) }.min() ?? .infinity
        }
        guard let e = edges.indices.min(by: { off($0) < off($1) }) else { return nil }
        let E = edges[e], pa = Geo.distanceMiles(p, E.shape[0]), qa = Geo.distanceMiles(q, E.shape[0])
        let share = min(1, pa / max(0.01, pa + Geo.distanceMiles(p, E.shape[E.shape.count - 1]))), towardB = qa > pa
        let f = ways(towardB ? [E.b: (1 - share) * E.miles] : [E.a: share * E.miles], not: e, limit: limit + 10).miles
        let r = ways(towardB ? [E.a: share * E.miles] : [E.b: (1 - share) * E.miles], not: e, limit: limit + 10).miles
        var best: (Double, String)?
        for (k, list) in gas where k != e {
            for s in list {
                func via(_ m: [Int: Double]) -> Double {
                    min((m[edges[k].a] ?? .infinity) + s.along, (m[edges[k].b] ?? .infinity) + edges[k].miles - s.along) + s.off
                }
                let x = via(f)
                if x < limit, x < via(r), usable(s.id, x), x < best?.0 ?? .infinity { best = (x, s.id) }
            }
        }
        if best == nil, let d = ends.compactMap({ f[$0] }).min(), d < limit { return String(format: "the files end %.0f mi ahead", d) }
        return best.map { String(format: "%@ is %.0f mi ahead by another road", $0.1, $0.0) }
    }

    private static func off(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> Double {
        let A = Geo.project(a, origin: p), B = Geo.project(b, origin: p), dx = B.x - A.x, dy = B.y - A.y, l = dx * dx + dy * dy
        let t = l > 0 ? max(0, min(1, -(A.x * dx + A.y * dy) / l)) : 0
        return hypot(A.x + t * dx, A.y + t * dy)
    }
}
