import Foundation
import StormRadioCore

/// One state's main roads with the gas stations on them (`places-<st>-fuelgraph.json`, written by
/// data/pipelines/places/fuelgraph.py).
public struct FuelGraphFile: Codable, Sendable {
    public static let formatName = "ultimate-chase-fuelgraph"
    public var format: String
    public var version: Int
    public var state: String
    public var dataVersion: String
    public var lat: [Int], lon: [Int]
    public var end: [Int]
    public var a: [Int], b: [Int], m: [Int], n: [Int], g: [Int]
    public var sid: [String], se: [Int], sm: [Int], so: [Int]

    public enum ReadError: Error, Equatable { case wrongFormat, newerVersion(Int), broken }

    public static func read(_ data: Data) throws -> FuelGraphFile {
        let f = try JSONDecoder().decode(FuelGraphFile.self, from: data)
        guard f.format == formatName else { throw ReadError.wrongFormat }
        guard f.version <= 1 else { throw ReadError.newerVersion(f.version) }
        let nodes = f.lat.count, edges = f.a.count
        guard f.lon.count == nodes, [f.b.count, f.m.count, f.n.count].allSatisfy({ $0 == edges }),
              f.n.allSatisfy({ $0 >= 0 }), f.g.count == 2 * f.n.reduce(0, +),
              (f.a + f.b + f.end).allSatisfy({ $0 >= 0 && $0 < nodes }),
              [f.se.count, f.sm.count, f.so.count].allSatisfy({ $0 == f.sid.count }),
              f.se.allSatisfy({ $0 >= 0 && $0 < edges }) else { throw ReadError.broken }
        return f
    }
}

/// The road graph of every downloaded state, joined at the state lines, for "what gas is ahead of me".
public final class FuelGraph: @unchecked Sendable {
    public struct Found: Hashable, Sendable {
        public var stationID: String
        /// Miles by road.
        public var miles: Double
    }

    public struct Ahead: Sendable {
        /// Stations ahead by road, nearest first.
        public var stations: [Found]
        /// Stations you'd have to turn around for, by road, nearest first.
        public var behind: [Found] = []
        /// Where the road data runs out ahead (a state line with no file for the next state). Past this many miles
        /// nothing is known.
        public var dataEndsMiles: Double?
        /// The nearest such place down any road ahead, even one you'd reach sooner by turning around. "No gas for at least
        /// 118 miles" is only true up to here.
        public var anyEndMiles: Double?
        /// The same for the way back.
        public var dataEndsBehindMiles: Double?
        /// How far the search really got: less than asked when every road ahead ends.
        public var searchedMiles: Double
        /// Every road ahead in the files ends within `searchedMiles`. The real road may well go on as a smaller one that
        /// isn't in them, so nothing can be said about what's past it.
        public var roadsEnd = false
    }

    struct OnEdge { var id: String; var along: Double; var off: Double; var point: GeoPoint }
    struct Stitch { var edge: Int; var along: Double }

    public private(set) var states: [String] = []
    private var node: [GeoPoint] = []
    private var ea: [Int32] = [], eb: [Int32] = [], em: [Double] = []
    private var shape: [[GeoPoint]] = []
    private var adj: [[Int32]] = []
    private var onEdge: [Int: [OnEdge]] = [:]
    private var stitches: [Int: [Stitch]] = [:]
    private var ends: Set<Int> = []
    private var grid: [Int: [Int32]] = [:]
    private var edgeState: [Int16] = []

    static let cell = 0.05
    static func key(_ lat: Double, _ lon: Double) -> Int { Int(floor(lat / cell)) * 100_000 + Int(floor(lon / cell)) }

    public var isEmpty: Bool { em.isEmpty }
    public var edgeCount: Int { em.count }
    /// State-line ends with no road on the other side in the downloaded files.
    public var openEnds: Int { ends.count }

    public init(_ files: [FuelGraphFile]) {
        for f in files {
            let base = node.count, ebase = em.count
            states.append(f.state)
            var la = 0, lo = 0
            for i in f.lat.indices {
                la += f.lat[i]; lo += f.lon[i]
                node.append(GeoPoint(lat: Double(la) / 1e5, lon: Double(lo) / 1e5))
            }
            var g = 0
            for i in f.a.indices {
                let a = base + f.a[i], b = base + f.b[i]
                var pts = [node[a]]
                var y = Int((node[a].lat * 1e5).rounded()), x = Int((node[a].lon * 1e5).rounded())
                for _ in 0..<f.n[i] {
                    y += f.g[g]; x += f.g[g + 1]; g += 2
                    pts.append(GeoPoint(lat: Double(y) / 1e5, lon: Double(x) / 1e5))
                }
                pts.append(node[b])
                ea.append(Int32(a)); eb.append(Int32(b)); em.append(Double(f.m[i]) / 1609.344)
                shape.append(pts)
                edgeState.append(Int16(states.count - 1))
            }
            for i in f.sid.indices {
                let e = ebase + f.se[i], along = Double(f.sm[i]) / 1609.344
                onEdge[e, default: []].append(OnEdge(id: f.sid[i], along: along, off: Double(f.so[i]) / 1609.344, point: point(on: e, along: along)))
            }
            for n in f.end { ends.insert(base + n) }
        }
        adj = [[Int32]](repeating: [], count: node.count)
        for e in em.indices {
            adj[Int(ea[e])].append(Int32(e))
            if ea[e] != eb[e] { adj[Int(eb[e])].append(Int32(e)) }
            var keys = Set<Int>()
            for (p, q) in zip(shape[e], shape[e].dropFirst()) {
                let steps = max(1, Int(max(abs(p.lat - q.lat), abs(p.lon - q.lon)) / (Self.cell / 2)) + 1)
                for k in 0...steps {
                    let f = Double(k) / Double(steps)
                    keys.insert(Self.key(p.lat + (q.lat - p.lat) * f, p.lon + (q.lon - p.lon) * f))
                }
            }
            for k in keys { grid[k, default: []].append(Int32(e)) }
        }
        // Join the states: a road that ends at the line continues on the same road in the next state's file.
        if states.count > 1 {
            for n in ends {
                guard let own = adj[n].first.map({ edgeState[Int($0)] }),
                      let hit = nearest(node[n], within: 0.06, where: { self.edgeState[$0] != own }) else { continue }
                stitches[n] = [Stitch(edge: hit.edge, along: hit.along)]
            }
            ends.subtract(stitches.keys)
        }
    }

    /// The point `along` miles down an edge.
    private func point(on e: Int, along: Double) -> GeoPoint {
        let pts = shape[e]
        let total = zip(pts, pts.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) }
        var left = em[e] > 0 ? along / em[e] * total : 0
        for (p, q) in zip(pts, pts.dropFirst()) {
            let d = Geo.distanceMiles(p, q)
            if left <= d, d > 0 {
                let f = left / d
                return GeoPoint(lat: p.lat + (q.lat - p.lat) * f, lon: p.lon + (q.lon - p.lon) * f)
            }
            left -= d
        }
        return pts[pts.count - 1]
    }

    struct Snap { var edge: Int; var along: Double; var off: Double; var bearing: Double }

    /// The nearest road point within `within` miles.
    func nearest(_ p: GeoPoint, within: Double, where ok: (Int) -> Bool = { _ in true }) -> Snap? {
        var best: Snap?
        let r = Int((within / 69 / Self.cell).rounded(.up)), rx = Int((within / 45 / Self.cell).rounded(.up))
        var seen = Set<Int32>()
        for i in -r...r {
            for j in -rx...rx {
                for e32 in grid[Self.key(p.lat + Double(i) * Self.cell, p.lon + Double(j) * Self.cell)] ?? [] where seen.insert(e32).inserted {
                    let e = Int(e32)
                    guard ok(e) else { continue }
                    if let s = snap(p, to: e), s.off <= within, s.off < best?.off ?? .infinity { best = s }
                }
            }
        }
        return best
    }

    /// The point of one road nearest to `p`.
    private func snap(_ p: GeoPoint, to e: Int) -> Snap? {
        var run = 0.0
        var hit: (off: Double, at: Double, brg: Double)?
        let pts = shape[e]
        for (a, b) in zip(pts, pts.dropFirst()) {
            let A = Geo.project(a, origin: p), B = Geo.project(b, origin: p)
            let dx = B.x - A.x, dy = B.y - A.y, len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(A.x * dx + A.y * dy) / len2)) : 0
            let off = hypot(A.x + t * dx, A.y + t * dy), len = len2.squareRoot()
            if off < hit?.off ?? .infinity { hit = (off, run + t * len, atan2(dx, dy) * 180 / .pi) }
            run += len
        }
        return hit.map { Snap(edge: e, along: run > 0 ? $0.at / run * em[e] : 0, off: $0.off, bearing: $0.brg) }
    }

    static func turn(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }

    /// The road you're on: the nearest one that runs the way you're driving, so a crossroad under the truck doesn't
    /// win over the highway.
    private func roadUnder(_ p: GeoPoint, heading: Double) -> (snap: Snap, sure: Bool)? {
        guard let near = nearest(p, within: 3) else { return nil }
        guard near.off <= Self.onRoadMiles else { return (near, false) }
        func across(_ s: Snap) -> Double { let t = Self.turn(s.bearing, heading); return min(t, 180 - t) }
        if across(near) <= 30 { return (near, true) }
        var best = near, bestCost = near.off + Self.onRoadMiles * across(near) / 90
        for e in edgesNear(p) where e != near.edge {
            guard let s = snap(p, to: e), s.off <= Self.onRoadMiles else { continue }
            let cost = s.off + Self.onRoadMiles * across(s) / 90
            if cost < bestCost { best = s; bestCost = cost }
        }
        return (best, across(best) <= 50)
    }

    static let onRoadMiles = 0.12

    private func edgesNear(_ p: GeoPoint) -> Set<Int> {
        var out = Set<Int>()
        for i in -1...1 { for j in -1...1 {
            for e in grid[Self.key(p.lat + Double(i) * Self.cell, p.lon + Double(j) * Self.cell)] ?? [] { out.insert(Int(e)) }
        } }
        return out
    }

    /// Something is ahead when the way there by road starts forward. Going forward may be a bit longer than turning
    /// around would be (a winding road, two highways to the same town), but not a lot: around the block and back is
    /// behind you.
    static let detour = 1.25

    /// Every station and every end of the data by road, sorted into ahead of you and behind you. There's no guess about
    /// which way you'll turn: a station down any road ahead counts as ahead. When it isn't clear which way you're going
    /// on the road (a parking lot, a crossroad), everything counts as ahead. Nil when no main road is within 3 miles.
    public func ahead(from p: GeoPoint, heading: Double, maxMiles: Double = 120) -> Ahead? {
        guard let (s, sure) = roadUnder(p, heading: heading) else { return nil }
        let start = sure ? 0 : s.off * 1.3
        let a = Int(ea[s.edge]), b = Int(eb[s.edge])
        let toA = (node: a, miles: start + s.along), toB = (node: b, miles: start + em[s.edge] - s.along)
        guard sure else {
            let r = reach([toA, toB], onStart: s, side: 0, at: start, maxMiles: maxMiles)
            return Ahead(stations: Self.sorted(r.stations), behind: [], dataEndsMiles: r.ends.values.min(), anyEndMiles: r.ends.values.min(),
                         searchedMiles: min(maxMiles, r.reached), roadsEnd: !r.cut)
        }
        let towardB = Self.turn(s.bearing, heading) <= 90
        // A little farther back than forward, so nothing is missed at the edge of the search.
        let f = reach([towardB ? toB : toA], onStart: s, side: towardB ? 1 : -1, at: 0, maxMiles: maxMiles * Self.detour)
        let r = reach([towardB ? toA : toB], onStart: s, side: towardB ? -1 : 1, at: 0, maxMiles: maxMiles)
        func isAhead(_ forward: Double, _ back: Double?) -> Bool { forward <= (back ?? .infinity) * Self.detour }
        let front = f.stations.filter { $0.value <= maxMiles && isAhead($0.value, r.stations[$0.key]) }
        let back = r.stations.filter { front[$0.key] == nil }
        let end = f.ends.filter { $0.value <= maxMiles && isAhead($0.value, r.ends[$0.key]) }.values.min()
        return Ahead(stations: Self.sorted(front), behind: Self.sorted(back), dataEndsMiles: end, anyEndMiles: f.ends.values.min(),
                     dataEndsBehindMiles: r.ends.values.min(), searchedMiles: min(maxMiles, f.reached),
                     roadsEnd: !f.cut && f.reached < maxMiles)
    }

    private static func sorted(_ d: [String: Double]) -> [Found] {
        d.map { Found(stationID: $0.key, miles: $0.value) }.sorted { ($0.miles, $0.stationID) < ($1.miles, $1.stationID) }
    }

    /// Road miles from the start to every station and data end. `side`: which part of the start road counts (1 toward
    /// its end, -1 toward its beginning, 0 both). It never comes back over the start road.
    private func reach(_ seeds: [(node: Int, miles: Double)], onStart s: Snap, side: Int, at start: Double,
                       maxMiles: Double) -> (stations: [String: Double], ends: [Int: Double], reached: Double, cut: Bool) {
        var reached = 0.0, cut = false            // the farthest point got to, and whether a road went on past `maxMiles`
        var dist: [Int: Double] = [:], found: [String: Double] = [:], end: [Int: Double] = [:]
        var heap = MinHeap()
        // Each junction once: where two states' roads end on each other, rounding makes the way there and back a hair
        // shorter than nothing, and the search would go round forever.
        var done = Set<Int>()
        func offer(_ st: OnEdge, _ d: Double) {
            let total = d + st.off
            if total <= maxMiles, total < found[st.id] ?? .infinity { found[st.id] = total }
        }
        func push(_ n: Int, _ d: Double) {
            guard d <= maxMiles else { cut = true; reached = maxMiles; return }
            reached = max(reached, d)
            if !done.contains(n), d < dist[n] ?? .infinity { dist[n] = d; heap.push(d, n) }
        }
        for st in onEdge[s.edge] ?? [] where side == 0 || (st.along - s.along) * Double(side) >= 0 {
            offer(st, start + abs(st.along - s.along))
        }
        for x in seeds { push(x.node, x.miles) }
        while let (d, n) = heap.pop() {
            guard done.insert(n).inserted else { continue }
            if ends.contains(n) { end[n] = d }
            for st in stitches[n] ?? [] where st.edge != s.edge {
                for x in onEdge[st.edge] ?? [] { offer(x, d + abs(x.along - st.along)) }
                push(Int(ea[st.edge]), d + st.along)
                push(Int(eb[st.edge]), d + max(0, em[st.edge] - st.along))
            }
            for e32 in adj[n] {
                let e = Int(e32)
                if e == s.edge { continue }
                let fromA = Int(ea[e]) == n
                for st in onEdge[e] ?? [] { offer(st, d + (fromA ? st.along : em[e] - st.along)) }
                push(Int(fromA ? eb[e] : ea[e]), d + em[e])
            }
        }
        return (found, end, reached, cut)
    }

    /// A small binary heap of (distance, node).
    struct MinHeap {
        private var items: [(Double, Int)] = []

        mutating func push(_ d: Double, _ n: Int) {
            items.append((d, n))
            var i = items.count - 1
            while i > 0, items[i].0 < items[(i - 1) / 2].0 {
                items.swapAt(i, (i - 1) / 2)
                i = (i - 1) / 2
            }
        }

        mutating func pop() -> (Double, Int)? {
            guard let top = items.first else { return nil }
            let last = items.removeLast()
            guard !items.isEmpty else { return top }
            items[0] = last
            var i = 0
            while true {
                let l = 2 * i + 1, r = l + 1
                var m = i
                if l < items.count, items[l].0 < items[m].0 { m = l }
                if r < items.count, items[r].0 < items[m].0 { m = r }
                if m == i { return top }
                items.swapAt(i, m)
                i = m
            }
        }
    }
}
