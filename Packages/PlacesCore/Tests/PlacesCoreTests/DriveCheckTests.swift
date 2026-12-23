import XCTest
import Foundation
import ChaseKit
import StormRadioCore
import MapCore
@testable import PlacesCore

/// Drives real highways on the real published files, both ways, and checks every gas warning against the stations that
/// are really along the route and against every other road ahead. Runs only when `PLACES_FILES` names a folder with the
/// `layers-places` files (`places-nd-points.json`, `places-nd-fuelgraph.json`, …); it loads every state in it:
///
///     PLACES_FILES=/path/to/files swift test --package-path Packages/PlacesCore -c release -Xswiftc -enable-testing --filter DriveCheck
///
/// The route and the truth come from the files by their own code here, not from `FuelGraph`.
final class DriveCheckTests: XCTestCase {
    struct Drive { var name: String; var from: (Double, Double); var to: (Double, Double) }

    /// The routes of the pull request's review: the rules were worked out on these.
    static let reviewed: [Drive] = [
        Drive(name: "US-85 Belfield-Bowman", from: (46.885, -103.2), to: (46.183, -103.39)),
        Drive(name: "ND-200 Killdeer-Washburn", from: (47.37, -102.75), to: (47.29, -101.03)),
        Drive(name: "US-2 Minot-Grand Forks", from: (48.23, -101.29), to: (47.92, -97.03)),
        Drive(name: "ND-1806 Bismarck-Fort Yates", from: (46.82, -100.8), to: (46.09, -100.63)),
        Drive(name: "US-52 Jamestown-Harvey", from: (46.9, -98.7), to: (47.77, -99.93)),
        Drive(name: "US-83 Bismarck-Minot", from: (46.85, -100.78), to: (48.2, -101.29)),
        Drive(name: "I-94 Dickinson-Beach", from: (46.9, -102.78), to: (46.92, -104.0)),
        Drive(name: "NE-2 Grand Island-Alliance", from: (40.92, -98.34), to: (42.1, -102.87)),
        Drive(name: "NE-97 Valentine-North Platte", from: (42.87, -100.55), to: (41.12, -100.76)),
        Drive(name: "US-20 Valentine-Chadron", from: (42.87, -100.55), to: (42.83, -103.0)),
        Drive(name: "NE-61 Hyannis-Ogallala", from: (42.0, -101.76), to: (41.13, -101.72)),
        Drive(name: "NE-61 Merriman-Hyannis", from: (42.92, -101.7), to: (42.0, -101.76)),
        Drive(name: "US-83 Valentine-Thedford", from: (42.87, -100.55), to: (41.98, -100.57)),
        Drive(name: "US-385 Alliance-Sidney", from: (42.1, -102.87), to: (41.14, -102.98)),
    ]

    /// Not used while working out the rules.
    static let heldOut: [Drive] = [
        Drive(name: "US-85 Williston-Belfield", from: (48.15, -103.62), to: (46.885, -103.2)),
        Drive(name: "US-281 Jamestown-Rolla", from: (46.91, -98.71), to: (48.86, -99.62)),
        Drive(name: "ND-3 Dawson-Rugby", from: (46.87, -99.75), to: (48.37, -99.99)),
        Drive(name: "ND-5 Crosby-Cavalier", from: (48.91, -103.29), to: (48.79, -97.62)),
        Drive(name: "I-94 Bismarck-Fargo", from: (46.82, -100.78), to: (46.87, -96.85)),
        Drive(name: "ND-20 Jamestown-Langdon", from: (46.91, -98.71), to: (48.76, -98.37)),
        Drive(name: "ND-21 New England-Flasher", from: (46.54, -102.87), to: (46.45, -101.23)),
        Drive(name: "ND-13 Linton-Wahpeton", from: (46.27, -100.23), to: (46.27, -96.61)),
        Drive(name: "US-281 Grand Island-O'Neill", from: (40.92, -98.34), to: (42.46, -98.65)),
        Drive(name: "US-20 O'Neill-Valentine", from: (42.46, -98.65), to: (42.87, -100.55)),
        Drive(name: "NE-27 Ellsworth-Gordon", from: (42.06, -102.28), to: (42.8, -102.2)),
        Drive(name: "NE-92 Ansley-Oshkosh", from: (41.29, -99.38), to: (41.41, -102.34)),
        Drive(name: "US-6 McCook-Imperial", from: (40.2, -100.62), to: (40.52, -101.64)),
        Drive(name: "NE-12 Niobrara-Valentine", from: (42.75, -98.03), to: (42.87, -100.55)),
        Drive(name: "NE-2 Broken Bow-Crawford", from: (41.4, -99.64), to: (42.68, -103.41)),
        Drive(name: "NE-7 Burwell-Springview", from: (41.78, -99.13), to: (42.82, -99.75)),
    ]

    /// Over state lines; these need the neighbors' files too.
    static let across: [Drive] = [
        Drive(name: "US-20 Valentine-Chadron", from: (42.87, -100.55), to: (42.83, -103.0)),
        Drive(name: "US-83 Valentine-Pierre", from: (42.87, -100.55), to: (44.37, -100.35)),
        Drive(name: "US-83 Bismarck-Pierre", from: (46.81, -100.78), to: (44.37, -100.35)),
        Drive(name: "I-29 Fargo-Sioux Falls", from: (46.87, -96.85), to: (43.55, -96.77)),
        Drive(name: "I-29 Sioux Falls-Omaha", from: (43.55, -96.77), to: (41.26, -95.95)),
        Drive(name: "ND-1806 Bismarck-Mobridge", from: (46.82, -100.8), to: (45.54, -100.43)),
        Drive(name: "US-85 Bowman-Belle Fourche", from: (46.18, -103.39), to: (44.67, -103.85)),
        Drive(name: "US-12 Bowman-Aberdeen", from: (46.18, -103.39), to: (45.46, -98.49)),
        Drive(name: "US-281 Jamestown-Aberdeen", from: (46.91, -98.71), to: (45.46, -98.49)),
        Drive(name: "US-2 Grand Forks-Bemidji", from: (47.92, -97.03), to: (47.47, -94.88)),
        Drive(name: "Cavalier-Roseau-Baudette", from: (48.79, -97.62), to: (48.71, -94.6)),
        Drive(name: "US-10 Fargo-Brainerd", from: (46.87, -96.79), to: (46.36, -94.2)),
        Drive(name: "Merriman-Martin-Kadoka", from: (42.92, -101.7), to: (43.83, -101.51)),
        Drive(name: "US-81 Norfolk-Watertown", from: (42.03, -97.42), to: (44.9, -97.11)),
        Drive(name: "US-83 North Platte-Oakley", from: (41.12, -100.76), to: (39.13, -100.85)),
        Drive(name: "US-281 Hastings-Russell", from: (40.59, -98.39), to: (38.89, -98.86)),
        Drive(name: "US-385 Chadron-Rapid City", from: (42.83, -103.0), to: (44.08, -103.23)),
        Drive(name: "US-30 Omaha-Ames", from: (41.26, -95.95), to: (42.03, -93.62)),
        Drive(name: "NE-12 Niobrara-Valentine", from: (42.75, -98.03), to: (42.87, -100.55)),
        Drive(name: "SD-73 Philip-Lemmon", from: (44.04, -101.66), to: (45.94, -102.16)),
        Drive(name: "US-36 Falls City-Oberlin", from: (40.06, -95.6), to: (39.82, -100.53)),
    ]
    func testAcrossStateLines() throws { try check(Self.across, "ACROSS STATE LINES", needs: ["nd", "sd", "ne", "mn", "ia", "ks"]) }

    struct Tally: CustomStringConvertible {
        var drives = 0, messages = 0, wrong = 0, gaps = 0, warned = 0, sideRoad = 0, wayRound = 0, stateLine = 0, missed = 0
        var description: String {
            "\(drives) drives, \(messages) messages, \(wrong) wrong; \(gaps) gaps of 45+ miles on the route: \(warned) warned, "
                + "\(sideRoad) quiet with gas ahead down another road, \(wayRound) quiet with gas ahead only by a way round longer than turning back, \(stateLine) quiet with a road out of the files ahead, \(missed) missed"
        }
    }

    func testReviewedDrives() throws { try check(Self.reviewed, "REVIEWED") }
    func testHeldOutDrives() throws { try check(Self.heldOut, "HELD OUT") }
    /// The same drives with a tank range set and little left in the tank, without ever tapping "I just filled up".
    func testLowTankDrives() throws { try check(Self.reviewed + Self.heldOut, "LOW TANK", tank: true) }

    /// Places where every road in the files ends just ahead, though the real one goes on. Nothing can be claimed there.
    func testNothingIsClaimedWhereTheRoadsEnd() throws {
        guard let dir = ProcessInfo.processInfo.environment["PLACES_FILES"] else { throw XCTSkip("PLACES_FILES isn't set") }
        let base = URL(fileURLWithPath: dir, isDirectory: true)
        let store = PlacesStore(mine: MyPlacesStore(url: nil))
        XCTAssertEqual(store.load(["nd", "ne"].flatMap { s in ["points", "fuelgraph"].map { base.appendingPathComponent("places-\(s)-\($0).json") } }), [:])
        store.settings.tankRangeMiles = 300
        for (name, lat, lon, heading) in [("Fort Yates", 46.088, -100.657, 90.0), ("Fort Yates", 46.0884, -100.64, 90), ("Wing", 47.142, -100.28, 180),
                                          ("Wing", 47.143, -100.28, 180), ("Maddock", 47.962, -99.53, 180), ("Maddock", 47.9608, -99.53, 180),
                                          ("Forman", 46.1041, -97.6364, 1), ("Kindred", 46.6485, -97.0171, 272), ("Marmarth", 46.2913, -103.9192, 149)] {
            for since in [nil, 100, 290, 400.0] {
                let c = AheadContext(position: GeoPoint(lat: lat, lon: lon), heading: heading, speedMPH: 60, time: at("2026-12-23 14:00"))
                guard let a = store.lastGas(c, milesSinceFill: since) else { continue }
                XCTAssertFalse(a.spoken.contains("at least"), "\(name): \(a.spoken)")
            }
        }
    }

    private static func states(in base: URL) -> [String] {
        ["nd", "sd", "ne", "mn", "ia", "ks"].filter { FileManager.default.fileExists(atPath: base.appendingPathComponent("places-\($0)-fuelgraph.json").path) }
    }

    private func check(_ drives: [Drive], _ name: String, tank: Bool = false, needs: Set<String> = ["nd", "ne"]) throws {
        guard let dir = ProcessInfo.processInfo.environment["PLACES_FILES"] else { throw XCTSkip("PLACES_FILES isn't set") }
        let base = URL(fileURLWithPath: dir, isDirectory: true)
        let have = Self.states(in: base)
        guard needs.isSubset(of: have) else { throw XCTSkip("these drives need \(needs.sorted())") }
        let urls = have.flatMap { s in ["points", "fuelgraph"].map { base.appendingPathComponent("places-\(s)-\($0).json") } }
        let whole = try RoadMap(have.map { s in try FuelGraphFile.read(Data(contentsOf: base.appendingPathComponent("places-\(s)-fuelgraph.json"))) })
        print("LOADED", have, "roads", whole.edges.count, "open ends", whole.ends.count)
        let store = PlacesStore(mine: MyPlacesStore(url: nil))
        XCTAssertEqual(store.load(urls), [:])
        store.settings.tankRangeMiles = tank ? 300 : 0
        var t = Tally()
        for d in drives {
            let route = try XCTUnwrap(whole.route(d.from, d.to), d.name)
            for back in [false, true] {
                try drive(d.name + (back ? " (back)" : ""), back ? route.reversed() : route, map: whole, store: store, tank: tank, tally: &t)
            }
        }
        print("DRIVES \(name): \(t)")
        XCTAssertEqual(t.wrong, 0, "a warning claimed more than the road files show")
        XCTAssertEqual(t.missed, 0, "a real gap without a warning")
        XCTAssertLessThanOrEqual(Double(t.messages) / Double(t.drives), tank ? 4 : 2, "too many messages")
    }

    private func drive(_ name: String, _ route: [GeoPoint], map: RoadMap, store: PlacesStore, tank: Bool, tally: inout Tally) throws {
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
            // With a low tank: 30 miles left at the start, and none from mile 30 on.
            let since: @Sendable () -> Double? = { tank ? 270 + mile : nil }
            _ = store.lastGasAlerts(ctx, milesSinceFill: since)
            store.waitForCheck()
            guard let a = gate.next(store.lastGasAlerts(ctx, milesSinceFill: since), now: ctx.time, mayTalk: true).say else { continue }
            said.append(mile)
            let claim = Self.miles(in: a.spoken)
            // "Last gas" is about the road after that station, "no gas ahead" about the road from here.
            let from = mile + (a.spoken.hasPrefix("Last gas") ? a.miles : 0)
            var bad = on.first { $0.mile > from + 0.7 && $0.mile + 3 < from + claim }.map { String(format: "%@ at %.0f", $0.id, $0.mile - from) }
            // And against every other road ahead: no gas sooner, and no claim past where the roads in the files end.
            if bad == nil {
                bad = map.problem(p, toward: path[min(i + 3, path.count - 1)], after: from - mile, claim: claim, open: a.spoken.contains("at least")) { id, miles in
                    store.item(id).map { LastGas.usable($0, mark: nil, miles: miles, speedMPH: 60, now: time(mile)) } ?? false
                }
            }
            if bad != nil { wrong += 1 }
            print(String(format: "  mile %.1f (%.4f,%.4f) ", mile, p.lat, p.lon) + a.spoken + (bad.map { "   <-- WRONG: " + $0 } ?? ""))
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
                if side.hasPrefix("the files") { tally.stateLine += 1 } else if side.hasPrefix("way round") { tally.wayRound += 1 } else { tally.sideRoad += 1 }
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

    init(_ files: [FuelGraphFile]) throws {
        var state: [Int] = []
        for (k, f) in files.enumerated() {
            let base = node.count, ebase = edges.count
            var la = 0, lo = 0, g = 0
            for (a, o) in zip(f.lat, f.lon) { la += a; lo += o; node.append(GeoPoint(lat: Double(la) / 1e5, lon: Double(lo) / 1e5)) }
            for i in f.a.indices {
                let A = base + f.a[i], B = base + f.b[i]
                var y = Int((node[A].lat * 1e5).rounded()), x = Int((node[A].lon * 1e5).rounded()), pts = [node[A]]
                for _ in 0..<f.n[i] { y += f.g[g]; x += f.g[g + 1]; g += 2; pts.append(GeoPoint(lat: Double(y) / 1e5, lon: Double(x) / 1e5)) }
                pts.append(node[B])
                edges.append((A, B, Double(f.m[i]) / 1609.344, pts))
                state.append(k)
            }
            for i in f.sid.indices { gas[ebase + f.se[i], default: []].append((f.sid[i], Double(f.sm[i]) / 1609.344, Double(f.so[i]) / 1609.344)) }
            ends += f.end.map { $0 + base }
        }
        // Join the states: cut the next state's road where this one's ends on it.
        var home: [Int: Int] = [:]
        for (i, e) in edges.enumerated() { home[e.a] = state[i]; home[e.b] = state[i] }
        var cuts: [Int: [(Double, Int)]] = [:], joined = Set<Int>()
        let box = edges.map { e in (e.shape.map(\.lat).min()!, e.shape.map(\.lat).max()!, e.shape.map(\.lon).min()!, e.shape.map(\.lon).max()!) }
        for n in ends {
            let p = node[n]
            var best = (0.06, -1, 0.0)
            for i in edges.indices where state[i] != home[n] && box[i].0 - 0.01 < p.lat && p.lat < box[i].1 + 0.01 && box[i].2 - 0.01 < p.lon && p.lon < box[i].3 + 0.01 {
                let e = edges[i]
                var run = 0.0
                for (q, r) in zip(e.shape, e.shape.dropFirst()) {
                    let len = Geo.distanceMiles(q, r)
                    if Self.off(p, q, r) < best.0 {
                        best = (Self.off(p, q, r), i, run + min(len, Geo.distanceMiles(q, p)))
                    }
                    run += len
                }
            }
            if best.1 >= 0 { cuts[best.1, default: []].append((best.2, n)); joined.insert(n) }
        }
        ends.removeAll { joined.contains($0) }
        for (i, list) in cuts {
            let e = edges[i], total = zip(e.shape, e.shape.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) }, own = gas[i] ?? []
            gas[i] = nil
            var from = 0.0, a = e.a, stops = list.sorted { $0.0 < $1.0 }
            stops.append((total, e.b))
            for (k, (at, n)) in stops.enumerated() {
                let hi = max(from, min(total, at)), scale = e.miles / max(0.001, total)
                var pts = [node[a]], run = 0.0
                for (q, r) in zip(e.shape, e.shape.dropFirst()) { run += Geo.distanceMiles(q, r); if run > from + 0.001, run < hi - 0.001 { pts.append(r) } }
                pts.append(node[n])
                let id = k == 0 ? i : edges.count
                let piece = (a: a, b: n, miles: (hi - from) * scale, shape: pts)
                if k == 0 { edges[i] = piece } else { edges.append(piece) }
                let mine = own.filter { $0.along >= from * scale && ($0.along < hi * scale || k == stops.count - 1) }
                if !mine.isEmpty { gas[id] = mine.map { ($0.id, $0.along - from * scale, $0.off) } }
                from = hi
                a = n
            }
        }
        at = [[Int]](repeating: [], count: node.count)
        for (i, e) in edges.enumerated() { at[e.a].append(i); at[e.b].append(i) }
    }

    /// Shortest ways from some nodes, never over `not`.
    private func ways(_ from: [Int: Double], not: Int? = nil, limit: Double = .infinity) -> (miles: [Int: Double], via: [Int: Int]) {
        var miles = from, via: [Int: Int] = [:], done = Set<Int>()
        // Junctions by whole mile: cheap, and exact because each mile is sorted out before the next.
        var open: [Int: [Int]] = [:], at_ = 0, top = 0
        for (n, d) in from { open[Int(d), default: []].append(n); top = max(top, Int(d)) }
        while at_ <= top, Double(at_) <= limit {
            guard var list = open[at_], !list.isEmpty else { open[at_] = nil; at_ += 1; continue }
            let k = list.indices.min { miles[list[$0]]! < miles[list[$1]]! }!, n = list.remove(at: k), d = miles[n]!
            open[at_] = list
            guard d <= limit, done.insert(n).inserted else { continue }
            for e in at[n] where e != not {
                let o = edges[e].a == n ? edges[e].b : edges[e].a, x = d + edges[e].miles
                if !done.contains(o), x < miles[o] ?? .infinity { miles[o] = x; via[o] = e; open[Int(x), default: []].append(o); top = max(top, Int(x)) }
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

    /// The roads ahead of `p` on the way to `q`, and the way back: miles to each junction.
    private func bothWays(_ p: GeoPoint, _ q: GeoPoint, limit: Double) -> (edge: Int, front: [Int: Double], back: [Int: Double], along: Double, towardB: Bool)? {
        // The road under the truck: the edge whose shape passes nearest both points.
        func off(_ e: Int) -> Double {
            zip(edges[e].shape, edges[e].shape.dropFirst()).map { a, b in max(Self.off(p, a, b), Self.off(q, a, b)) }.min() ?? .infinity
        }
        guard let e = edges.indices.min(by: { off($0) < off($1) }) else { return nil }
        let E = edges[e]
        func share(_ x: GeoPoint) -> Double {
            var run = 0.0, best = (Double.infinity, 0.0)
            for (a, b) in zip(E.shape, E.shape.dropFirst()) {
                let d = Self.off(x, a, b)
                if d < best.0 { best = (d, run + min(Geo.distanceMiles(a, x), Geo.distanceMiles(a, b))) }
                run += Geo.distanceMiles(a, b)
            }
            return run > 0 ? min(1, best.1 / run) : 0
        }
        let at = share(p) * E.miles, towardB = share(q) * E.miles >= at
        return (e, ways(towardB ? [E.b: E.miles - at] : [E.a: at], not: e, limit: limit).miles,
                ways(towardB ? [E.a: at] : [E.b: E.miles - at], not: e, limit: limit).miles, at, towardB)
    }

    /// Usable stations ahead, nearer than turning around for them, with their miles.
    private func gasAhead(_ w: (edge: Int, front: [Int: Double], back: [Int: Double], along: Double, towardB: Bool), slack: Double = 1, usable: (String, Double) -> Bool) -> [(Double, String)] {
        var out: [(Double, String)] = []
        for (k, list) in gas {
            for s in list {
                func via(_ m: [Int: Double]) -> Double {
                    min((m[edges[k].a] ?? .infinity) + s.along, (m[edges[k].b] ?? .infinity) + edges[k].miles - s.along) + s.off
                }
                let x: Double
                if k == w.edge {
                    guard (s.along >= w.along) == w.towardB else { continue }
                    x = abs(s.along - w.along) + s.off
                } else {
                    x = via(w.front)
                    guard x < via(w.back) * slack else { continue }
                }
                if x < .infinity, usable(s.id, x) { out.append((x, s.id)) }
            }
        }
        return out.sorted { $0.0 < $1.0 }
    }

    /// What's wrong with saying there's no gas for `claim` miles past the point `after` miles ahead. `open`: "at least".
    func problem(_ p: GeoPoint, toward q: GeoPoint, after: Double, claim: Double, open: Bool, usable: (String, Double) -> Bool) -> String? {
        guard let w = bothWays(p, q, limit: after + claim + 40) else { return "not on a road" }
        if let g = gasAhead(w, usable: usable).first(where: { $0.0 > after + 0.7 }), g.0 + 3 < after + claim {
            return String(format: "%@ is %.0f mi ahead by another road", g.1, g.0)
        }
        guard open else { return nil }
        if let d = ends.compactMap({ w.front[$0] }).min(), d + 3 < after + claim { return String(format: "the files end %.0f mi ahead", d) }
        let far = w.front.values.max() ?? 0
        return far + 3 < after + claim ? String(format: "the roads end %.0f mi ahead", far) : nil
    }

    /// What keeps a claim from being made: gas down any road ahead, nearer than turning around for it, or a road that
    /// leaves the files.
    func sideGas(_ p: GeoPoint, toward q: GeoPoint, under limit: Double, usable: (String, Double) -> Bool) -> String? {
        guard let w = bothWays(p, q, limit: limit + 10) else { return nil }
        if let g = gasAhead(w, usable: usable).first, g.0 < limit { return String(format: "%@ is %.0f mi ahead by another road", g.1, g.0) }
        if let d = ends.compactMap({ w.front[$0] }).min(), d < limit { return String(format: "the files end %.0f mi ahead", d) }
        // The app also counts gas ahead when driving on is up to a quarter longer than turning around (`FuelGraph.detour`).
        // Counted apart: on the route itself such a gap gets no warning.
        if let g = gasAhead(w, slack: FuelGraph.detour, usable: usable).first, g.0 < limit { return String(format: "way round: %@ is %.0f mi ahead", g.1, g.0) }
        return nil
    }

    private static func off(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> Double {
        let A = Geo.project(a, origin: p), B = Geo.project(b, origin: p), dx = B.x - A.x, dy = B.y - A.y, l = dx * dx + dy * dy
        let t = l > 0 ? max(0, min(1, -(A.x * dx + A.y * dy) / l)) : 0
        return hypot(A.x + t * dx, A.y + t * dy)
    }
}
