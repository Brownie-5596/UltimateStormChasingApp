import Foundation
import StormRadioCore

/// Warns when a drive comes at a storm from the wrong side: into its core, or into the back right side where the hook
/// and any tornado usually are (for a storm that turns the usual way in the Northern Hemisphere).
public enum StormSide {
    public enum Zone: Int, Comparable, Sendable {
        /// Crossing in front of it with little time to spare.
        case front = 0
        /// Heavy rain and hail, or right next to it.
        case core
        /// Back right: the hook, inflow notch and rear-flank wind.
        case hook

        public static func < (a: Zone, b: Zone) -> Bool { a.rawValue < b.rawValue }

        public var title: String {
            switch self {
            case .front: return "Crosses close in front of the storm"
            case .core: return "Goes into or right next to the storm's core"
            case .hook: return "Goes into the storm's hook side"
            }
        }
    }

    public struct Warning: Hashable, Sendable {
        public var zone: Zone
        public var at: Route.TimedPoint
        /// "In 12 min near …: right rear side, 3 mi from the storm".
        public var text: String
    }

    public enum Answer: Hashable, Sendable {
        case warnings([Warning])
        /// Nothing found with the data there is. Not the same as safe.
        case nothingFound
        /// Can't tell, and why.
        case unknown(String)
    }

    public static let lookAhead = 15 * 60.0

    /// Which part of the storm a place is in at a time: the same danger area the escape check uses (`StormThreat`).
    /// `more` widens every zone (old data).
    public static func zone(_ p: GeoPoint, at date: Date, threat: StormThreat, more: Double = 0) -> Zone? {
        guard let r = threat.relative(p, at: date) else { return nil }
        let q = threat.xy(p), t = date.timeIntervalSince(threat.depart)
        if threat.inHook(q.x, q.y, t, more: more) { return .hook }
        if threat.middle(q.x, q.y, t) <= StormThreat.coreMiles + more { return .core }
        if let e = threat.fromEdge(q.x, q.y, t), e <= StormThreat.edgeMiles + more { return .core }
        // Ahead of it, in its path, with under 10 minutes to spare.
        let speed = hypot(threat.vx, threat.vy)
        if r.along > 0, abs(r.right) <= StormThreat.middleMiles + more, r.along / speed < 600 { return .front }
        return nil
    }

    public static func check(_ route: Route, storm: TrackedStorm, now: Date, lookAhead: Double = lookAhead) -> Answer {
        guard storm.age(now: now) <= TrackedStorm.uselessAfter else { return .unknown("The storm's position is over an hour old.") }
        guard storm.motion == .moving else { return .unknown("The storm's motion isn't known, so its sides aren't either.") }
        let threat = StormThreat(storm: storm, depart: now)
        let more = threat.doubt
        var found: [Zone: Warning] = [:]
        var t = 0.0
        let end = min(route.seconds, lookAhead)
        while true {
            let p = route.position(at: t), when = route.depart.addingTimeInterval(t)
            if let z = zone(p, at: when, threat: threat, more: more), found[z] == nil {
                let c = storm.positions(at: when)
                let near = c.map { Geo.distanceMiles($0, p) }.min() ?? 0
                let min = Int((t / 60).rounded())
                found[z] = Warning(zone: z, at: .init(point: p, seconds: t),
                                   text: (min < 1 ? "Now" : "In \(min) min") + ", \(RouteWords.miles(near)) from the middle of the storm")
            }
            if t >= end { break }
            t = Swift.min(end, t + 15)
        }
        return found.isEmpty ? .nothingFound : .warnings(found.values.sorted { $0.zone > $1.zone })
    }

    /// Keeping on the way you're going, straight ahead, for people driving without a route.
    public static func check(from p: GeoPoint, heading: Double, mph: Double, storm: TrackedStorm, now: Date) -> Answer {
        let far = Geo.destination(from: p, bearingDegrees: heading, miles: mph * lookAhead / 3600)
        let r = Route(id: "ahead", depart: now, points: [.init(point: p, seconds: 0), .init(point: far, seconds: lookAhead)], legs: [], miles: mph / 4,
                      seconds: lookAhead, milesBySurface: [:], cautions: [], notChecked: [], edges: [])
        return check(r, storm: storm, now: now)
    }
}
