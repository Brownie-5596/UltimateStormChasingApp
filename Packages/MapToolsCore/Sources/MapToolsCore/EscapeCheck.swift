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
        /// The closest the drive comes to the middle of any storm this app has.
        public var closestMiles: Double
        /// The closest it comes to the outline of a radar storm. Nil when no storm has one.
        public var edgeMiles: Double?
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
    /// Closed or bad roads that quicker ways out would have used.
    public var avoids: [String] = []
    /// Why there's no clear way out. Filled in whenever the outcome is `noWayOut`.
    public var why: [String] = []
    /// Said when the storm should miss you by a good distance: driving may not be the better choice.
    public var staying: String?

    public var options: [Option] { if case .options(let o) = outcome { return o } else { return [] } }

    /// Always on screen with the answer.
    public static let reminder = "Roads and storms change faster than this can know. Watch the sky and the road, and turn around if a road is flooded, blocked or turns to mud."
    public static let shelter = "No clear way out was found on the roads this app knows. If the storm is close, get to a sturdy building now."

    static let horizon = 3600.0
    /// Be off a road this long before the storm's area gets there.
    static let margin = 300.0
    /// The same for its core and hook side, when the whole area can't be avoided.
    static let coreMargin = 120.0
    /// How far past the danger area a way out must be.
    static let clear = 1.0
    /// When you're not in its path anyway, a way out must get you at least this much farther from it (miles).
    static let gain = 2.0
    /// Missing you by at least this much (miles), staying put is mentioned.
    static let missesBy = 5.0
    /// Another storm must stay away from a way out at least this long after you get there.
    static let othersFor = 1800.0
    /// Ways out closer than this to the storm's own direction are only offered when there's nothing else.
    static let raceAngle = 35.0

    /// `others`: every other storm the app knows. A way out is checked against all of them, not only the picked one.
    public static func run(from you: GeoPoint, heading: Double? = nil, storm: TrackedStorm, others: OtherStorms = .notChecked,
                           router: Router, now: Date) -> EscapeCheck {
        let near = others.near(you, except: storm, now: now)
        var out = EscapeCheck(outcome: .noWayOut, situation: nil, cautions: storm.cautions(now: now),
                              notChecked: near.gaps + router.conditions.gaps, barriers: [])
        guard storm.age(now: now) <= TrackedStorm.uselessAfter else {
            out.outcome = .stormTooOld
            return out
        }
        let threat = StormThreat(storm: storm, depart: now)
        let q = threat.xy(you), c = threat.closest(q.x, q.y, horizon: horizon)
        if threat.clearance(q.x, q.y, 0) <= 0 { out.situation = .inside }
        else if c.miles <= 0 { out.situation = .inPath(minutes: firstTouch(threat, q) / 60) }
        else { out.situation = .outside(miles: c.miles) }
        let rest = near.storms.map { StormThreat(storm: $0, depart: now) }
        for t in rest where t.clearanceMiles(you, at: now) <= 0 {
            out.cautions.append("You're also in the danger area of another storm: \(t.storm.title), \(RouteWords.miles(t.milesFromMiddle(you, at: now))) from its middle.")
        }

        let inWarning = ([storm] + near.storms).contains { ($0.tornado || $0.tornadoPossible) && $0.isWarned(at: now) && inWarnedArea(you, $0) }
        if c.miles >= missesBy, storm.motion == .moving, storm.age(now: now) <= TrackedStorm.oldAfter, !inWarning,
           rest.allSatisfy({ t in let p = t.xy(you); return t.closest(p.x, p.y, horizon: horizon).miles > 0 }) {
            out.staying = "Staying where you are may be the better choice: driving can bring you closer to this storm or another one. That isn't a promise. Storms turn and new ones form, so keep watching it and know where the nearest sturdy building is."
        }

        let origin: RoadNetwork.Snap
        do { origin = try router.locate(you, heading: heading) } catch {
            out.outcome = .failed(error.localizedDescription)
            return out
        }
        if origin.offMeters > 200 { out.cautions.append("You're \(RouteWords.miles(origin.offMeters / 1609.344)) from the nearest road this app knows. Times start there.") }
        if router.isSideUnsure(origin, heading: heading) {
            out.cautions.append("You may be on either side of \(router.roadName(origin.edge)), and the app can't tell while you're not moving. Check that you can start the way each route says.")
        } else if heading == nil {
            out.cautions.append("The app can't tell which way you're facing. Check the way each route starts.")
        }

        // Never through any storm's core or hook side. First only roads that stay out of the whole danger area; when there
        // are none (you may already be in it), roads that pass through the rest of it. Nothing after that.
        let all = [threat] + rest
        guard let cores = keeps(all, at: origin.point) else {
            out.why = insideWhy(all, at: origin.point)
            return out
        }
        let isIn = all.contains { $0.clearanceMiles(origin.point, at: now) <= 0 }
        let already = !isIn && c.miles >= clear ? c.miles + gain : clear
        // Another tornado warning is never driven through, unless you're in it already.
        func areas(_ of: (TrackedStorm) -> Bool) -> [GeoShape] {
            near.storms.filter { of($0) && $0.isWarned(at: now) }.compactMap(\.polygon).filter { !Geo.contains($0, you) && !Geo.contains($0, origin.point) }
        }
        let never = areas(\.tornado), maybe = areas(\.tornadoPossible)
        // Out of the whole danger area first, then out of the cores only. `alone`: as if the picked storm were the only one.
        func search(_ router: Router, alone: Bool = false) -> (options: [Option], reach: Reach?, rule: Router.StormRule) {
            let some = alone ? [threat] : all, mine = alone ? cores.filter { $0.threat.storm.id == storm.id } : cores
            var rule = Router.StormRule(keep: some.map { .init(threat: $0, margin: margin) }, warned: alone ? [] : maybe, never: alone ? [] : never)
            var reach: Reach?
            for whole in isIn ? [false] : [true, false] {
                if !whole { rule.keep = mine; rule.dislike = some }
                let r = router.reach(from: origin, depart: now, heading: heading, maxSeconds: horizon, storm: rule, until: nil)
                reach = r
                let o = best(r, router: router, threat: threat, rest: alone ? [] : rest, near: alone ? [] : near.storms, cores: mine, you: you, atLeast: already)
                if !o.isEmpty { return (o, r, rule) }
            }
            return ([], reach, rule)
        }
        let found = search(router), reach = found.reach, rule = found.rule
        var options = found.options
        if !options.isEmpty, isIn {
            out.cautions.append(cores.contains { $0.outFrom != nil }
                ? "You're on a storm's hook side now. These lead straight away from its middle, if it keeps going the same way."
                : "You're in a storm's danger area now. These stay out of its core and hook side, if it keeps going the same way.")
        }
        // What a closure or bad road changed.
        if !options.isEmpty, let reach, !router.conditions.touched.isEmpty {
            let open = router.withoutReports
            let usual = open.reach(from: origin, depart: now, heading: heading, maxSeconds: horizon, storm: rule, until: nil)
            for i in options.indices {
                guard let node = reach.node(endingAt: options[i].route) else { continue }
                options[i].route.avoids = router.left(options[i].route, usual: open.route(usual, to: node))
            }
            let mine = Set(options.flatMap(\.route.avoids))
            for o in best(usual, router: open, threat: threat, rest: rest, near: near.storms, cores: cores, you: you, atLeast: already) {
                for t in router.left(options[0].route, usual: o.route) where !mine.contains(t) && !out.avoids.contains(t) { out.avoids.append(t) }
            }
        }
        if options.isEmpty {
            out.why = why(storm: storm, others: near.storms, situation: out.situation, already: already, router: router) { r, alone in search(r, alone: alone).options }
        }
        out.barriers = barriers(options: options, threat: threat, you: you, router: router)
        out.outcome = options.isEmpty ? .noWayOut : .options(options)
        return out
    }

    /// What a drive must never touch: every storm's core and hook side. Nil = you're in a core already, so no road is clear.
    private static func keeps(_ all: [StormThreat], at you: GeoPoint) -> [Router.Keep]? {
        var out: [Router.Keep] = []
        for t in all {
            let core = StormThreat(storm: t.storm, depart: t.depart, coreMiles: StormThreat.middleMiles)
            let q = core.xy(you), d = core.middle(q.x, q.y, 0)
            guard d > core.radius(0), core.fromEdge(q.x, q.y, 0).map({ $0 > core.doubt }) ?? true else { return nil }
            if core.clearance(q.x, q.y, 0) > 0 { out.append(.init(threat: core, margin: coreMargin)) } else {
                out.append(.init(threat: StormThreat(storm: t.storm, depart: t.depart, coreMiles: StormThreat.middleMiles, hook: false), margin: coreMargin, outFrom: d))
            }
        }
        return out
    }

    /// "You're in the core": the reason no road is looked for at all.
    private static func insideWhy(_ all: [StormThreat], at you: GeoPoint) -> [String] {
        all.compactMap { t in
            let core = StormThreat(storm: t.storm, depart: t.depart, coreMiles: StormThreat.middleMiles)
            let q = core.xy(you), d = core.middle(q.x, q.y, 0), name = "\(t.storm.title), \(RouteWords.miles(d)) from its middle"
            let old = core.doubt >= 1 ? " Its position is from \(RouteWords.ago(t.storm.age(now: t.depart))), so more room around it counts." : ""
            if d <= core.radius(0) { return "You're in or right next to a storm's core (\(name)). The app doesn't pick roads from there.\(old)" }
            guard let e = core.fromEdge(q.x, q.y, 0), e <= core.doubt else { return nil }
            return "You're \(e <= 0 ? "inside" : "right at the edge of") a storm's outline on radar (\(name)). The app doesn't pick roads from there.\(old)"
        }
    }

    /// What stops every road: looked at again without the other storms, and without the reported closures.
    private static func why(storm: TrackedStorm, others: [TrackedStorm], situation: Situation?, already: Double, router: Router,
                            search: (Router, Bool) -> [Option]) -> [String] {
        var out: [String] = []
        let reports = !router.conditions.touched.isEmpty, open = router.withoutReports
        func closed(_ o: [Option]) -> String {
            var names: [String] = []
            for e in o.flatMap(\.route.edges) {
                if let t = router.conditions.touched[Int32(e.edge)], t.blocked, let n = router.conditions.blocked(router.network, e.edge), !names.contains(n) { names.append(n) }
            }
            return names.isEmpty ? "" : ": \(names.prefix(3).joined(separator: "; "))"
        }
        let alone = others.isEmpty ? [] : search(router, true), clear = reports ? search(open, false) : []
        let old = ([storm] + others).filter { $0.age(now: router.conditions.now) > TrackedStorm.oldAfter || $0.motion == .unknown }
        if !alone.isEmpty { out.append("Other storms or their warnings are in the way. Roads lead away from this storm, but too close to another one.") }
        if !clear.isEmpty { out.append("Closed or bad roads are in the way\(closed(clear)).") }
        if out.isEmpty, reports, !others.isEmpty {
            let both = search(open, true)
            if !both.isEmpty { out.append("Other storms and closed or bad roads together are in the way\(closed(both)).") }
        }
        if !old.isEmpty, old.contains(where: { $0.id == storm.id }) || !alone.isEmpty || out.isEmpty {
            out.append(old.contains { $0.id == storm.id } ? "This storm's position is old or its motion isn't known, so much more room around it counts as dangerous."
                                                          : "Another storm's position is old or its motion isn't known, so much more room around it counts as dangerous.")
        }
        if out.isEmpty {
            switch situation {
            case .inPath(let m): out.append("No road this app knows gets you clear of it in time. Its danger area may reach you in about \(max(1, Int(m))) min.")
            case .outside: out.append("You're not in its path now, and no road this app knows gets you at least \(Int(gain)) miles farther from it without a risk on the way.")
            default: out.append("No road this app knows gets you clear of it without going through its core or hook side.")
            }
        }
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
    private static func best(_ r: Reach, router: Router, threat: StormThreat, rest: [StormThreat], near: [TrackedStorm], cores: [Router.Keep],
                             you: GeoPoint, atLeast: Double) -> [Option] {
        let net = router.network
        let warned = near.filter { $0.isWarned(at: r.depart) }
        // Nothing ends in a tornado warning, or in a severe one that says a tornado is possible.
        let tornado = warned.filter(\.tornado).compactMap(\.polygon), maybe = warned.filter(\.tornadoPossible).compactMap(\.polygon)
        let severe = warned.filter { !$0.tornado }.compactMap(\.polygon), never = tornado.filter { !Geo.contains($0, you) && !Geo.contains($0, r.origin.point) }.compactMap(Router.Closed.init)
        struct Exit { var node: Int; var side: Side; var octant: Int; var bearing: Double; var clear: Double; var score: Double; var racing: Bool }
        var bestBy: [Int: Exit] = [:]
        for n32 in r.nodes where router.conditions.through[Int(n32)] {
            let n = Int(n32), t = Double(r.seconds[n])
            let p = net.point(node: n), q = threat.xy(p)
            // Quick test first: must be clear right now.
            guard threat.clearance(q.x, q.y, t) >= clear else { continue }
            let c = threat.closest(q.x, q.y, horizon: horizon)
            guard c.miles >= atLeast, !inWarnedArea(p, threat.storm) else { continue }
            guard !rest.contains(where: { reaches($0, p, from: t, for: othersFor) }), !tornado.contains(where: { Geo.contains($0, p) }), !maybe.contains(where: { Geo.contains($0, p) }) else { continue }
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
            let score = t + (side == .left ? 240 : side == .behind ? 360 : 0) + (severe.contains { Geo.contains($0, p) } ? 600 : 0)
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
            // Looked at once more along the finished drive, every few seconds.
            guard let pass = passes(route, cores: cores), !never.contains(where: { $0.meets(route.line) }) else { continue }
            let all = [threat] + rest
            if all.contains(where: { a in route.seconds > 0 && stride(from: 0, through: route.seconds, by: 15).contains { a.clearanceMiles(route.position(at: $0), at: r.depart.addingTimeInterval($0)) < 0 } }) {
                route.cautions.insert("Goes through the edge of a storm's danger area, \(RouteWords.miles(pass.miles)) from its middle at the closest (in \(RouteWords.minutes(pass.at))).", at: 0)
            }
            let end = route.end
            if maybe.contains(where: { g in !Geo.contains(g, you) && (Router.Closed(g)?.meets(route.line) ?? false) }) {
                route.cautions.insert("Goes through a severe thunderstorm warning that says a tornado is possible.", at: 0)
            }
            if severe.contains(where: { Geo.contains($0, end) }) { route.cautions.insert("Ends inside a severe thunderstorm warning.", at: 0) }
            for t in rest {
                let q = t.xy(end), c = t.closest(q.x, q.y, from: route.seconds, horizon: max(horizon, route.seconds))
                if c.miles < 0 { route.cautions.insert("Keep moving when you get there: another storm (\(t.storm.title)) may reach it within the hour.", at: 0); break }
            }
            if e.racing { route.cautions.insert("This runs ahead of the storm, the same way it's going. Any slowdown lets it catch you.", at: 0) }
            let edges = Set(route.edges.map(\.edge))
            // Mostly the same roads as a better one isn't another choice.
            if used.contains(where: { Double($0.intersection(edges).count) > 0.6 * Double(edges.count) }) { continue }
            used.append(edges)
            out.append(Option(route: route, side: e.side, bearing: e.bearing, clearMiles: e.clear, closestMiles: pass.miles, edgeMiles: pass.edge))
            if out.count == 3 { break }
        }
        return out
    }

    /// Does another storm's area get to a place in the next while?
    private static func reaches(_ s: StormThreat, _ p: GeoPoint, from t: Double, for long: Double) -> Bool {
        let q = s.xy(p)
        if s.least(q.x, q.y, t) > (hypot(s.vx, s.vy) + s.growth) * long { return false }
        return s.closest(q.x, q.y, from: t, horizon: t + long).miles < 0
    }

    /// The closest a drive comes to any storm's middle, and when. Nil when it touches a core or hook side after all.
    private static func passes(_ route: Route, cores: [Router.Keep]) -> (miles: Double, at: Double, edge: Double?)? {
        var best = (miles: Double.infinity, at: 0.0, edge: Double?.none), t = 0.0
        // Riding along the timed points once, instead of looking each time up.
        var i = 1
        while true {
            while i < route.points.count - 1, route.points[i].seconds < t { i += 1 }
            let a = route.points[max(0, i - 1)], b = route.points[min(i, route.points.count - 1)]
            let f = b.seconds > a.seconds ? max(0, min(1, (t - a.seconds) / (b.seconds - a.seconds))) : 0
            let p = GeoPoint(lat: a.point.lat + (b.point.lat - a.point.lat) * f, lon: a.point.lon + (b.point.lon - a.point.lon) * f)
            for k in cores {
                let q = k.threat.xy(p), d = k.threat.middle(q.x, q.y, t)
                if d < StormThreat.middleMiles || k.threat.clearance(q.x, q.y, t) < 0 { return nil }
                if d < best.miles { best.miles = d; best.at = t }
                if let e = k.threat.fromEdge(q.x, q.y, t) { best.edge = min(best.edge ?? .infinity, e) }
            }
            if t >= route.seconds { return best }
            t = min(route.seconds, t + 5)
        }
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

/// The storms besides the one you picked, and how old what's known about them is.
public struct OtherStorms: Sendable {
    /// Tornado and severe thunderstorm warnings with a place, and strong radar storms. The picked one may be in here.
    public var storms: [TrackedStorm]
    /// When the warnings, and the radar storms, were last downloaded. Nil = they aren't there.
    public var warnings: Date?, radar: Date?

    public init(storms: [TrackedStorm], warnings: Date?, radar: Date?) {
        self.storms = storms
        self.warnings = warnings
        self.radar = radar
    }

    public static let notChecked = OtherStorms(storms: [], warnings: nil, radar: nil)

    /// Older than this they're called old: new storms and warnings may be missing.
    static let oldAfter: TimeInterval = 10 * 60
    /// Farther than this from you, none can matter within the hour.
    static let farthest = 200.0

    /// The ones that count here, and what couldn't be checked about them.
    func near(_ you: GeoPoint, except picked: TrackedStorm, now: Date) -> (storms: [TrackedStorm], gaps: [String]) {
        var out: [TrackedStorm] = [], gaps: [String] = [], useless = 0, old = 0, still = 0
        for s in storms where s.id != picked.id && s.positions(at: now).contains(where: { Geo.distanceMiles($0, you) < Self.farthest }) {
            if s.age(now: now) > TrackedStorm.uselessAfter { useless += 1; continue }
            if s.age(now: now) > TrackedStorm.oldAfter { old += 1 }
            if s.motion == .unknown { still += 1 }
            out.append(s)
        }
        if warnings == nil, radar == nil { gaps.append("Not checked: other storms. These routes only look at the one you picked.") } else {
            func say(_ d: Date?, _ what: String) {
                guard let d else { gaps.append("Not checked: \(what)."); return }
                let a = now.timeIntervalSince(d)
                if a > Self.oldAfter { gaps.append("Old information about \(what): \(RouteWords.ago(a)). Newer storms aren't in it.") }
            }
            say(warnings, "other storms' warnings")
            say(radar, "radar storms without a warning")
        }
        if old > 0 { gaps.append("\(old) other \(old == 1 ? "storm's position is" : "storms' positions are") over \(Int(TrackedStorm.oldAfter / 60)) minutes old. They're kept farther away from.") }
        if still > 0 { gaps.append("Not known: which way \(still) other \(still == 1 ? "storm is" : "storms are") moving. Only the place \(still == 1 ? "it's" : "they're") in now, and some room around it, is kept clear.") }
        if useless > 0 { gaps.append("Not checked: \(useless) other \(useless == 1 ? "storm" : "storms") with a position over an hour old.") }
        return (out, gaps)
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
