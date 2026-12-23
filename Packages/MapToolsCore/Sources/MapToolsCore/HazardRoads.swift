import Foundation
import StormRadioCore

/// Which roads a hazard is about. A state's report says a road's name or number, a place and maybe a direction, and all
/// of them count: a closed street doesn't close the highway next to it, a closed highway doesn't close the road that
/// crosses it, and the other side of a divided highway stays open when only one side is closed.
struct HazardRoads {
    let net: RoadNetwork

    /// `complete` is false when part of what the hazard covers couldn't be put on a road here. Then it must be said.
    struct Found { var edges: Set<Int> = []; var complete = true }

    /// Farthest a numbered highway may be from where the state draws it (their lines are rough), and farther for the
    /// other side of a divided highway.
    static let near = 150.0, acrossMedian = 400.0

    func find(_ item: RoadHazards.Item, road: RoadHazards.Road) -> Found {
        var out = Found()
        for l in item.lines where !l.isEmpty {
            let f = l.count == 1 ? spot(l[0], road) : line(l, road)
            out.edges.formUnion(f.edges)
            out.complete = out.complete && f.complete
        }
        if item.lines.isEmpty, let p = item.point { out = spot(p, road) }
        return out
    }

    // MARK: Flat meters

    private struct Flat {
        let o: GeoPoint, kx: Double
        init(_ o: GeoPoint) { self.o = o; kx = 111_320 * cos(o.lat * .pi / 180) }
        func callAsFunction(_ p: GeoPoint) -> (x: Double, y: Double) { ((p.lon - o.lon) * kx, (p.lat - o.lat) * 110_574) }
    }

    /// A line in meters that places can be measured against.
    private struct Track {
        let pts: [(x: Double, y: Double)]
        let at: [Double]
        var length: Double { at.last ?? 0 }

        init(_ line: [GeoPoint], _ flat: Flat) {
            var p: [(x: Double, y: Double)] = [], s: [Double] = []
            for g in line {
                let q = flat(g)
                if let l = p.last {
                    let d = hypot(q.x - l.x, q.y - l.y)
                    if d < 0.5 { continue }
                    s.append(s.last! + d)
                } else { s.append(0) }
                p.append(q)
            }
            pts = p; at = s
        }

        /// Nearest place on it: how far away, how far along, its direction there, and whether that's past an end.
        func nearest(_ q: (x: Double, y: Double)) -> (meters: Double, along: Double, bearing: Double, past: Bool)? {
            var best: (meters: Double, along: Double, bearing: Double, past: Bool)?
            for i in 1..<max(1, pts.count) {
                let a = pts[i - 1], b = pts[i], dx = b.x - a.x, dy = b.y - a.y, len = at[i] - at[i - 1]
                let raw = ((q.x - a.x) * dx + (q.y - a.y) * dy) / (len * len), t = max(0, min(1, raw))
                let d = hypot(a.x + t * dx - q.x, a.y + t * dy - q.y)
                if d < (best?.meters ?? .infinity) {
                    let past = (i == 1 && raw * len < -10) || (i == pts.count - 1 && (raw - 1) * len > 10)
                    best = (d, at[i - 1] + t * len, atan2(dx, dy) * 180 / .pi, past)
                }
            }
            return best
        }

        func point(_ s: Double) -> (x: Double, y: Double, bearing: Double) {
            let i = max(1, at.firstIndex { $0 >= s } ?? pts.count - 1), a = pts[i - 1], b = pts[i]
            let f = (s - at[i - 1]) / (at[i] - at[i - 1])
            return (a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, atan2(b.x - a.x, b.y - a.y) * 180 / .pi)
        }
    }

    /// Angle between two directions, 0...180.
    private static func turn(_ a: Double, _ b: Double) -> Double {
        let d = abs((a - b).truncatingRemainder(dividingBy: 360))
        return min(d, 360 - d)
    }
    private static func parallel(_ a: Double, _ b: Double) -> Bool { let d = turn(a, b); return min(d, 180 - d) <= 35 }

    /// The way cars go on a one-way piece whose shape runs along `bearing`, or nil on a two-way road.
    private func travel(_ e: Int, _ bearing: Double) -> Double? {
        let f = net.flags(edge: e)
        return f.contains(.onewayForward) ? bearing : f.contains(.onewayBack) ? bearing + 180 : nil
    }

    private func box(_ line: [GeoPoint], meters: Double) -> (south: Double, west: Double, north: Double, east: Double) {
        let la = line.map(\.lat), lo = line.map(\.lon), dy = meters / 110_574, dx = dy / cos(la[0] * .pi / 180)
        return (la.min()! - dy, lo.min()! - dx, la.max()! + dy, lo.max()! + dx)
    }

    // MARK: A stretch of road

    private func line(_ l: [GeoPoint], _ road: RoadHazards.Road) -> Found {
        let flat = Flat(l[l.count / 2]), track = Track(l, flat)
        guard track.pts.count > 1 else { return spot(l[0], road) }
        guard let key = road.key else { return named(l, track, flat, road) }

        // The state may draw the line either way. Turn it so it runs in the direction it's about; when that isn't clear
        // (a loop, or a road that runs across its own direction), both sides count.
        var sign: Double?
        if let d = road.direction, let a = track.pts.first, let b = track.pts.last, hypot(b.x - a.x, b.y - a.y) > track.length * 0.3 {
            let off = Self.turn(atan2(b.x - a.x, b.y - a.y) * 180 / .pi, d)
            sign = off < 80 ? 0 : off > 100 ? 180 : nil
        }
        var out = Found(), wrongWay = Set<Int>()
        let bin = 100.0, bins = max(1, Int((track.length / bin).rounded(.up)))
        var covered = [Bool](repeating: false, count: bins)
        for e in net.edges(key: key, in: box(l, meters: Self.acrossMedian)) {
            let t = Track(net.line(edge: e), flat)
            guard t.length > 0 else { continue }
            let n = max(3, Int((t.length / 80).rounded(.up)))
            var hits = 0, against = 0, places: [Double] = []
            for k in 0..<n {
                let p = t.point((Double(k) + 0.5) / Double(n) * t.length)
                guard let h = track.nearest((p.x, p.y)), !h.past, Self.parallel(p.bearing, h.bearing) else { continue }
                let way = travel(e, p.bearing)
                guard h.meters <= (way == nil ? Self.near : Self.acrossMedian) else { continue }
                if let way, let sign, Self.turn(way, h.bearing + sign) > 90 { against += 1; continue }
                hits += 1
                places.append(h.along)
            }
            if against > hits { wrongWay.insert(e) }
            // A good part of the piece, or 0.1 mile of it.
            guard hits > 0, Double(hits) / Double(n) * t.length >= min(160, t.length * 0.3) else { continue }
            out.edges.insert(e)
            let half = t.length / Double(n) / 2 + 30
            for s in places {
                for b in max(0, Int((s - half) / bin))...max(0, min(bins - 1, Int((s + half) / bin))) where b < bins { covered[b] = true }
            }
        }
        // Where no road here carries that number, the main road running along the line: a closed highway isn't skipped
        // just because the map names it differently.
        var lost = 0, i = 0
        while i < bins {
            guard !covered[i] else { i += 1; continue }
            var j = i
            while j < bins, !covered[j] { j += 1 }
            // Short gaps come from corners and junctions.
            if j - i >= 3 || j - i == bins {
                for b in i..<j {
                    let q = track.point(min(track.length, (Double(b) + 0.5) * bin))
                    let p = GeoPoint(lat: flat.o.lat + q.y / 110_574, lon: flat.o.lon + q.x / flat.kx)
                    let s = net.snap(p, meters: 60, heading: q.bearing) { e in
                        guard !wrongWay.contains(e) else { return false }
                        switch net.kind(edge: e) {
                        case .motorway, .trunk, .primary, .secondary, .tertiary, .unclassified: return true
                        default: return false
                        }
                    }
                    if let s, Self.parallel(s.bearing, q.bearing) { out.edges.insert(s.edge) } else if net.covers(p) { lost += 1 }
                }
            }
            i = j
        }
        if lost * 100 > max(800, Int(track.length * 0.3)) || (out.edges.isEmpty && lost > 0) { out.complete = false }
        return out
    }

    /// A street, a county road, or a road the state didn't name.
    private func named(_ l: [GeoPoint], _ track: Track, _ flat: Flat, _ road: RoadHazards.Road) -> Found {
        let bin = 100.0, bins = max(1, Int((track.length / bin).rounded(.up)))
        let want = road.name.map(RoadKeys.plain)
        func pass(_ meters: Double, _ allow: (Int) -> Bool) -> (edges: Set<Int>, share: Double, inside: Int) {
            var hits: [Int: Int] = [:], found = 0, inside = 0
            for b in 0..<bins {
                let q = track.point(bins == 1 ? track.length / 2 : min(track.length, (Double(b) + 0.5) * bin))
                let p = GeoPoint(lat: flat.o.lat + q.y / 110_574, lon: flat.o.lon + q.x / flat.kx)
                if let s = net.snap(p, meters: meters, heading: q.bearing, allow: allow), Self.parallel(s.bearing, q.bearing) {
                    hits[s.edge, default: 0] += 1
                    found += 1
                    inside += 1
                } else if net.covers(p) { inside += 1 }
            }
            let good = hits.filter { Double($0.value) * bin >= min(160, net.miles(edge: $0.key) * 1609.344 * 0.3) }.map(\.key)
            return (Set(good), inside == 0 ? 0 : Double(found) / Double(inside), inside)
        }
        var best = Found(edges: [], complete: false)
        var inside = 0
        if let want {
            let a = pass(100) { net.plainNames(edge: $0).contains(want) }
            inside = a.inside
            if a.share >= 0.6, !a.edges.isEmpty { return Found(edges: a.edges) }
            best.edges = a.edges
            let b = pass(60) { net.highways(edge: $0).isEmpty }
            if b.share >= 0.6, !b.edges.isEmpty { return Found(edges: b.edges.union(a.edges)) }
            best.edges.formUnion(b.edges)
        }
        // The state's line is on this road and on no other: then it's this road, whatever it's called.
        let c = pass(want == nil ? 60 : 25) { _ in true }
        inside = max(inside, c.inside)
        if c.share >= 0.6, !c.edges.isEmpty { return Found(edges: c.edges.union(best.edges)) }
        best.complete = inside == 0
        return best
    }

    // MARK: One spot

    private func spot(_ p: GeoPoint, _ road: RoadHazards.Road) -> Found {
        guard let key = road.key else {
            if let want = road.name.map(RoadKeys.plain) {
                if let s = net.snap(p, meters: 150, allow: { net.plainNames(edge: $0).contains(want) })
                    ?? net.snap(p, meters: 60, allow: { net.highways(edge: $0).isEmpty })
                    ?? net.snap(p, meters: 25) { return Found(edges: [s.edge]) }
            } else if let s = net.snap(p, meters: 60) { return Found(edges: [s.edge]) }
            return Found(complete: !net.covers(p))
        }
        let flat = Flat(p)
        var two: [(edge: Int, meters: Double)] = [], one: [(edge: Int, meters: Double, way: Double)] = []
        for e in net.edges(key: key, in: box([p], meters: Self.acrossMedian)) {
            guard let h = Track(net.line(edge: e), flat).nearest((0, 0)), h.meters <= Self.acrossMedian else { continue }
            if let way = travel(e, h.bearing) {
                if let d = road.direction, Self.turn(way, d) > 100 { continue }
                one.append((e, h.meters, way))
            } else { two.append((e, h.meters)) }
        }
        var out = Found()
        // At a junction the spot can be on either side of it, so both pieces count.
        let least = min(two.map(\.meters).min() ?? .infinity, one.map(\.meters).min() ?? .infinity)
        guard least < .infinity else { return Found(complete: !net.covers(p)) }
        for t in two where t.meters <= least + 15 { out.edges.insert(t.edge) }
        if let first = one.min(by: { $0.meters < $1.meters }) {
            // Each side of a divided highway on its own.
            for same in [true, false] {
                let side = one.filter { (Self.turn($0.way, first.way) <= 90) == same }
                guard let m = side.map(\.meters).min(), same ? m <= least + 15 : true else { continue }
                for s in side where s.meters <= m + 15 { out.edges.insert(s.edge) }
            }
        }
        return out
    }
}
