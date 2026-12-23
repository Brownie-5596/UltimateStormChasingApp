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

    /// The roads a water mark is on: the nearest one with its other side, or every road that meets at a junction when the
    /// mark is right on it.
    static func roads(at p: GeoPoint, in net: RoadNetwork) -> Set<Int> {
        guard let s = net.snap(p, meters: 150) else { return [] }
        var out: Set<Int> = [s.edge]
        for n in [Int(net.edgeA[s.edge]), Int(net.edgeB[s.edge])] where Geo.distanceMiles(net.point(node: n), s.point) * 1609.344 <= 15 {
            out.formUnion(net.edges(at: n).map(Int.init))
        }
        let oneway: RoadFlags = [.onewayForward, .onewayBack], way = net.travel(s)
        if !net.flags(edge: s.edge).isDisjoint(with: oneway),
           let other = net.snap(s.point, meters: 120, driving: Geo.normalizeDegrees(way + 180), allow: { e in
               e != s.edge && net.kind(edge: e) == net.kind(edge: s.edge) && !net.flags(edge: e).isDisjoint(with: oneway)
           }), net.isAgainst(other, heading: way) { out.insert(other.edge) }
        return out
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
}
