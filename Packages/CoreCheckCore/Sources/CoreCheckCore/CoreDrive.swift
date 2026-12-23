import Foundation
import StormRadioCore
import MapToolsCore

/// How the road you're on meets a core: when, for how long, on what surface, and where you could leave it. It only ever
/// follows the road you're already on; it never picks a way in.
public struct CoreDrive: Hashable, Sendable {
    public struct Spot: Hashable, Sendable {
        public var point: GeoPoint
        /// Miles and seconds from you.
        public var miles: Double
        public var seconds: Double
    }

    /// A road you could turn onto that isn't a dead end.
    public struct Exit: Hashable, Sendable {
        public var at: Spot
        /// "US 81", or "gravel road" without a name.
        public var road: String
        public var surface: RoadSurface
        /// The way it leaves, degrees.
        public var heading: Double
        /// It's behind you: you'd turn around.
        public var behind: Bool

        /// "north on US 81, 1.2 mi ahead"
        public var text: String {
            "\(Compass.name(for: heading)) on \(road), \(RouteWords.miles(at.miles)) \(behind ? "behind you" : "ahead")"
        }
    }

    public enum Side: String, Hashable, Sendable {
        case front, right, behind, left
        /// The storm's motion isn't known.
        case unknown

        public var title: String {
            switch self {
            case .front: return "From in front of the storm"
            case .right: return "From its right side, where the inflow and hook usually are"
            case .behind: return "From behind the storm"
            case .left: return "From its left side"
            case .unknown: return "Side not known"
            }
        }
    }

    public enum Meeting: Hashable, Sendable {
        /// You're in it now.
        case inside
        case ahead
        /// This road doesn't meet it in the next half hour, if both keep going.
        case misses
    }

    public var meeting: Meeting
    public var road: String
    public var heading: Double
    public var enter: Spot?
    public var leave: Spot?
    public var side: Side?
    /// First place on this road in the storm's hook side (nil = none found).
    public var hook: Spot?
    /// Miles of each surface through the core, between the exits on each side.
    public var surfaces: [RoadSurface: Double]
    /// Before the core (or behind you when inside), and after it.
    public var before: Exit?
    public var after: Exit?
    /// Why this road can't be driven ("Closed: US 81 near Grafton"), with where.
    public var blocked: (what: String, at: Spot)? { blockedWhat.flatMap { w in blockedAt.map { (w, $0) } } }
    var blockedWhat: String?
    var blockedAt: Spot?
    /// The road ends or turns off sharply inside the core or soon after.
    public var endsInCore: Bool
    /// `.misses` only: this road stops or turns off here, so nothing past it was looked at.
    public var stopsAt: Spot?
    /// What nobody could check about these roads ("Not checked: road closures.").
    public var gaps: [String]
    /// Reports on or right by the way through that don't block it ("No travel advised: I 29").
    public var reported: [String] = []
    /// Points along the part up to a few minutes after the core, for looking at other storms next to it.
    var line: [Spot]

    public var minutesInside: Double? { enter.flatMap { e in leave.map { ($0.seconds - e.seconds) / 60 } } }

    public enum Failure: Error, Equatable, LocalizedError {
        case noRoads, notOnRoad
        public var errorDescription: String? {
            switch self {
            case .noRoads: return "The routing roads for this area aren't downloaded. Map tab › the arrow button › Routing roads."
            case .notOnRoad: return "You're not on a road this app knows, so the way through can't be checked."
            }
        }
    }

    /// Water you marked counts as on a line this close to it (miles).
    static let atWater = 0.05
    static let lookSeconds = 1800.0, lookMiles = 45.0
    /// The slowest you'd likely be in heavy rain and hail.
    static let mphInCore = 40.0
    /// How far past the core a way out may be, and how far behind you.
    static let afterMiles = 8.0, behindMiles = 8.0

    // MARK: -

    private struct Piece { var edge: Int; var miles: Double; var line: [GeoPoint]; var end: GeoPoint }

    /// Follows the road from `you` in the direction of `heading`. Slow (tens of milliseconds): call it off the main thread.
    public static func check(from you: GeoPoint, heading: Double, storm: CoreStorm, others: [CoreStorm] = [], network: RoadNetwork,
                             conditions: RoadConditions, now: Date) throws -> CoreDrive {
        guard network.edgeCount > 0, network.covers(you) else { throw Failure.noRoads }
        guard let ahead = network.ahead(from: you, heading: heading, miles: lookMiles), ahead.line.count > 1 else { throw Failure.notOnRoad }
        let pieces = Self.pieces(ahead.line, network)
        guard !pieces.isEmpty else { throw Failure.notOnRoad }

        // Drive it, slower inside the core.
        var spots: [Spot] = [Spot(point: ahead.line[0], miles: 0, seconds: 0)]
        var pieceAt: [Int] = [0], pieceEnd: [Int] = []
        var enter: Int?, leave: Int?
        func isIn(_ s: Spot) -> Bool { storm.miles(to: s.point, at: now.addingTimeInterval(s.seconds)) <= pad(storm, now: now, seconds: s.seconds) }
        if isIn(spots[0]) { enter = 0 }
        // Far enough: half an hour without meeting it, or well past it.
        func farEnough(_ s: Spot) -> Bool {
            if let l = leave { return s.miles > spots[l].miles + afterMiles }
            return enter == nil && s.seconds > lookSeconds
        }
        outer: for (k, p) in pieces.enumerated() {
            let mph = conditions.mph(network, p.edge)
            for i in 1..<p.line.count {
                let a = p.line[i - 1], b = p.line[i], d = Geo.distanceMiles(a, b), n = max(1, Int((d / 0.1).rounded(.up)))
                for j in 1...n {
                    let f = Double(j) / Double(n), last = spots[spots.count - 1]
                    let q = GeoPoint(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f)
                    let v = enter != nil && leave == nil ? min(mph, mphInCore) : mph
                    let s = Spot(point: q, miles: last.miles + d / Double(n), seconds: last.seconds + d / Double(n) / v * 3600)
                    spots.append(s); pieceAt.append(k)
                    if isIn(s) { if enter == nil { enter = spots.count - 1 } else if leave != nil { leave = nil } }
                    else if enter != nil, leave == nil { leave = spots.count - 1 }
                }
            }
            pieceEnd.append(spots.count - 1)
            if farEnough(spots[spots.count - 1]) { break outer }
        }
        let driven = pieces.prefix(pieceEnd.count)

        // Side roads at each junction. One counts as a way out only when the first miles of it stay clear of this core, its
        // hook side and other storms. Paved first, then gravel: dirt and unknown surfaces don't count.
        let used = Set(driven.map(\.edge)), clear = Clear(storm: storm, others: others, network: network, conditions: conditions, now: now)
        func exit(at k: Int) -> Exit? {
            let at = spots[pieceEnd[k]]
            return best(sideRoads(at: driven[k].end, not: used, network: network, conditions: conditions), at: at, behind: false, clear)
        }
        func firstExit(_ order: some Sequence<Int>, _ ok: (Int) -> Bool) -> Exit? {
            for k in order where ok(pieceEnd[k]) { if let e = exit(at: k) { return e } }
            return nil
        }

        let names = driven.map { name($0.edge, network) }
        var out = CoreDrive(meeting: enter == nil ? .misses : enter == 0 ? .inside : .ahead, road: names.first ?? "", heading: heading,
                            enter: enter.map { spots[$0] }, leave: leave.map { spots[$0] }, side: nil, hook: nil, surfaces: [:], before: nil,
                            after: nil, blockedWhat: nil, blockedAt: nil, endsInCore: false, gaps: [], line: [])
        var from = 0, to = spots.count - 1
        if enter == nil, let end = spots.last, end.seconds < lookSeconds { out.stopsAt = end }
        if let enter {
            // A junction within half a mile of the edge isn't out of it.
            let past = leave.flatMap { l in spots.indices.first { spots[$0].miles >= spots[l].miles + 0.5 } }
            out.after = past.flatMap { c in firstExit(pieceEnd.indices) { $0 >= c && spots[$0].miles <= spots[c].miles + afterMiles } }
            out.before = firstExit(pieceEnd.indices.reversed()) { $0 < enter && spots[$0].miles <= spots[enter].miles - 0.5 }
                ?? behind(you, heading: heading, storm: storm, network: network, conditions: conditions, now: now, clear)
            out.endsInCore = leave == nil
            from = out.before.flatMap { b in b.behind ? 0 : spots.firstIndex { $0.miles >= b.at.miles } } ?? 0
            to = out.after.flatMap { a in spots.firstIndex { $0.miles >= a.at.miles } } ?? (leave.map { l in spots.indices.last { spots[$0].miles <= spots[l].miles + 2 } ?? l } ?? spots.count - 1)
            out.side = side(storm, at: spots[enter], now: now)
        }
        for i in from..<max(from, to) where i + 1 < spots.count {
            out.surfaces[network.surface(edge: driven[pieceAt[i + 1]].edge), default: 0] += spots[i + 1].miles - spots[i].miles
        }
        // Closed or not drivable. The first road is one you're already on: only water you marked ahead on it counts.
        for i in spots.indices where i <= to && i > 0 {
            guard pieceAt[i] > 0 else {
                let part = [spots[i - 1].point, spots[i].point]
                guard let w = conditions.water(on: driven[0].edge).first(where: { miles($0.point, to: part) <= atWater }) else { continue }
                out.blockedWhat = w.title; out.blockedAt = spots[i]; break
            }
            if let why = conditions.blocked(network, driven[pieceAt[i]].edge) { out.blockedWhat = why; out.blockedAt = spots[i]; break }
        }
        // The hook side, from now until 5 minutes after the core.
        let until = (leave.map { spots[$0].seconds } ?? lookSeconds) + 300
        let near = spots.filter { $0.seconds <= max(until, spots[to].seconds) }
        if storm.tracked.motion == .moving {
            let hook = Hook(storm, now: now)
            for (i, s) in near.enumerated() where (i % 2 == 0 || i == near.count - 1) && s.seconds <= until && hook.has(s.point, s.seconds) { out.hook = s; break }
        }
        out.line = near.enumerated().filter { $0.offset % 5 == 0 || $0.offset == near.count - 1 }.map(\.element)
        var kinds: [RoadHazards.Kind] = [.closures, .flooding]
        if out.surfaces.contains(where: { $0.key != .paved && $0.value > 0.05 }) { kinds.append(.mud) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago") ?? .current
        if [10, 11, 12, 1, 2, 3, 4].contains(cal.component(.month, from: now)) { kinds.append(.winter) }
        out.gaps = gaps(conditions, now: now, kinds: kinds)
        out.reported = reported(conditions.hazards.items, along: spots[0...min(max(from, to), spots.count - 1)])
        return out
    }

    /// How far past the outline counts as inside: half a mile, growing with time because storms speed up, slow down and
    /// grow (a tenth of the storm's speed).
    static func pad(_ storm: CoreStorm, now: Date, seconds: Double) -> Double {
        0.5 + 0.1 * (storm.speedMPH ?? 30) * (max(0, storm.age(now: now)) + seconds) / 3600
    }

    static func side(_ storm: CoreStorm, at s: Spot, now: Date) -> Side {
        guard let r = StormThreat(storm: storm.tracked, depart: now).relative(s.point, at: now.addingTimeInterval(s.seconds)) else { return .unknown }
        // 0 = straight ahead of the storm, 90 = its right side.
        let a = Geo.normalizeDegrees(atan2(r.right, r.along) * 180 / .pi)
        switch a {
        case 30..<160: return .right
        case 160..<215: return .behind
        case 215..<330: return .left
        default: return .front
        }
    }

    /// The nearest turn-off back the way you came that's outside the core.
    private static func behind(_ you: GeoPoint, heading: Double, storm: CoreStorm, network: RoadNetwork, conditions: RoadConditions, now: Date, _ clear: Clear) -> Exit? {
        guard let back = network.ahead(from: you, heading: Geo.normalizeDegrees(heading + 180), miles: behindMiles), back.line.count > 1 else { return nil }
        let pieces = pieces(back.line, network), used = Set(pieces.map(\.edge))
        var miles = 0.0, seconds = 0.0, wasOut = false
        for (k, p) in pieces.enumerated() {
            if k > 0, conditions.blocked(network, p.edge) != nil { return nil }
            if conditions.water(on: p.edge).contains(where: { Self.miles($0.point, to: p.line) <= atWater }) { return nil }
            miles += p.miles
            seconds += p.miles / conditions.mph(network, p.edge) * 3600
            guard storm.miles(to: p.end, at: now.addingTimeInterval(seconds)) > pad(storm, now: now, seconds: seconds) else {
                if wasOut { return nil }    // Back into it.
                continue
            }
            wasOut = true
            // Turning around into the hook side or another storm isn't a way out.
            guard clear.isClear(p.end, seconds) else { return nil }
            let at = Spot(point: p.end, miles: miles, seconds: seconds)
            if let e = best(sideRoads(at: p.end, not: used, network: network, conditions: conditions), at: at, behind: true, clear) { return e }
        }
        return nil
    }

    private static func best(_ roads: [SideRoad], at: Spot, behind: Bool, _ clear: Clear) -> Exit? {
        for s in [RoadSurface.paved, .gravel] {
            for e in roads where e.surface == s && clear.isClear(from: at, heading: e.heading) {
                return Exit(at: at, road: e.road, surface: e.surface, heading: e.heading, behind: behind)
            }
        }
        return nil
    }

    /// The hook side of a storm: back right, wider the farther ahead in time.
    struct Hook {
        let storm: CoreStorm, now: Date, threat: StormThreat
        init(_ s: CoreStorm, now: Date) { storm = s; self.now = now; threat = StormThreat(storm: s.tracked, depart: now) }

        func has(_ p: GeoPoint, _ seconds: Double) -> Bool {
            let perHour: Double = 0.2 * (storm.speedMPH ?? 0) + 1, hours: Double = (max(0, storm.age(now: now)) + seconds) / 3600
            let more: Double = min(3, perHour * hours)
            return StormSide.zone(p, at: now.addingTimeInterval(seconds), threat: threat, more: more) == .hook
        }
    }

    /// Is a place, or the first miles of a road, clear of this core, its hook side and other storms at the time you'd be there?
    struct Clear {
        static let exitMiles = 5.0
        let storm: CoreStorm, others: [CoreStorm], hooks: [Hook]
        let network: RoadNetwork, conditions: RoadConditions, now: Date
        /// Water you marked: a road that runs into it within the first miles isn't a way out.
        let water: [GeoPoint]

        init(storm: CoreStorm, others: [CoreStorm], network: RoadNetwork, conditions: RoadConditions, now: Date) {
            self.storm = storm
            self.others = others.filter { $0.id != storm.id && Self.matters($0) }
            // Another storm's hook side matters when it shows any rotation.
            hooks = ([storm] + self.others.filter { CoreVerdict.rotation($0, CoreCheckSettings.defaults.limits).level > .lower || $0.lowShear == nil || $0.probTor == nil })
                .filter { $0.tracked.motion == .moving }.map { Hook($0, now: now) }
            self.network = network; self.conditions = conditions; self.now = now
            water = conditions.water.values.flatMap { $0.map(\.point) }
        }

        /// Every storm except a shower with nothing in it.
        static func matters(_ c: CoreStorm) -> Bool {
            CoreVerdict.stormReasons(c, trend: nil, warnings: [], reports: [], now: c.time, limits: CoreCheckSettings.defaults.limits).contains { $0.id != "trend" && $0.id != "beam" }
        }

        func isClear(_ p: GeoPoint, _ seconds: Double) -> Bool {
            let at = now.addingTimeInterval(seconds)
            for c in [storm] + others where c.miles(to: p, at: at) <= CoreDrive.pad(c, now: now, seconds: seconds) { return false }
            return !hooks.contains { $0.has(p, seconds) }
        }

        func isClear(from s: Spot, heading: Double) -> Bool {
            guard isClear(s.point, s.seconds), let ahead = network.ahead(from: s.point, heading: heading, miles: Self.exitMiles) else { return false }
            var miles = 0.0, last = s.point
            for (a, b) in zip(ahead.line, ahead.line.dropFirst()) {
                let d = Geo.distanceMiles(a, b), n = max(1, Int((d / 0.25).rounded(.up)))
                for j in 1...n {
                    let f = Double(j) / Double(n), run = miles + d * f
                    if run > Self.exitMiles { return true }
                    // 45 mph: slower than most of these roads.
                    let q = GeoPoint(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f)
                    if !water.isEmpty, water.contains(where: { CoreDrive.miles($0, to: [last, q]) <= CoreDrive.atWater }) { return false }
                    last = q
                    if !isClear(q, s.seconds + run / 45 * 3600) { return false }
                }
                miles += d
            }
            return true
        }
    }

    /// The network's roads under a line that was made from them.
    private static func pieces(_ line: [GeoPoint], _ net: RoadNetwork) -> [Piece] {
        var out: [Piece] = []
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i], d = Geo.distanceMiles(a, b)
            guard d > 0.0005 else { continue }
            let mid = GeoPoint(lat: (a.lat + b.lat) / 2, lon: (a.lon + b.lon) / 2)
            guard let s = net.snap(mid, meters: 5, heading: Geo.bearing(from: a, to: b)) else { continue }
            if let l = out.last, l.edge == s.edge {
                out[out.count - 1].miles += d
                out[out.count - 1].line.append(b)
                out[out.count - 1].end = b
            } else { out.append(Piece(edge: s.edge, miles: d, line: [a, b], end: b)) }
        }
        return out
    }

    private static func name(_ e: Int, _ net: RoadNetwork) -> String {
        let n = net.name(edge: e).replacingOccurrences(of: ";", with: " / ")
        if !n.isEmpty { return n }
        let s = net.surface(edge: e)
        return s == .unknown ? "road" : "\(s.title.lowercased()) road"
    }

    private struct SideRoad { var road: String; var surface: RoadSurface; var heading: Double }

    /// Roads you could turn onto at a junction and get somewhere by.
    private static func sideRoads(at p: GeoPoint, not used: Set<Int>, network: RoadNetwork, conditions: RoadConditions) -> [SideRoad] {
        guard let node = network.nearestNode(to: p, meters: 3) else { return [] }
        let router = Router(network: network, conditions: conditions)
        return network.exits(node: node).filter { x in
            x.allowed && x.to != node && !used.contains(x.edge) && conditions.blocked(network, x.edge) == nil && !router.isDeadEnd(edge: x.edge, from: node)
        }.map { SideRoad(road: name($0.edge, network), surface: network.surface(edge: $0.edge), heading: $0.heading) }
    }

    // MARK: What's reported on the way

    /// What `RoadConditions.gaps` says, without the kinds that don't matter here: mud on a paved road, ice in summer.
    /// Closures that couldn't be put on a road stay in, wherever they are.
    static func gaps(_ c: RoadConditions, now: Date, kinds: [RoadHazards.Kind]) -> [String] {
        let all = Set(c.hazards.gaps(now: c.now, kinds: RoadHazards.Kind.allCases))
        return c.hazards.gaps(now: now, kinds: kinds) + c.gaps.filter { !all.contains($0) }
    }

    /// Reports that don't block a road (no travel advised, a crash, ice, a road or ramp closed) within a quarter mile of
    /// the way through. One on a road that only crosses it is included too.
    static func reported(_ items: [RoadHazards.Item], along spots: ArraySlice<Spot>) -> [String] {
        var out: [String] = []
        for i in items where i.effect != .blocks && !out.contains(i.title) {
            let lines = i.lines + (i.point.map { [[$0]] } ?? [])
            if spots.contains(where: { s in lines.contains { miles(s.point, to: $0) <= 0.25 } || i.areas.contains { Geo.contains($0, s.point) } }) { out.append(i.title) }
        }
        return out
    }

    private static func miles(_ p: GeoPoint, to line: [GeoPoint]) -> Double {
        let ky = 69.09, kx = ky * cos(p.lat * .pi / 180)
        let q = line.map { (x: ($0.lon - p.lon) * kx, y: ($0.lat - p.lat) * ky) }
        guard let first = q.first else { return .infinity }
        var best = hypot(first.x, first.y)
        for (a, b) in zip(q, q.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
            let t = len > 0 ? max(0, min(1, -(a.x * dx + a.y * dy) / len)) : 0
            best = min(best, hypot(a.x + t * dx, a.y + t * dy))
        }
        return best
    }
}
