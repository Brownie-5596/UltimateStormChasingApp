import Foundation
import StormRadioCore
import HazardsCore

/// Your own "Water over the road here" and "Muddy here" marks (spec 08) for the router: no route goes over water you
/// marked, and mud you marked is slow. They're places to avoid, not a check: flooded roads and mud stay "not checked".
public enum MarkedRoads {
    /// The same times the marks count for elsewhere: 2 days of warnings for water, 3 days of likely mud.
    public static let waterFor: TimeInterval = 48 * 3600, mudFor: TimeInterval = 72 * 3600

    public static func hazards(_ marks: [HazardMark], near p: GeoPoint, miles: Double, now: Date) -> RoadHazards {
        RoadHazards(items: marks.compactMap { m in
            let age = now.timeIntervalSince(m.at)
            // A clock that was set back makes a mark a little newer than now: it still counts.
            guard age > -600, Geo.distanceMiles(m.point, p) <= miles else { return nil }
            switch m.kind {
            case .flooded:
                guard age < waterFor else { return nil }
                return .init(id: "own-\(m.id)", kind: .flooding, effect: .blocks, title: "Water you marked \(RouteWords.ago(age))", point: m.point)
            case .muddy:
                guard age <= mudFor else { return nil }
                return .init(id: "own-\(m.id)", kind: .mud, effect: .slows(2), title: "Mud you marked \(RouteWords.ago(age))", point: m.point)
            }
        })
    }
}

/// Water at one spot of a road piece. The rest of the piece can be driven, so where it is counts when you're on it.
public struct RoadWater: Hashable, Sendable {
    public var title: String
    /// The spot on the road.
    public var point: GeoPoint
    /// 0 at end a of the piece, 1 at end b.
    var fraction: Double
    var item: Int

    /// A mark this close to you (miles) can be ahead or behind: neither way is ruled out, and the route mentions it.
    static let here = 0.03

    /// This close to a junction (miles) is on it: 15 meters.
    static let atJunction = 15 / 1609.344
    /// Roads that cross at different levels this close to a mark (meters) may be the wrong one: GPS isn't better than that.
    static let gps = 30.0

    /// The roads a water mark is on: the nearest one with its other side, or every road that meets at a junction when the
    /// mark is right on it. At a bridge over a road it's the lower road; both (`unsure`) when the file doesn't say which
    /// one that is.
    static func roads(at p: GeoPoint, in net: RoadNetwork) -> (edges: Set<Int>, unsure: Bool) {
        let x = crossing(at: p, in: net), upper = x.upper.subtracting(x.lower)
        // The road on the bridge goes on past it, and its other side has a bridge too: they aren't the marked road either.
        func isUp(_ e: Int) -> Bool {
            guard !x.lower.contains(e) else { return false }
            return upper.contains(e) || upper.contains { u in
                guard net.kind(edge: u) == net.kind(edge: e), net.name(edge: u) == net.name(edge: e) else { return false }
                return !net.name(edge: e).isEmpty || !Set([net.edgeA[u], net.edgeB[u]]).isDisjoint(with: [net.edgeA[e], net.edgeB[e]])
            }
        }
        var on = x.lower
        if let s = net.snap(p, meters: 150, allow: { !isUp($0) }) {
            on.insert(s.edge)
            for n in [Int(net.edgeA[s.edge]), Int(net.edgeB[s.edge])] where Geo.distanceMiles(net.point(node: n), s.point) <= atJunction {
                on.formUnion(net.edges(at: n).map(Int.init))
            }
        }
        let oneway: RoadFlags = [.onewayForward, .onewayBack]
        for e in on.sorted() where !net.flags(edge: e).isDisjoint(with: oneway) {
            guard let s = net.snap(p, meters: 150, allow: { $0 == e }) else { continue }
            let way = net.travel(s)
            if let other = net.snap(s.point, meters: 120, driving: Geo.normalizeDegrees(way + 180), allow: { o in
                o != e && !isUp(o) && net.kind(edge: o) == net.kind(edge: e) && !net.flags(edge: o).isDisjoint(with: oneway)
            }), net.isAgainst(other, heading: way) { on.insert(other.edge) }
        }
        return (on, x.unsure)
    }

    /// Roads that cross without a junction right at a place. `lower` holds both when only the map could tell.
    private static func crossing(at p: GeoPoint, in net: RoadNetwork) -> (lower: Set<Int>, upper: Set<Int>, unsure: Bool) {
        let dy = gps / 110_574, dx = dy / cos(p.lat * .pi / 180)
        let near = net.edges(south: p.lat - dy, west: p.lon - dx, north: p.lat + dy, east: p.lon + dx).filter { e in
            let l = net.line(edge: e)
            guard let b = Geo.bounds(l), p.lat > b.minLat - dy, p.lat < b.maxLat + dy, p.lon > b.minLon - dx, p.lon < b.maxLon + dx else { return false }
            return net.snap(p, meters: gps, allow: { $0 == e }) != nil
        }
        var lower = Set<Int>(), upper = Set<Int>(), unsure = false
        for (i, e) in near.enumerated() {
            for o in near[(i + 1)...] where net.file(e) == net.file(o) && Set([net.edgeA[e], net.edgeB[e]]).isDisjoint(with: [net.edgeA[o], net.edgeB[o]]) {
                guard cross(net.line(edge: e), net.line(edge: o), near: p) else { continue }
                switch (net.flags(edge: e).contains(.bridge), net.flags(edge: o).contains(.bridge)) {
                case (true, false): upper.insert(e); lower.insert(o)
                case (false, true): upper.insert(o); lower.insert(e)
                default: lower.formUnion([e, o]); unsure = true
                }
            }
        }
        return (lower, upper, unsure)
    }

    private static func cross(_ l: [GeoPoint], _ m: [GeoPoint], near p: GeoPoint) -> Bool {
        for (a, b) in zip(l, l.dropFirst()) {
            for (c, d) in zip(m, m.dropFirst()) {
                if let x = AheadLine.cross(a, b, c, d), Geo.distanceMiles(x, p) * 1609.344 <= gps { return true }
            }
        }
        return false
    }
}

public extension RoadConditions {
    /// Water you marked on a road piece.
    func water(on e: Int) -> [RoadWater] { water[Int32(e)] ?? [] }

    /// Is there water between a spot on a road piece and another place on it (0 or 1 = its ends)? Right at the spot doesn't count.
    internal func hasWater(_ net: RoadNetwork, _ e: Int, spot: Double, to end: Double) -> Bool {
        water(on: e).contains { w in
            (min(spot, end)...max(spot, end)).contains(w.fraction) && abs(w.fraction - spot) * net.miles(edge: e) > RoadWater.here
        }
    }

    /// You're at a junction with a water mark right on it: which side of the water you're on isn't known, so any road there
    /// may be the way out. Not one with water farther along, or closed for another reason.
    internal func mayLeave(_ net: RoadNetwork, _ e: Int, from node: Int, you: GeoPoint) -> Bool {
        let w = water(on: e)
        guard !w.isEmpty, Geo.distanceMiles(net.point(node: node), you) <= RoadWater.atJunction,
              touched[Int32(e)]?.items.allSatisfy({ i in hazards.items[i].effect != .blocks || w.contains { $0.item == i } }) == true else { return false }
        let end = Int(net.edgeA[e]) == node ? 0.0 : 1.0
        return w.allSatisfy { abs($0.fraction - end) * net.miles(edge: e) <= RoadWater.atJunction }
    }
}
