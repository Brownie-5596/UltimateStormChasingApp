import Foundation
import StormRadioCore

/// "Which way out?" The best roads out of a storm's path, by time.
public struct EscapeCheck: Sendable {
    /// Which side of the storm's path a way out ends on, facing the way the storm moves.
    public enum Side: String, Sendable, CaseIterable {
        case right, left, behind
        /// The storm's motion isn't known.
        case away

        public var title: String {
            switch self {
            case .right: return "Right side of its path"
            case .left: return "Left side of its path"
            case .behind: return "Behind it"
            case .away: return "Away from it"
            }
        }
    }

    public struct Option: Identifiable, Hashable, Sendable {
        public var route: Route
        public var side: Side
        /// Compass direction from you to the way out, degrees.
        public var bearing: Double
        /// Miles between the way out and the edge of the danger area at its closest in the next hour.
        public var clearMiles: Double
        public var id: String { route.id }
    }

    /// Where you are in relation to the storm's danger area over the next hour.
    public enum Situation: Hashable, Sendable {
        /// Inside it now.
        case inside
        /// It gets to you in this many minutes.
        case inPath(minutes: Double)
        /// It should miss you by this many miles, if it keeps going the same way.
        case outside(miles: Double)
    }

    public enum Outcome: Hashable, Sendable {
        case options([Option])
        /// Roads were searched and nothing gets you out in time.
        case noWayOut
        /// The storm's position is too old to use.
        case stormTooOld
        case failed(String)
    }

    public var outcome: Outcome
    public var situation: Situation?
    /// Always shown above the answer.
    public var cautions: [String]
    /// What couldn't be checked.
    public var notChecked: [String]
    /// "The Missouri River is 3 mi west of you, and no route across it was found in time."
    public var barriers: [String]

    public var options: [Option] { if case .options(let o) = outcome { return o } else { return [] } }

    /// Always on screen with the answer.
    public static let reminder = "Roads and storms change faster than this can know. Watch the sky and the road, and turn around if a road is flooded, blocked or turns to mud."
    public static let shelter = "No way out of this storm's path was found on the roads this app knows. If it's close, get to a sturdy building now."

    static let horizon = 3600.0
    /// Be off a road this long before the storm's area gets there.
    static let margin = 300.0
    /// How far past the danger area a way out must be.
    static let clear = 1.0
    /// Ways out closer than this to the storm's own direction are only offered when there's nothing else.
    static let raceAngle = 35.0

    public static func run(from you: GeoPoint, heading: Double? = nil, storm: TrackedStorm, router: Router, now: Date) -> EscapeCheck {
        let gaps = router.conditions.hazards.gaps(now: now, kinds: RoadHazards.Kind.allCases)
        var out = EscapeCheck(outcome: .noWayOut, situation: nil, cautions: storm.cautions(now: now), notChecked: gaps, barriers: [])
        guard storm.age(now: now) <= TrackedStorm.uselessAfter else {
            out.outcome = .stormTooOld
            return out
        }
        let threat = StormThreat(storm: storm, depart: now)
        let q = threat.xy(you), c = threat.closest(q.x, q.y, horizon: horizon)
        if threat.clearance(q.x, q.y, 0) <= 0 { out.situation = .inside }
        else if c.miles <= 0 { out.situation = .inPath(minutes: firstTouch(threat, q) / 60) }
        else { out.situation = .outside(miles: c.miles) }

        let origin: RoadNetwork.Snap
        do { origin = try router.locate(you, heading: heading) } catch {
            out.outcome = .failed(error.localizedDescription)
            return out
        }
        if origin.offMeters > 200 { out.cautions.append("You're \(RouteWords.miles(origin.offMeters / 1609.344)) from the nearest road this app knows. Times start there.") }

        // First only roads the storm never reaches while you're on them. If you start inside its area, or nothing works,
        // the quickest way out through it.
        var options: [Option] = []
        if threat.clearance(q.x, q.y, 0) > 0 {
            let r = router.reach(from: origin, depart: now, heading: heading, maxSeconds: horizon, storm: .avoid(threat, margin: margin), until: nil)
            options = best(r, router: router, threat: threat, you: you)
        }
        if options.isEmpty {
            let r = router.reach(from: origin, depart: now, heading: heading, maxSeconds: horizon, storm: .leave(threat), until: nil)
            options = best(r, router: router, threat: threat, you: you)
            if !options.isEmpty, threat.clearance(q.x, q.y, 0) > 0 {
                out.cautions.append("No road gets you out before the storm's area reaches it. These are the quickest ways through the edge of it.")
                for i in options.indices { options[i].route.cautions.removeAll { $0.hasPrefix("You're already in") } }
            }
        }
        out.barriers = barriers(options: options, threat: threat, you: you, router: router)
        out.outcome = options.isEmpty ? .noWayOut : .options(options)
        return out
    }

    /// Seconds until the danger area first reaches a place that it does reach.
    private static func firstTouch(_ s: StormThreat, _ q: (x: Double, y: Double)) -> Double {
        var t = 0.0
        while t < horizon { if s.clearance(q.x, q.y, t) <= 0 { return t }; t += 15 }
        return horizon
    }

    private static func inWarnedArea(_ p: GeoPoint, _ storm: TrackedStorm) -> Bool {
        guard let g = storm.polygon else { return false }
        return Geo.contains(g, p)
    }

    /// The three best different ways out of a search.
    private static func best(_ r: Reach, router: Router, threat: StormThreat, you: GeoPoint) -> [Option] {
        let net = router.network
        struct Exit { var node: Int; var side: Side; var octant: Int; var bearing: Double; var clear: Double; var score: Double; var racing: Bool }
        var bestBy: [Int: Exit] = [:]
        for n32 in r.nodes where router.conditions.through[Int(n32)] {
            let n = Int(n32), t = Double(r.seconds[n])
            let p = net.point(node: n), q = threat.xy(p)
            // Quick test first: must be clear right now.
            guard threat.clearance(q.x, q.y, t) >= clear else { continue }
            let c = threat.closest(q.x, q.y, horizon: horizon)
            guard c.miles >= clear, !inWarnedArea(p, threat.storm) else { continue }
            var side = Side.away
            if let rel = threat.relative(p, at: r.depart) {
                // Straight ahead of the storm is never a way out, however far: it's still coming.
                if rel.along > 0, abs(rel.right) < threat.r0 + clear { continue }
                side = rel.along < 0 && abs(rel.right) < threat.r0 + clear ? .behind : (rel.right >= 0 ? .right : .left)
            }
            let bearing = Geo.bearing(from: you, to: p)
            let octant = Int((bearing + 22.5) / 45) % 8
            // Ending up the same way the storm is going means racing it: one slowdown and it has you.
            var racing = false
            if let d = threat.storm.motion == .moving ? threat.storm.towardDegrees : nil {
                let off = abs((bearing - d).truncatingRemainder(dividingBy: 360))
                racing = min(off, 360 - off) < raceAngle
            }
            // Time decides. The right side of a storm's path usually keeps you out of the heaviest rain and hail, so a tie
            // goes to it; going behind means crossing its back side.
            let score = t + (side == .left ? 120 : side == .behind ? 240 : 0)
            let key = (octant * 4 + (Side.allCases.firstIndex(of: side) ?? 0)) * 2 + (racing ? 1 : 0)
            if score < (bestBy[key]?.score ?? .infinity) {
                bestBy[key] = Exit(node: n, side: side, octant: octant, bearing: bearing, clear: c.miles, score: score, racing: racing)
            }
        }
        var out: [Option] = [], used: [Set<Int>] = []
        let across = bestBy.values.filter { !$0.racing }
        for e in (across.isEmpty ? Array(bestBy.values) : across).sorted(by: { ($0.score, $0.node) < ($1.score, $1.node) }) {
            guard var route = router.route(r, to: e.node) else { continue }
            // Much slower than the best one isn't a choice worth reading while driving.
            if let first = out.first, route.seconds > max(first.route.seconds * 2, first.route.seconds + 900) { continue }
            if e.racing { route.cautions.insert("This runs ahead of the storm, the same way it's going. Any slowdown lets it catch you.", at: 0) }
            let edges = Set(route.edges.map(\.edge))
            // Mostly the same roads as a better one isn't another choice.
            if used.contains(where: { Double($0.intersection(edges).count) > 0.6 * Double(edges.count) }) { continue }
            used.append(edges)
            out.append(Option(route: route, side: e.side, bearing: e.bearing, clearMiles: e.clear))
            if out.count == 3 { break }
        }
        return out
    }

    /// Big rivers between you and the sides you'd escape to.
    private static func barriers(options: [Option], threat: StormThreat, you: GeoPoint, router: Router) -> [String] {
        guard threat.storm.motion == .moving, let d = threat.storm.towardDegrees else { return [] }
        var out: [String] = []
        for (side, turn) in [(Side.right, 90.0), (.left, -90.0)] {
            let bearing = Geo.normalizeDegrees(d + turn), far = Geo.destination(from: you, bearingDegrees: bearing, miles: 20)
            var hit: (name: String, miles: Double)?
            for r in router.network.rivers {
                for i in 1..<max(1, r.line.count) {
                    if let p = AheadLine.cross(you, far, r.line[i - 1], r.line[i]) {
                        let m = Geo.distanceMiles(you, p)
                        if m < (hit?.miles ?? .infinity) { hit = (r.name, m) }
                    }
                }
            }
            guard let hit else { continue }
            let crossed = options.contains { $0.side == side && $0.route.cautions.contains { $0.contains(hit.name) } }
            let way = Compass.name(for: bearing)
            if crossed { out.append("The \(hit.name) is \(RouteWords.miles(hit.miles)) \(way) of you. A route here uses a bridge over it.") }
            else if options.contains(where: { $0.side == side }) { out.append("The \(hit.name) is \(RouteWords.miles(hit.miles)) \(way) of you, past where these routes end.") }
            else { out.append("The \(hit.name) is \(RouteWords.miles(hit.miles)) \(way) of you, and no route across it was found in time.") }
        }
        return out
    }
}

/// Where two short lines cross, on flat ground.
enum AheadLine {
    static func cross(_ a: GeoPoint, _ b: GeoPoint, _ c: GeoPoint, _ d: GeoPoint) -> GeoPoint? {
        let rx = b.lon - a.lon, ry = b.lat - a.lat, sx = d.lon - c.lon, sy = d.lat - c.lat
        let det = rx * sy - ry * sx
        guard abs(det) > 1e-15 else { return nil }
        let t = ((c.lon - a.lon) * sy - (c.lat - a.lat) * sx) / det, u = ((c.lon - a.lon) * ry - (c.lat - a.lat) * rx) / det
        guard t >= 0, t <= 1, u >= 0, u <= 1 else { return nil }
        return GeoPoint(lat: a.lat + ry * t, lon: a.lon + rx * t)
    }
}
