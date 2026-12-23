import Foundation
import StormRadioCore

/// The roads of one or more downloaded states as one searchable network. Roads that cross a state line are joined, so
/// a route can start in Grand Forks and end in Minnesota. Built off the main thread, then only read.
public final class RoadNetwork: @unchecked Sendable {
    public struct Loaded: Hashable, Sendable {
        public var state: String
        public var dataVersion: String
    }

    public let states: [Loaded]
    public let rivers: [RoadGraph.River]
    public var nodeCount: Int { nodeLat.count }
    public var edgeCount: Int { edgeA.count }

    let nodeLat: [Int32], nodeLon: [Int32]
    /// The road goes on past this node in a state that isn't loaded.
    let openEnd: [Bool]
    let edgeA: [Int32], edgeB: [Int32]
    let edgeMeters: [Float]
    let edgeWay: [UInt32]
    private(set) var edgeFlags: [UInt32]
    /// Which file a road came from: edges below fileEnds[0] are the first's, and so on.
    private let fileEnds: [Int]
    let edgeSurface: [UInt8], edgeKind: [UInt8], edgeSpeed: [UInt8]
    private let edgeName: [Int32]
    private let shapeStart: [Int32]
    private let shapeLat: [Int32], shapeLon: [Int32]
    private let names: [String]
    /// Name → its highway numbers ("Gateway Drive (US 2)" → US2). Only names with one.
    private let highwaysOfName: [Int32: [String]]
    /// "US81" → its pieces.
    private let byHighway: [String: [Int32]]
    /// Edges at node n: adjacent[start[n]..<start[n+1]].
    let start: [Int32], adjacent: [Int32]

    /// Grid cells of `cell` degrees → edges passing through, as sorted (cell, edge) pairs.
    private let gridCells: [Int64], gridEdges: [Int32]
    private static let cell = 0.02

    public init(_ graphs: [RoadGraph]) {
        states = graphs.map { Loaded(state: $0.state, dataVersion: $0.dataVersion) }
        rivers = graphs.flatMap(\.rivers)
        let totalN = graphs.reduce(0) { $0 + $1.nodeCount }, totalE = graphs.reduce(0) { $0 + $1.edgeCount }
        var la: [Int32] = [], lo: [Int32] = [], open: [Bool] = []
        la.reserveCapacity(totalN); lo.reserveCapacity(totalN); open.reserveCapacity(totalN)
        var a: [Int32] = [], b: [Int32] = [], meters: [Float] = [], name: [Int32] = [], shape: [Int32] = [0]
        var keys: [Int32: [String]] = [:]
        a.reserveCapacity(totalE); b.reserveCapacity(totalE); meters.reserveCapacity(totalE); name.reserveCapacity(totalE)
        shape.reserveCapacity(totalE + 1)
        var way: [UInt32] = [], flags: [UInt32] = [], surface: [UInt8] = [], kind: [UInt8] = [], speed: [UInt8] = []
        var sLat: [Int32] = [], sLon: [Int32] = [], allNames: [String] = []

        // The same map point has exactly the same position in both states' files, so roads are joined there. Only points
        // at or past a state line can be in two files.
        func key(_ y: Int32, _ x: Int32) -> Int64 { Int64(y) << 32 | Int64(UInt32(bitPattern: x)) }
        var atLine = Set<Int64>()
        if graphs.count > 1 {
            for g in graphs { for i in 0..<g.nodeCount where g.nodeFlags[i] & 1 != 0 { atLine.insert(key(g.nodeLat[i], g.nodeLon[i])) } }
        }
        var joined: [Int64: Int32] = [:]
        for g in graphs {
            var index = [Int32](repeating: 0, count: g.nodeCount)
            for i in 0..<g.nodeCount {
                let past = g.nodeFlags[i] & 1 != 0
                let k = graphs.count > 1 ? key(g.nodeLat[i], g.nodeLon[i]) : 0
                if graphs.count > 1, atLine.contains(k) {
                    if let old = joined[k] {
                        index[i] = old
                        // In both files: it only stays open if both say the road leaves them there.
                        open[Int(old)] = open[Int(old)] && past
                        continue
                    }
                    joined[k] = Int32(la.count)
                }
                // A road into Canada isn't a way on.
                let goesOn = past && CanadaBorder.miles(GeoPoint(lat: Double(g.nodeLat[i]) / 1e7, lon: Double(g.nodeLon[i]) / 1e7)) > CanadaBorder.near
                index[i] = Int32(la.count)
                la.append(g.nodeLat[i]); lo.append(g.nodeLon[i]); open.append(goesOn)
            }
            let nameBase = Int32(allNames.count), shapeBase = Int32(sLat.count)
            allNames += g.names
            for (i, n) in g.names.enumerated() {
                let k = RoadKeys.highways(in: n, state: g.state)
                if !k.isEmpty { keys[nameBase + Int32(i)] = k }
            }
            for i in 0..<g.edgeCount {
                a.append(index[Int(g.edgeA[i])]); b.append(index[Int(g.edgeB[i])])
                meters.append(Float(g.edgeLength[i]) / 10)
                name.append(nameBase + Int32(g.edgeName[i]))
                shape.append(shapeBase + Int32(g.shapeStart[i + 1]))
            }
            way += g.edgeWay; flags += g.edgeFlags; surface += g.edgeSurface; kind += g.edgeKind; speed += g.edgeSpeed
            sLat += g.shapeLat; sLon += g.shapeLon
        }
        nodeLat = la; nodeLon = lo; openEnd = open
        edgeA = a; edgeB = b; edgeMeters = meters; edgeName = name; shapeStart = shape
        edgeWay = way; edgeFlags = flags; edgeSurface = surface; edgeKind = kind; edgeSpeed = speed
        shapeLat = sLat; shapeLon = sLon; names = allNames
        var by: [String: [Int32]] = [:]
        for (i, n) in name.enumerated() { for k in keys[n] ?? [] { by[k, default: []].append(Int32(i)) } }
        highwaysOfName = keys; byHighway = by

        var count = [Int32](repeating: 0, count: la.count + 1)
        for i in a.indices { count[Int(a[i]) + 1] += 1; if a[i] != b[i] { count[Int(b[i]) + 1] += 1 } }
        for i in 1..<max(1, count.count) { count[i] += count[i - 1] }
        var fill = count, adj = [Int32](repeating: 0, count: Int(count.last ?? 0))
        for i in a.indices {
            adj[Int(fill[Int(a[i])])] = Int32(i); fill[Int(a[i])] += 1
            if a[i] != b[i] { adj[Int(fill[Int(b[i])])] = Int32(i); fill[Int(b[i])] += 1 }
        }
        start = count; adjacent = adj

        // Search grid: every edge goes in the cells its segments' boxes touch.
        var pairs: [(cell: Int64, edge: Int32)] = []
        pairs.reserveCapacity(a.count * 2)
        for i in a.indices {
            var last = Int64.min
            func add(_ y0: Int32, _ x0: Int32, _ y1: Int32, _ x1: Int32) {
                let r0 = Self.row(min(y0, y1)), r1 = Self.row(max(y0, y1)), c0 = Self.row(min(x0, x1)), c1 = Self.row(max(x0, x1))
                for r in r0...r1 { for c in c0...c1 {
                    let k = r * 100_000 + c
                    if k != last { pairs.append((k, Int32(i))); last = k }
                } }
            }
            var py = la[Int(a[i])], px = lo[Int(a[i])]
            for s in Int(shape[i])..<Int(shape[i + 1]) { add(py, px, sLat[s], sLon[s]); py = sLat[s]; px = sLon[s] }
            add(py, px, la[Int(b[i])], lo[Int(b[i])])
        }
        pairs.sort { ($0.cell, $0.edge) < ($1.cell, $1.edge) }
        gridCells = pairs.map(\.cell); gridEdges = pairs.map(\.edge)
        var ends: [Int] = []
        for g in graphs { ends.append((ends.last ?? 0) + g.edgeCount) }
        fileEnds = ends
        // Your own marks are written into each state's file separately.
        let marks: RoadFlags = [.closed, .impassableWhenWet]
        if graphs.count > 1 {
            for e in edgeFlags.indices where edgeFlags[e] & marks.rawValue != 0 {
                for c in copies(of: e) { edgeFlags[c] |= edgeFlags[e] & marks.rawValue }
            }
        }
    }

    func file(_ e: Int) -> Int { fileEnds.firstIndex { e < $0 } ?? 0 }

    // MARK: Roads in two files

    /// The same road from another state's file: on the same ground, along it, and the same way if it's one-way. The two
    /// may be cut into different pieces, so there can be several.
    func copies(of e: Int) -> [Int] {
        guard fileEnds.count > 1 else { return [] }
        let mine = line(edge: e), f = file(e)
        guard let b = Geo.bounds(mine) else { return [] }
        let kx = 111_320 * cos(b.minLat * .pi / 180), ky = 110_574.0
        func samples(_ l: [GeoPoint]) -> [GeoPoint] { [0.1, 0.3, 0.5, 0.7, 0.9].map { Router.part(l, from: $0, to: 1)[0] } }
        /// Nearest place on a line: meters away, and the line's direction there.
        func nearest(_ p: GeoPoint, _ l: [GeoPoint]) -> (meters: Double, bearing: Double) {
            var best = (meters: Double.infinity, bearing: 0.0)
            for i in 1..<l.count {
                let ax = (l[i - 1].lon - p.lon) * kx, ay = (l[i - 1].lat - p.lat) * ky
                let dx = (l[i].lon - l[i - 1].lon) * kx, dy = (l[i].lat - l[i - 1].lat) * ky, l2 = dx * dx + dy * dy
                guard l2 > 0 else { continue }
                let t = max(0, min(1, -(ax * dx + ay * dy) / l2)), d = hypot(ax + t * dx, ay + t * dy)
                if d < best.meters { best = (d, atan2(dx, dy) * 180 / .pi) }
            }
            return best
        }
        func covers(_ a: [GeoPoint], _ b: [GeoPoint]) -> Bool { samples(b).filter { nearest($0, a).meters < 4 }.count >= 3 }
        return edges(south: b.minLat, west: b.minLon, north: b.maxLat, east: b.maxLon).filter { o in
            guard file(o) != f else { return false }
            let theirs = line(edge: o)
            guard covers(mine, theirs) || covers(theirs, mine) else { return false }
            // The two sides of a divided highway are farther apart than that, but be sure.
            let one: RoadFlags = [.onewayForward, .onewayBack]
            guard !flags(edge: e).isDisjoint(with: one), !flags(edge: o).isDisjoint(with: one) else { return true }
            let (short, long, s, l) = miles(edge: e) <= miles(edge: o) ? (mine, theirs, e, o) : (theirs, mine, o, e)
            let m = Router.part(short, from: 0.5, to: 1), way = Geo.bearing(from: m[0], to: m[1])
            func turned(_ x: Int, _ b: Double) -> Double { flags(edge: x).contains(.onewayBack) ? b + 180 : b }
            return cos((turned(s, way) - turned(l, nearest(m[0], long).bearing)) * .pi / 180) > 0
        }
    }

    /// These roads and their copies in other states' files.
    func withCopies(_ edges: Set<Int>) -> Set<Int> {
        guard fileEnds.count > 1 else { return edges }
        return edges.reduce(into: edges) { $0.formUnion(copies(of: $1)) }
    }

    private static func row(_ v: Int32) -> Int64 { Int64((Double(v) / 1e7 / cell).rounded(.down)) }

    // MARK: Reading roads

    public func point(node: Int) -> GeoPoint { GeoPoint(lat: Double(nodeLat[node]) / 1e7, lon: Double(nodeLon[node]) / 1e7) }

    /// "US 81", "16th Avenue Northeast", or "" when the map has no name.
    public func name(edge: Int) -> String { names[Int(edgeName[edge])] }
    /// The highway numbers it carries (see `RoadKeys`), [] for streets and county roads.
    public func highways(edge: Int) -> [String] { highwaysOfName[edgeName[edge]] ?? [] }
    func plainNames(edge: Int) -> [String] { RoadKeys.plainNames(name(edge: edge)) }
    public func surface(edge: Int) -> RoadSurface { RoadSurface(rawValue: edgeSurface[edge]) ?? .unknown }
    public func kind(edge: Int) -> RoadKind { RoadKind(rawValue: edgeKind[edge]) ?? .road }
    public func flags(edge: Int) -> RoadFlags { RoadFlags(rawValue: edgeFlags[edge]) }
    public func postedMPH(edge: Int) -> Int? { edgeSpeed[edge] == 0 ? nil : Int(edgeSpeed[edge]) }
    public func miles(edge: Int) -> Double { Double(edgeMeters[edge]) / 1609.344 }
    public func way(edge: Int) -> Int64 { Int64(edgeWay[edge]) }

    /// The road's shape from end a to end b.
    public func line(edge: Int) -> [GeoPoint] {
        var out = [point(node: Int(edgeA[edge]))]
        for s in Int(shapeStart[edge])..<Int(shapeStart[edge + 1]) {
            out.append(GeoPoint(lat: Double(shapeLat[s]) / 1e7, lon: Double(shapeLon[s]) / 1e7))
        }
        out.append(point(node: Int(edgeB[edge])))
        return out
    }

    // MARK: Junctions

    /// The junctions (or road ends) at a road piece's two ends. `line(edge:)` runs from `a` to `b`.
    public func ends(edge: Int) -> (a: Int, b: Int) { (Int(edgeA[edge]), Int(edgeB[edge])) }
    /// The junction at the other end of a road piece.
    public func node(across edge: Int, from node: Int) -> Int { other(edge, from: node) }

    /// One road leaving a junction.
    public struct Exit: Hashable, Sendable {
        public var edge: Int
        /// The junction it leads to.
        public var to: Int
        /// The way it leaves, degrees.
        public var heading: Double
        /// You may drive it this way (not against a one-way).
        public var allowed: Bool
        /// Driven a → b.
        public var forward: Bool
    }

    /// Every road at a junction. Whether you'd want to use one is `RoadConditions.blocked`.
    public func exits(node: Int) -> [Exit] {
        edges(at: node).map { e32 in
            let e = Int(e32), forward = Int(edgeA[e]) == node, f = flags(edge: e)
            var l = line(edge: e)
            if !forward { l.reverse() }
            // The direction right at the junction, not of the whole piece.
            let next = l.dropFirst().first { Geo.distanceMiles(l[0], $0) > 0.01 } ?? l[l.count - 1]
            return Exit(edge: e, to: other(e, from: node), heading: Geo.bearing(from: l[0], to: next),
                        allowed: !f.contains(forward ? .onewayBack : .onewayForward), forward: forward)
        }
    }

    /// The nearest junction or road end.
    public func nearestNode(to p: GeoPoint, meters: Double = 400) -> Int? {
        let dy = meters / 110_574, dx = dy / cos(p.lat * .pi / 180)
        var best: (Int, Double)?
        for e in edges(south: p.lat - dy, west: p.lon - dx, north: p.lat + dy, east: p.lon + dx) {
            for n in [Int(edgeA[e]), Int(edgeB[e])] {
                let d = Geo.distanceMiles(p, point(node: n)) * 1609.344
                if d <= meters, d < (best?.1 ?? .infinity) { best = (n, d) }
            }
        }
        return best?.0
    }

    /// Pieces of a numbered highway with an end (or, for long ones, a chance of a part) in the box.
    func edges(key: String, in b: (south: Double, west: Double, north: Double, east: Double)) -> [Int] {
        (byHighway[key] ?? []).compactMap { e32 in
            let e = Int(e32), n = Int(edgeA[e]), reach = Double(edgeMeters[e]) / 110_574, wide = reach * 1.6
            let y = Double(nodeLat[n]) / 1e7, x = Double(nodeLon[n]) / 1e7
            return y > b.south - reach && y < b.north + reach && x > b.west - wide && x < b.east + wide ? e : nil
        }
    }

    func edges(at node: Int) -> ArraySlice<Int32> { adjacent[Int(start[node])..<Int(start[node + 1])] }
    func other(_ edge: Int, from node: Int) -> Int { Int(edgeA[edge]) == node ? Int(edgeB[edge]) : Int(edgeA[edge]) }

    // MARK: Finding the road at a place

    public struct Snap: Hashable, Sendable {
        public var edge: Int
        /// The spot on the road.
        public var point: GeoPoint
        /// How far the road is from the place asked about.
        public var offMeters: Double
        /// 0 at end a, 1 at end b.
        public var fraction: Double
        /// The road's direction there, a → b, degrees.
        public var bearing: Double
    }

    /// Road pieces with a part in or near the box.
    public func edges(south: Double, west: Double, north: Double, east: Double) -> [Int] {
        var out = Set<Int>()
        let r0 = Int64((south / Self.cell).rounded(.down)), r1 = Int64((north / Self.cell).rounded(.down))
        let c0 = Int64((west / Self.cell).rounded(.down)), c1 = Int64((east / Self.cell).rounded(.down))
        guard r0 <= r1, c0 <= c1 else { return [] }
        for r in r0...r1 {
            var i = lowerBound(r * 100_000 + c0)
            let stop = r * 100_000 + c1
            while i < gridCells.count, gridCells[i] <= stop { out.insert(Int(gridEdges[i])); i += 1 }
        }
        // A fixed order, so the same question always gets the same answer.
        return out.sorted()
    }

    private func lowerBound(_ k: Int64) -> Int {
        var lo = 0, hi = gridCells.count
        while lo < hi { let m = (lo + hi) / 2; if gridCells[m] < k { lo = m + 1 } else { hi = m } }
        return lo
    }

    /// The way cars go at a place on a road (for a two-way road, along its line).
    func travel(_ s: Snap) -> Double { Geo.normalizeDegrees(flags(edge: s.edge).contains(.onewayBack) ? s.bearing + 180 : s.bearing) }

    /// Is this a one-way road that goes the other way than you're driving?
    func isAgainst(_ s: Snap, heading: Double) -> Bool {
        guard !flags(edge: s.edge).isDisjoint(with: [.onewayForward, .onewayBack]) else { return false }
        return cos((travel(s) - heading) * .pi / 180) < 0
    }

    /// The nearest road within `meters` that passes `allow`. With a heading, a road running that way is preferred over
    /// a slightly closer one that crosses it, whichever way along it. `driving` is the way you're really going: then the
    /// side of a divided highway that goes the other way counts as wrong too.
    public func snap(_ p: GeoPoint, meters: Double = 400, heading: Double? = nil, driving: Double? = nil, allow: (Int) -> Bool = { _ in true }) -> Snap? {
        let kx = 111_320 * cos(p.lat * .pi / 180), ky = 110_574.0
        var radius = min(meters, 150)
        while true {
            let dLat = radius / ky, dLon = radius / kx
            var best: (Snap, Double)?
            for e in edges(south: p.lat - dLat, west: p.lon - dLon, north: p.lat + dLat, east: p.lon + dLon) where allow(e) {
                let pts = line(edge: e)
                var run = 0.0, total = 0.0, hit: (d: Double, along: Double, x: Double, y: Double, bearing: Double)?
                for i in 0..<(pts.count - 1) {
                    let ax = (pts[i].lon - p.lon) * kx, ay = (pts[i].lat - p.lat) * ky
                    let dx = (pts[i + 1].lon - pts[i].lon) * kx, dy = (pts[i + 1].lat - pts[i].lat) * ky
                    let len = (dx * dx + dy * dy).squareRoot()
                    let t = len == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / (len * len)))
                    let x = ax + t * dx, y = ay + t * dy, d = (x * x + y * y).squareRoot()
                    if d < (hit?.d ?? .infinity) { hit = (d, run + t * len, x, y, Geo.normalizeDegrees(atan2(dx, dy) * 180 / .pi)) }
                    run += len
                }
                total = run
                guard let h = hit, h.d <= radius else { continue }
                var score = h.d
                if let driving {
                    let f = flags(edge: e), way = f.contains(.onewayBack) ? h.bearing + 180 : h.bearing
                    var off = abs((way - driving).truncatingRemainder(dividingBy: 360))
                    off = min(off, 360 - off)
                    if f.isDisjoint(with: [.onewayForward, .onewayBack]) { off = min(off, 180 - off) }
                    score += off / 90 * 40
                } else if let heading {
                    let off = abs((h.bearing - heading).truncatingRemainder(dividingBy: 180))
                    score += min(off, 180 - off) / 90 * 40
                }
                if score < (best?.1 ?? .infinity) {
                    best = (Snap(edge: e, point: GeoPoint(lat: p.lat + h.y / ky, lon: p.lon + h.x / kx), offMeters: h.d,
                                 fraction: total == 0 ? 0 : h.along / total, bearing: h.bearing), score)
                }
            }
            if let best { return best.0 }
            if radius >= meters { return nil }
            radius = min(meters, radius * 3)
        }
    }

    /// Is this place inside the loaded road files (a road within 5 miles)?
    public func covers(_ p: GeoPoint) -> Bool { snap(p, meters: 8000) != nil }
}

/// The border with Canada along the states this app has roads for: the 49th parallel, and roughly the lakes and rivers
/// east of it. The road files stop there.
enum CanadaBorder {
    /// Closer than this counts as at the border.
    static let near = 1.0

    private static let east: [GeoPoint] = [(49.0, -95.153), (49.384, -95.153), (49.357, -94.96), (48.88, -94.69), (48.72, -94.6), (48.69, -94.25), (48.61, -93.8),
                                           (48.63, -93.4), (48.51, -92.65), (48.22, -92.37), (48.35, -92.0), (48.06, -91.4), (48.07, -91.0), (48.24, -90.75),
                                           (48.1, -90.1), (48.0, -89.57)].map { GeoPoint(lat: $0.0, lon: $0.1) }

    /// Miles from it (0 past the 49th parallel), or infinity when it's far off.
    static func miles(_ p: GeoPoint) -> Double {
        guard p.lat > 47.9 else { return .infinity }
        if p.lon <= -95.153 { return max(0, (49 - p.lat) * 69.05) }
        let kx = 69.17 * cos(p.lat * .pi / 180), ky = 69.05
        var best = Double.infinity
        for i in 1..<east.count {
            let ax = (east[i - 1].lon - p.lon) * kx, ay = (east[i - 1].lat - p.lat) * ky
            let dx = (east[i].lon - east[i - 1].lon) * kx, dy = (east[i].lat - east[i - 1].lat) * ky
            let t = max(0, min(1, -(ax * dx + ay * dy) / (dx * dx + dy * dy)))
            best = min(best, hypot(ax + t * dx, ay + t * dy))
        }
        return best
    }
}
