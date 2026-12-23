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
        /// Where the road data runs out ahead (a state line with no file for the next state). Past this many miles
        /// nothing is known.
        public var dataEndsMiles: Double?
        /// How far the search went.
        public var searchedMiles: Double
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
                    if let hit, hit.off <= within, hit.off < best?.off ?? .infinity {
                        best = Snap(edge: e, along: run > 0 ? hit.at / run * em[e] : 0, off: hit.off, bearing: hit.brg)
                    }
                }
            }
        }
        return best
    }

    static func turn(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }

    /// Everything ahead: from the road you're on, without turning around, within 60° of the way you're heading (the
    /// first mile: 90°). Nil when no main road is within 3 miles.
    public func ahead(from p: GeoPoint, heading: Double, maxMiles: Double = 120) -> Ahead? {
        guard let s = nearest(p, within: 3) else { return nil }
        func isAhead(_ q: GeoPoint, within: Double = 60) -> Bool {
            let d = Geo.distanceMiles(p, q)
            return d < 0.05 || Self.turn(Geo.bearing(from: p, to: q), heading) <= (d < 1 ? 90 : within)
        }
        var dist: [Int: Double] = [:]
        var heap = MinHeap()
        var found: [String: Double] = [:]
        var dataEnd: Double?

        func offer(_ st: OnEdge, _ d: Double) {
            let total = d + st.off
            guard total <= maxMiles, isAhead(st.point) else { return }
            if total < found[st.id] ?? .infinity { found[st.id] = total }
        }
        func push(_ n: Int, _ d: Double) {
            if d <= maxMiles, d < dist[n] ?? .infinity { dist[n] = d; heap.push(d, n) }
        }
        /// Enters edge `e` at `along`, `d` miles from you, going both ways (or only one).
        func enter(_ e: Int, _ along: Double, _ d: Double, towardA: Bool = true, towardB: Bool = true) {
            for st in onEdge[e] ?? [] where (st.along <= along && towardA) || (st.along >= along && towardB) {
                offer(st, d + abs(st.along - along))
            }
            if towardA { push(Int(ea[e]), d + along) }
            if towardB { push(Int(eb[e]), d + em[e] - along) }
        }

        let onRoad = s.off <= 0.12
        if onRoad {
            let forward = Self.turn(s.bearing, heading) <= 90
            enter(s.edge, s.along, 0, towardA: !forward, towardB: forward)
        } else {
            enter(s.edge, s.along, s.off * 1.3)
        }
        while let (d, n) = heap.pop() {
            guard d <= dist[n] ?? .infinity else { continue }
            // Roads that leave the state off to the side don't count: only the ones about where you're going.
            if ends.contains(n), isAhead(node[n], within: 30) { dataEnd = min(dataEnd ?? .infinity, d) }
            for st in stitches[n] ?? [] { enter(st.edge, st.along, d) }
            for e32 in adj[n] {
                let e = Int(e32)
                if e == s.edge && onRoad { continue }        // that would be turning around
                let fromA = Int(ea[e]) == n
                for st in onEdge[e] ?? [] { offer(st, d + (fromA ? st.along : em[e] - st.along)) }
                push(Int(fromA ? eb[e] : ea[e]), d + em[e])
            }
        }
        return Ahead(stations: found.map { Found(stationID: $0.key, miles: $0.value) }.sorted { ($0.miles, $0.stationID) < ($1.miles, $1.stationID) },
                     dataEndsMiles: dataEnd, searchedMiles: maxMiles)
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
