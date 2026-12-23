import Foundation
import StormRadioCore

/// "Can I get ahead of it?" Places near the storm's future path you can reach before it does.
public struct InterceptPlan: Sendable {
    public struct Options: Codable, Hashable, Sendable {
        /// How far to the right of the storm's path to stand (miles). The left side is usually rain and hail.
        public var offsetMiles: Double
        /// Be there at least this long before the storm is even with it.
        public var marginMinutes: Double
        public var horizonMinutes: Double

        public init(offsetMiles: Double = 6, marginMinutes: Double = 10, horizonMinutes: Double = 120) {
            self.offsetMiles = offsetMiles
            self.marginMinutes = marginMinutes
            self.horizonMinutes = horizonMinutes
        }
    }

    public struct Fuel: Hashable, Sendable {
        public var gallons: Double
        public var mpg: Double
        public init(gallons: Double, mpg: Double) { self.gallons = gallons; self.mpg = mpg }
        public var range: Double { max(0, gallons) * max(0, mpg) }
    }

    public enum FuelAnswer: Hashable, Sendable {
        case enough(milesLeft: Double)
        /// It gets you there with under 50 miles to spare.
        case low(milesLeft: Double)
        case notEnough
        case notKnown
    }

    public struct Candidate: Identifiable, Hashable, Sendable {
        public var route: Route
        public var arrive: Date
        /// When the storm is even with this place.
        public var stormThere: Date
        /// Miles from the storm's expected path, to the right of it.
        public var offsetMiles: Double
        /// True = you arrive before sunset. Nil = there's no sunset to compare with.
        public var beforeSunset: Bool?
        public var sunset: Date?
        public var fuel: FuelAnswer
        /// Ways to leave that aren't dead ends, not counting the road you came on.
        public var waysOut: Int
        public var cautions: [String]
        public var id: String { route.id }
        public var waitMinutes: Double { stormThere.timeIntervalSince(arrive) / 60 }
    }

    public enum Outcome: Hashable, Sendable {
        case candidates([Candidate])
        case none(String)
    }

    public var outcome: Outcome
    public var cautions: [String]
    public var notChecked: [String]
    public var candidates: [Candidate] { if case .candidates(let c) = outcome { return c } else { return [] } }

    public static func run(from you: GeoPoint, heading: Double? = nil, storm: TrackedStorm, router: Router, now: Date,
                           options: Options = Options(), fuel: Fuel? = nil, timeZone: TimeZone = .current) -> InterceptPlan {
        var out = InterceptPlan(outcome: .none(""), cautions: storm.cautions(now: now),
                                notChecked: router.conditions.gaps)
        guard storm.age(now: now) <= TrackedStorm.uselessAfter else {
            out.outcome = .none("The storm's position is over an hour old. Get a newer one first.")
            return out
        }
        guard storm.motion == .moving, let toward = storm.towardDegrees, let mph = storm.speedMPH else {
            out.outcome = .none("This needs the storm's motion, and it isn't known.")
            return out
        }
        let threat = StormThreat(storm: storm, depart: now)
        let origin: RoadNetwork.Snap
        do { origin = try router.locate(you, heading: heading) } catch {
            out.outcome = .none(error.localizedDescription)
            return out
        }
        let horizon = options.horizonMinutes * 60
        // The storm grows less certain with time; for choosing where to stand, stay out of its own core, not the whole cone.
        let near = StormThreat(storm: storm, depart: now, coreMiles: StormThreat.middleMiles, hook: false)
        let reach = router.reach(from: origin, depart: now, heading: heading, maxSeconds: horizon, avoiding: near, margin: 300)
        let net = router.network
        // A wide storm: stand outside its outline, not under it.
        let stand = max(options.offsetMiles, near.rightReach + StormThreat.edgeMiles)

        // Every reachable junction near the line `offset` miles right of the path, with enough time to spare.
        struct Spot { var node: Int; var along: Double; var right: Double; var wait: Double; var score: Double }
        var bySlice: [Int: Spot] = [:]
        for n32 in reach.nodes {
            let n = Int(n32), p = net.point(node: n)
            guard let r = threat.relative(p, at: now), r.along > 0, abs(r.right - stand) <= 2 else { continue }
            let there = r.along / mph * 3600, t = Double(reach.seconds[n]), wait = there - t
            guard there <= horizon, wait >= options.marginMinutes * 60 else { continue }
            // One candidate for each 10 minutes of the storm's track: closest to the offset, on a good road, with ways out.
            var score = abs(r.right - stand)
            var paved = false, ways = 0
            for e in net.edges(at: n) where router.conditions.blocked(net, Int(e)) == nil {
                ways += 1
                if net.surface(edge: Int(e)) == .paved { paved = true }
            }
            guard ways >= 2 else { continue }
            if !paved { score += 1 }
            if ways < 3 { score += 0.5 }
            let slice = Int(there / 600)
            if score < (bySlice[slice]?.score ?? .infinity) { bySlice[slice] = Spot(node: n, along: r.along, right: r.right, wait: wait, score: score) }
        }
        var found: [Candidate] = []
        for s in bySlice.values.sorted(by: { $0.along < $1.along }) {
            guard let route = router.route(reach, to: s.node) else { continue }
            let arrive = now.addingTimeInterval(route.seconds), there = now.addingTimeInterval(s.along / mph * 3600)
            let via = Int(reach.via[s.node])
            let out = via < 0 ? 0 : net.edges(at: s.node).filter {
                Int($0) != via && router.conditions.blocked(net, Int($0)) == nil && !router.isDeadEnd(edge: Int($0), from: s.node)
            }.count
            var cautions = route.cautions
            if out == 0 { cautions.insert("The road you come in on is the only known way out.", at: 0) }
            let sun = SunTimes.day(now, at: route.end, timeZone: timeZone)
            let f: FuelAnswer
            if let fuel, fuel.mpg > 0 {
                let left = fuel.range - route.miles
                f = left <= 0 ? .notEnough : left < 50 ? .low(milesLeft: left) : .enough(milesLeft: left)
            } else { f = .notKnown }
            if case .warnings(let w) = StormSide.check(route, storm: storm, now: now, lookAhead: route.seconds) {
                cautions = w.map { "\($0.zone.title): \($0.text)." } + cautions
            }
            found.append(Candidate(route: route, arrive: arrive, stormThere: there, offsetMiles: s.right,
                                   beforeSunset: sun.sunset.map { arrive < $0 }, sunset: sun.sunset, fuel: f, waysOut: out, cautions: cautions))
        }
        // What a closure or bad road changed.
        if !found.isEmpty, !router.conditions.touched.isEmpty {
            let open = router.withoutReports
            let usual = open.reach(from: origin, depart: now, heading: heading, maxSeconds: horizon, avoiding: near, margin: 300)
            for i in found.indices {
                guard let node = reach.node(endingAt: found[i].route) else { continue }
                found[i].route.avoids = router.left(found[i].route, usual: open.route(usual, to: node))
            }
        }
        if router.isSideUnsure(origin, heading: heading) {
            out.cautions.append("You may be on either side of \(router.roadName(origin.edge)), and the app can't tell while you're not moving. Check that you can start the way each route says.")
        }
        // Not two that are the same drive a few miles apart: keep the soonest, a middle one and the latest.
        if found.count > 4 { found = [found[0], found[found.count / 3], found[found.count * 2 / 3], found[found.count - 1]] }
        if found.isEmpty {
            out.outcome = .none("You can't get ahead of this storm on known roads in the next \(Int(options.horizonMinutes)) minutes with \(Int(options.marginMinutes)) minutes to spare. It's moving \(Compass.name(for: toward)) at \(Int(mph.rounded())) mph.")
        } else {
            out.outcome = .candidates(found)
        }
        return out
    }
}
