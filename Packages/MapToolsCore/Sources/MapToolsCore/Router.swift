import Foundation
import StormRadioCore

/// One drive over known roads. It's never called safe: `cautions` and `notChecked` always go on screen with it.
public struct Route: Hashable, Sendable, Identifiable {
    public struct TimedPoint: Hashable, Sendable {
        public var point: GeoPoint
        /// Seconds after leaving.
        public var seconds: Double

        public init(point: GeoPoint, seconds: Double) { self.point = point; self.seconds = seconds }
    }

    /// A stretch on one road.
    public struct Leg: Hashable, Sendable, Identifiable {
        public var id: Int
        /// "US 81"; "gravel road" when it has no name.
        public var road: String
        public var surface: RoadSurface
        public var miles: Double
        public var seconds: Double
        /// The way it goes, degrees.
        public var heading: Double

        public init(id: Int, road: String, surface: RoadSurface, miles: Double, seconds: Double, heading: Double) {
            self.id = id
            self.road = road
            self.surface = surface
            self.miles = miles
            self.seconds = seconds
            self.heading = heading
        }
    }

    public var id: String
    public var depart: Date
    public var points: [TimedPoint]
    public var legs: [Leg]
    public var miles: Double
    public var seconds: Double
    public var milesBySurface: [RoadSurface: Double]
    /// Things on this route to know about ("Busy railroad crossing: a train may block it").
    public var cautions: [String]
    /// What nobody could check ("Not checked: road closures."). Never empty unless everything was current.
    public var notChecked: [String]
    /// Closed or bad roads the quickest way would have used ("Closed: I-80, De Soto to West Des Moines"): why this
    /// route goes another way.
    public var avoids: [String] = []
    /// The network's edges in driving order, with the direction (true = a → b).
    public var edges: [Step]

    public struct Step: Hashable, Sendable {
        public var edge: Int
        public var forward: Bool

        public init(edge: Int, forward: Bool) { self.edge = edge; self.forward = forward }
    }

    /// For routes made elsewhere (the drive being followed, tests). Say what wasn't checked: there's no default for it.
    public init(id: String, depart: Date, points: [TimedPoint], legs: [Leg] = [], miles: Double, seconds: Double,
                milesBySurface: [RoadSurface: Double] = [:], cautions: [String] = [], notChecked: [String], edges: [Step] = []) {
        self.id = id
        self.depart = depart
        self.points = points
        self.legs = legs
        self.miles = miles
        self.seconds = seconds
        self.milesBySurface = milesBySurface
        self.cautions = cautions
        self.notChecked = notChecked
        self.edges = edges
    }

    /// "Starts west on I 80". On a divided highway, or when you're standing still, the app may have you on the wrong
    /// side, so this is always shown for you to check.
    public var starts: String {
        guard let a = points.first?.point else { return "" }
        let b = points.first { Geo.distanceMiles(a, $0.point) > 0.05 }?.point ?? end
        guard a != b else { return "" }
        return "Starts \(Compass.name(for: Geo.bearing(from: a, to: b)))" + (legs.first.map { " on \($0.road)" } ?? "")
    }

    public var end: GeoPoint { points.last?.point ?? GeoPoint(lat: 0, lon: 0) }
    public var line: [GeoPoint] { points.map(\.point) }
    public func arrival(_ p: TimedPoint) -> Date { depart.addingTimeInterval(p.seconds) }

    /// Where you'd be `seconds` after leaving.
    public func position(at seconds: Double) -> GeoPoint {
        guard let i = points.firstIndex(where: { $0.seconds >= seconds }) else { return end }
        guard i > 0 else { return points[0].point }
        let a = points[i - 1], b = points[i], f = b.seconds > a.seconds ? (seconds - a.seconds) / (b.seconds - a.seconds) : 0
        return GeoPoint(lat: a.point.lat + (b.point.lat - a.point.lat) * f, lon: a.point.lon + (b.point.lon - a.point.lon) * f)
    }

    /// A stretch of the drive inside something that may move (a storm's core, a warned area).
    public struct Passage: Hashable, Sendable {
        public var enter: TimedPoint
        public var leave: TimedPoint
        /// The route ends inside.
        public var endsInside: Bool
        public var seconds: Double { leave.seconds - enter.seconds }
    }

    /// When and where the drive is inside an area, checked every `step` seconds.
    public func passages(step: Double = 10, inside: (GeoPoint, Date) -> Bool) -> [Passage] {
        var out: [Passage] = [], open: TimedPoint?, last = TimedPoint(point: position(at: 0), seconds: 0), t = 0.0
        while true {
            let here = TimedPoint(point: position(at: t), seconds: t)
            let isIn = inside(here.point, depart.addingTimeInterval(t))
            if isIn, open == nil { open = here }
            if !isIn, let o = open { out.append(Passage(enter: o, leave: last, endsInside: false)); open = nil }
            last = here
            if t >= seconds { break }
            t = min(seconds, t + step)
        }
        if let o = open { out.append(Passage(enter: o, leave: last, endsInside: true)) }
        return out
    }
}

/// Everywhere you can get to from one place, and how fast (one search answers every destination).
public struct Reach: Sendable {
    public let depart: Date
    public let origin: RoadNetwork.Snap
    /// Seconds to each node; infinity = not reached.
    let seconds: [Float]
    /// Edge used to get to each node, and -1 where the drive starts.
    let via: [Int32]
    /// Reached nodes, best first.
    public let nodes: [Int32]

    /// The node a route from this search ends at.
    func node(endingAt route: Route) -> Int? { route.id.split(separator: "-").last.flatMap { Int($0) } }

    public func seconds(node: Int) -> Double? { seconds[node].isFinite ? Double(seconds[node]) : nil }
}

/// Finds drives on the downloaded roads, with no signal. Use it off the main thread; it keeps no state between calls.
public struct Router: Sendable {
    public enum Failure: Error, Equatable, LocalizedError {
        case noRoads, notNearRoad, noRoute

        public var errorDescription: String? {
            switch self {
            case .noRoads: return "The roads for this area aren't downloaded. Map tab › the arrow button › Routing roads."
            case .notNearRoad: return "No known road near here. Check that this state's routing roads are downloaded: Map tab › the arrow button."
            case .noRoute: return "No way there on roads this app knows and your settings allow."
            }
        }
    }

    public let network: RoadNetwork
    public let conditions: RoadConditions

    public init(network: RoadNetwork, conditions: RoadConditions) {
        self.network = network
        self.conditions = conditions
    }

    public init(network: RoadNetwork, rules: RoadRules = RoadRules(), hazards: RoadHazards = .unknown, now: Date) {
        self.init(network: network, conditions: RoadConditions(network: network, rules: rules, hazards: hazards, now: now))
    }

    /// The road you're on. It may itself be a road the router avoids (you're already there).
    public func locate(_ p: GeoPoint, heading: Double? = nil, meters: Double = 3000) throws -> RoadNetwork.Snap {
        guard network.edgeCount > 0, network.covers(p) else { throw Failure.noRoads }
        if let s = network.snap(p, meters: 40, driving: heading) {
            // The near side of a divided highway goes the other way: with a bad fix, your own side can be a bit farther.
            if let heading, network.isAgainst(s, heading: heading),
               let own = network.snap(p, meters: 120, driving: heading, allow: {
                   network.kind(edge: $0) == network.kind(edge: s.edge) && !network.flags(edge: $0).isDisjoint(with: [.onewayForward, .onewayBack])
               }), !network.isAgainst(own, heading: heading) { return own }
            return s
        }
        // Off the road (a yard, a parking lot): the nearest road you'd be willing to use, else any road.
        guard let s = network.snap(p, meters: meters, allow: { conditions.blocked(network, $0) == nil })
            ?? network.snap(p, meters: meters) else { throw Failure.notNearRoad }
        return s
    }

    // MARK: Search

    func roadName(_ e: Int) -> String {
        let n = network.name(edge: e).replacingOccurrences(of: ";", with: " / ")
        return n.isEmpty ? "this road" : n
    }

    /// The other side of a divided highway is right there, and nothing says which side you're on.
    func isSideUnsure(_ s: RoadNetwork.Snap, heading: Double?) -> Bool {
        guard heading == nil, !network.flags(edge: s.edge).isDisjoint(with: [.onewayForward, .onewayBack]) else { return false }
        let way = network.travel(s)
        return network.snap(s.point, meters: 120, driving: Geo.normalizeDegrees(way + 180), allow: { e in
            e != s.edge && network.kind(edge: e) == network.kind(edge: s.edge) && !network.flags(edge: e).isDisjoint(with: [.onewayForward, .onewayBack])
        }).map { network.isAgainst($0, heading: way) } ?? false
    }

    /// One storm the search keeps out of the way of.
    struct Keep: Sendable {
        var threat: StormThreat
        /// Be off a road this many seconds before the area gets there.
        var margin: Double
        /// You start in its hook side, this far from its middle: there you may only go outward, at 15 mph or better.
        var outFrom: Double?

        func isBad(_ x: Double, _ y: Double, _ t: Double) -> Bool {
            if threat.dangerous(x, y, t, margin: margin) { return true }
            guard let d = outFrom, threat.inHook(x, y, t, more: threat.doubt + threat.growth * max(0, t)) else { return false }
            return threat.middle(x, y, t) < d - 0.2 + max(0, t - 45) / 3600 * 15
        }
    }

    /// How the search treats storms.
    struct StormRule: Sendable {
        /// Roads they'd catch you on are never used.
        var keep: [Keep] = []
        /// Being in one of these areas is allowed but costs extra, more the deeper it is.
        var dislike: [StormThreat] = []
        /// Warned areas: three times the cost.
        var warned: [GeoShape] = []
        /// Areas no road is used in, however short the way through.
        var never: [GeoShape] = []

        static let ignore = StormRule()
    }

    /// Everywhere reachable within `maxSeconds`, staying out of the storm's way when one is given.
    public func reach(from origin: RoadNetwork.Snap, depart: Date, heading: Double? = nil, maxSeconds: Double = 3600,
                      avoiding threat: StormThreat? = nil, margin: Double = 300) -> Reach {
        reach(from: origin, depart: depart, heading: heading, maxSeconds: maxSeconds,
              storm: threat.map { StormRule(keep: [Keep(threat: $0, margin: margin)]) } ?? .ignore, until: nil)
    }

    func reach(from origin: RoadNetwork.Snap, depart: Date, heading: Double?, maxSeconds: Double, storm: StormRule,
               until targets: Set<Int32>?) -> Reach {
        let net = network, n = net.nodeCount
        var seconds = [Float](repeating: .infinity, count: n), cost = seconds
        var via = [Int32](repeating: -1, count: n)
        var done = [Bool](repeating: false, count: n)
        var nodes: [Int32] = []
        var heap = Heap()
        var left = targets

        let inWarned: [(GeoShape, south: Double, west: Double, north: Double, east: Double)] = storm.warned.compactMap { g in
            Geo.bounds(g.polygons.flatMap(\.outer)).map { (g, $0.minLat, $0.minLon, $0.maxLat, $0.maxLon) }
        }

        let never = storm.never.compactMap(Closed.init)

        // Leaving: both ways along the road you're on, slower if you have to turn around.
        let e0 = origin.edge
        let flags0 = net.flags(edge: e0)
        let full = net.miles(edge: e0) / conditions.mph(net, e0) * 3600
        for forward in [true, false] {
            let node = Int(forward ? net.edgeB[e0] : net.edgeA[e0])
            // At a junction with a water mark you may take any of its roads, also when the nearest one is a one-way.
            if forward ? flags0.contains(.onewayBack) : flags0.contains(.onewayForward), !conditions.mayLeave(net, e0, from: node, you: origin.point) { continue }
            // You may leave a closed road you're on, but not through water you marked on it.
            if conditions.hasWater(net, e0, spot: origin.fraction, to: forward ? 1 : 0) { continue }
            var t = full * (forward ? 1 - origin.fraction : origin.fraction), turning = 0.0
            if let heading {
                let way = forward ? origin.bearing : origin.bearing + 180
                let d = abs((heading - way).truncatingRemainder(dividingBy: 360))
                if min(d, 360 - d) > 100 { turning = 30 }
            }
            if !storm.keep.isEmpty {
                let first = Self.part(net.line(edge: e0), from: origin.fraction, to: forward ? 1 : 0)
                if storm.keep.contains(where: { crosses($0, first, t0: turning, t1: turning + t) }) { continue }
            }
            if !never.isEmpty {
                let first = Self.part(net.line(edge: e0), from: origin.fraction, to: forward ? 1 : 0)
                if never.contains(where: { $0.meets(first) }) { continue }
            }
            t += turning
            if Float(t) < cost[node] { cost[node] = Float(t); seconds[node] = Float(t); heap.push(Float(t), Int32(node)) }
        }

        while let (c, node32) = heap.pop() {
            let node = Int(node32)
            if done[node] || c > cost[node] { continue }
            done[node] = true
            nodes.append(node32)
            if left != nil { left!.remove(node32); if left!.isEmpty { break } }
            let t0 = Double(seconds[node])
            for e32 in net.edges(at: node) {
                let e = Int(e32)
                guard e32 != via[node] else { continue }
                let forward = Int(net.edgeA[e]) == node
                let next = forward ? Int(net.edgeB[e]) : Int(net.edgeA[e])
                if done[next] { continue }
                let one = net.edgeFlags[e] & 3
                if one != 0, (one == 1) != forward { continue }
                let leaving = !conditions.water.isEmpty && via[node] < 0 && e != e0 && conditions.mayLeave(net, e, from: node, you: origin.point)
                guard let s = conditions.seconds(net, e, leaving: leaving) else { continue }
                let t = t0 + s
                if t > maxSeconds { continue }
                if storm.keep.contains(where: { touches($0, edge: e, from: node, to: next, t0: t0, t1: t) }) { continue }
                if !never.isEmpty {
                    let a = net.point(node: node), b = net.point(node: next), miles = net.miles(edge: e)
                    if never.contains(where: { $0.isNear(a, within: miles) && $0.meets(net.line(edge: e)) }) { continue }
                    if never.contains(where: { $0.isNear(b, within: 0) && Geo.contains($0.shape, b) }) { continue }
                }
                var extra = 0.0
                for threat in storm.dislike {
                    let q = threat.xy(net.point(node: next)), p = threat.xy(net.point(node: node))
                    let deep = min(threat.clearance((p.x + q.x) / 2, (p.y + q.y) / 2, (t0 + t) / 2), threat.clearance(q.x, q.y, t))
                    if deep < 0 { extra += s * (1 - deep) }
                }
                if !inWarned.isEmpty {
                    let p = net.point(node: next)
                    if inWarned.contains(where: { p.lat > $0.south && p.lat < $0.north && p.lon > $0.west && p.lon < $0.east && Geo.contains($0.0, p) }) { extra += 2 * s }
                }
                let new = c + Float(s * conditions.dislike(net, e) + extra)
                if new < cost[next] {
                    cost[next] = new
                    seconds[next] = Float(t)
                    via[next] = e32
                    heap.push(new, Int32(next))
                }
            }
        }
        for i in seconds.indices where !done[i] { seconds[i] = .infinity }
        return Reach(depart: depart, origin: origin, seconds: seconds, via: via, nodes: nodes)
    }

    /// An area a road may not touch.
    struct Closed: Sendable {
        let shape: GeoShape
        private let south: Double, west: Double, north: Double, east: Double

        init?(_ g: GeoShape) {
            guard let b = Geo.bounds(g.polygons.flatMap(\.outer)) else { return nil }
            shape = g
            (south, west, north, east) = (b.minLat, b.minLon, b.maxLat, b.maxLon)
        }

        func isNear(_ p: GeoPoint, within miles: Double) -> Bool {
            let dy = miles / 68, dx = miles / 40
            return p.lat > south - dy && p.lat < north + dy && p.lon > west - dx && p.lon < east + dx
        }

        /// Is any of the line inside, or does it cut across a corner?
        func meets(_ line: [GeoPoint]) -> Bool {
            if line.contains(where: { isNear($0, within: 0) && Geo.contains(shape, $0) }) { return true }
            for (a, b) in zip(line, line.dropFirst()) {
                if max(a.lat, b.lat) < south || min(a.lat, b.lat) > north || max(a.lon, b.lon) < west || min(a.lon, b.lon) > east { continue }
                for ring in shape.polygons.map(\.outer) where ring.count > 2 {
                    var c = ring[ring.count - 1]
                    for d in ring {
                        if AheadLine.cross(a, b, c, d) != nil { return true }
                        c = d
                    }
                }
            }
            return false
        }
    }

    /// Would you be in the storm's way anywhere on this road? Checked every quarter mile or so.
    private func touches(_ k: Keep, edge: Int, from: Int, to: Int, t0: Double, t1: Double) -> Bool {
        let s = k.threat, a = s.xy(network.point(node: from)), b = s.xy(network.point(node: to))
        let miles = network.miles(edge: edge)
        // Far away: nothing on this road can be reached by the storm in that time.
        let speed = hypot(s.vx, s.vy) + s.growth
        if s.least(a.x, a.y, t0) - (k.outFrom == nil ? 0 : StormThreat.hookMiles + StormThreat.edgeMiles) > miles + speed * (t1 - t0 + k.margin) { return false }
        let chord = hypot(b.x - a.x, b.y - a.y)
        if miles > 0.3, miles > chord * 1.02 {
            var line = network.line(edge: edge)
            if Int(network.edgeA[edge]) != from { line.reverse() }
            return crosses(k, line, t0: t0, t1: t1)
        }
        let n = max(1, Int((miles / 0.25).rounded(.up)))
        for i in 1...n {
            let f = Double(i) / Double(n)
            if k.isBad(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, t0 + (t1 - t0) * f) { return true }
        }
        return false
    }

    /// The same along a line driven from its first point at `t0` to its last at `t1`.
    private func crosses(_ k: Keep, _ line: [GeoPoint], t0: Double, t1: Double) -> Bool {
        let q = line.map(k.threat.xy)
        var lengths = [0.0]
        for i in q.indices.dropFirst() { lengths.append(lengths[i - 1] + hypot(q[i].x - q[i - 1].x, q[i].y - q[i - 1].y)) }
        guard let total = lengths.last, total > 0 else { return q.first.map { k.isBad($0.x, $0.y, t0) } ?? false }
        for i in q.indices.dropFirst() {
            let d = lengths[i] - lengths[i - 1], n = max(1, Int((d / 0.25).rounded(.up)))
            for j in 1...n {
                let f = Double(j) / Double(n)
                if k.isBad(q[i - 1].x + (q[i].x - q[i - 1].x) * f, q[i - 1].y + (q[i].y - q[i - 1].y) * f,
                           t0 + (t1 - t0) * (lengths[i - 1] + d * f) / total) { return true }
            }
        }
        return false
    }

    // MARK: Routes

    /// The drive from here to there.
    public func route(from: GeoPoint, to: GeoPoint, depart: Date, heading: Double? = nil, maxSeconds: Double = 6 * 3600,
                      avoiding threat: StormThreat? = nil) throws -> Route {
        let a = try locate(from, heading: heading)
        let b = try locate(to)
        if a.edge == b.edge, let r = sameRoad(a, b, depart: depart) { return r }
        let ends = [net(b, forward: false), net(b, forward: true)]
        let rule = threat.map { StormRule(keep: [Keep(threat: $0, margin: 300)]) } ?? .ignore, targets = Set(ends.map { Int32($0.node) })
        let r = reach(from: a, depart: depart, heading: heading, maxSeconds: maxSeconds,
                      storm: rule, until: targets)
        let full = network.miles(edge: b.edge) / conditions.mph(network, b.edge) * 3600
        let f = network.flags(edge: b.edge)
        let options = ends.compactMap { e -> (node: Int, forward: Bool, total: Double)? in
            guard let s = r.seconds(node: e.node), !(e.forward ? f.contains(.onewayBack) : f.contains(.onewayForward)),
                  !conditions.hasWater(network, b.edge, spot: b.fraction, to: e.forward ? 0 : 1) else { return nil }
            return (e.node, e.forward, s + full * (e.forward ? b.fraction : 1 - b.fraction))
        }
        guard let best = options.min(by: { $0.total < $1.total }) else { throw Failure.noRoute }
        var out = build(r, to: best.node, last: (b, best.forward))
        if !conditions.touched.isEmpty {
            let open = withoutReports
            out.avoids = left(out, usual: open.build(open.reach(from: a, depart: depart, heading: heading, maxSeconds: maxSeconds, storm: rule, until: [Int32(best.node)]),
                                                     to: best.node, last: (b, best.forward)))
        }
        return out
    }

    /// The same roads as if nothing had been reported: what you'd drive on an ordinary day.
    var withoutReports: Router { Router(network: network, conditions: conditions.withoutReports) }

    /// The closed and bad roads that the ordinary way uses and this route doesn't.
    func left(_ route: Route, usual: Route?) -> [String] {
        guard let usual else { return [] }
        let mine = Set(route.edges.map(\.edge))
        var items: [Int] = []
        // On the road you start on, water ahead only turns you the other way.
        for s in usual.edges where !mine.contains(s.edge) || !conditions.water(on: s.edge).isEmpty && !route.edges.contains(s) {
            guard let t = conditions.touched[Int32(s.edge)], t.blocked || t.slow > 1 else { continue }
            for i in t.items where !items.contains(i) {
                switch conditions.hazards.items[i].effect {
                case .blocks: items.append(i)
                case .slows: if !t.blocked { items.append(i) }
                case .mention: break
                }
            }
        }
        return items.map { conditions.hazards.items[$0].title }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func net(_ s: RoadNetwork.Snap, forward: Bool) -> (node: Int, forward: Bool) {
        (Int(forward ? network.edgeA[s.edge] : network.edgeB[s.edge]), forward)
    }

    private func sameRoad(_ a: RoadNetwork.Snap, _ b: RoadNetwork.Snap, depart: Date) -> Route? {
        let forward = b.fraction >= a.fraction, f = network.flags(edge: a.edge)
        if forward ? f.contains(.onewayBack) : f.contains(.onewayForward) { return nil }
        if conditions.hasWater(network, a.edge, spot: a.fraction, to: b.fraction) { return nil }
        return assemble([(a.edge, forward, a.fraction, b.fraction)], depart: depart, id: "same")
    }

    /// The drive to a node found by `reach`.
    public func route(_ r: Reach, to node: Int) -> Route? {
        guard r.seconds(node: node) != nil else { return nil }
        return build(r, to: node, last: nil)
    }

    private func build(_ r: Reach, to node: Int, last: (snap: RoadNetwork.Snap, forward: Bool)?) -> Route {
        var steps: [(edge: Int, forward: Bool, from: Double, to: Double)] = []
        var at = node
        while r.via[at] >= 0 {
            let e = Int(r.via[at]), forward = Int(network.edgeB[e]) == at
            steps.append((e, forward, forward ? 0 : 1, forward ? 1 : 0))
            at = network.other(e, from: at)
        }
        let o = r.origin, first = Int(network.edgeB[o.edge]) == at
        steps.append((o.edge, first, o.fraction, first ? 1 : 0))
        steps.reverse()
        if let last { steps.append((last.snap.edge, last.forward, last.forward ? 0 : 1, last.snap.fraction)) }
        return assemble(steps, depart: r.depart, id: "\(o.edge)-\(node)")
    }

    private func assemble(_ steps: [(edge: Int, forward: Bool, from: Double, to: Double)], depart: Date, id: String) -> Route {
        var points: [Route.TimedPoint] = [], legs: [Route.Leg] = [], miles = 0.0, t = 0.0
        var bySurface: [RoadSurface: Double] = [:]
        var busy = 0, rail = 0, rivers: [String] = [], mentions: [String] = [], gates: [String] = [], unchecked = 0.0
        for (k, s) in steps.enumerated() {
            let line = Self.part(network.line(edge: s.edge), from: s.from, to: s.to)
            let share = abs(s.to - s.from), d = network.miles(edge: s.edge) * share
            let whole = conditions.seconds(network, s.edge) ?? network.miles(edge: s.edge) / conditions.mph(network, s.edge) * 3600
            let dt = whole * share
            var run = 0.0, lengths = [0.0]
            for i in 1..<line.count { run += Geo.distanceMiles(line[i - 1], line[i]); lengths.append(run) }
            for i in line.indices where k == 0 || i > 0 {
                points.append(.init(point: line[i], seconds: t + dt * (run == 0 ? 1 : lengths[i] / run)))
            }
            t += dt
            miles += d
            let surface = network.surface(edge: s.edge), f = network.flags(edge: s.edge)
            bySurface[surface, default: 0] += d
            if f.contains(.railBusy) { busy += 1 } else if f.contains(.rail) { rail += 1 }
            var name = network.name(edge: s.edge).replacingOccurrences(of: ";", with: " / ")
            if f.contains(.river) {
                let at = line[line.count / 2]
                let river = network.rivers.min { Self.near($0.line, at) < Self.near($1.line, at) }?.name ?? "a big river"
                if !rivers.contains(river) { rivers.append(river) }
            }
            if let touch = conditions.touched[Int32(s.edge)] {
                // Water on the part of this road you don't drive isn't on the route, unless you start right at it.
                let dry = conditions.water(on: s.edge).filter { w in
                    !(min(s.from, s.to)...max(s.from, s.to)).contains(w.fraction) && !(k == 0 && abs(w.fraction - s.from) * network.miles(edge: s.edge) <= RoadWater.here)
                }.map(\.item)
                for i in touch.items where !dry.contains(i) && !mentions.contains(conditions.hazards.items[i].title) { mentions.append(conditions.hazards.items[i].title) }
            }
            if f.contains(.gate), conditions.seasonalClosed, !name.isEmpty, !gates.contains(name) { gates.append(name) }
            if let area = conditions.hazards.area {
                let at = line[line.count / 2]
                if Geo.distanceMiles(area.center, at) > area.miles { unchecked += d }
            }
            if name.isEmpty { name = surface == .unknown ? "road" : "\(surface.title.lowercased()) road" }
            if let l = legs.last, l.road == name, l.surface == surface {
                legs[legs.count - 1].miles += d
                legs[legs.count - 1].seconds += dt
            } else if d > 0.005 {
                let h = line.count > 1 ? Geo.bearing(from: line[0], to: line[line.count - 1]) : 0
                legs.append(.init(id: legs.count, road: name, surface: surface, miles: d, seconds: dt, heading: h))
            }
        }
        var cautions = mentions
        var gaps = conditions.gaps
        if unchecked > 0.05, let area = conditions.hazards.area {
            let text = "Closures not checked on \(RouteWords.miles(unchecked)) of this route: road reports were only loaded for \(Int(area.miles)) miles around you."
            cautions.append(text)
            gaps.append(text)
        }
        if points.contains(where: { CanadaBorder.miles($0.point) < CanadaBorder.near }) {
            cautions.append("Goes to the Canadian border. You can't count on crossing: it takes papers and time, and the crossing may be closed.")
        }
        if !gates.isEmpty { cautions.append("Snow gates on \(gates.prefix(3).joined(separator: ", ")). No report says they're shut, but they close in blizzards.") }
        let dirt = bySurface[.dirt] ?? 0, rough = (bySurface[.minmaint] ?? 0) + (bySurface[.trail] ?? 0), unknown = bySurface[.unknown] ?? 0
        if dirt > 0.05 { cautions.append("\(RouteWords.miles(dirt)) of dirt road" + (conditions.mudKnown ? "." : ": it may be mud after rain, and that couldn't be checked.")) }
        if rough > 0.05 { cautions.append("\(RouteWords.miles(rough)) of minimum maintenance road or trail.") }
        if unknown > 0.05 { cautions.append("\(RouteWords.miles(unknown)) where the road surface isn't known.") }
        if busy > 0 { cautions.append(busy == 1 ? "Busy railroad crossing: a train may block it." : "\(busy) busy railroad crossings: a train may block them.") }
        if rail > 0 { cautions.append(rail == 1 ? "1 railroad crossing." : "\(rail) railroad crossings.") }
        if rivers.count == 1 { cautions.append("Crosses the \(rivers[0]). If that bridge is blocked, there may be no other nearby.") }
        if rivers.count > 1 { cautions.append("Crosses these rivers: \(rivers.joined(separator: ", ")). If a bridge is blocked, there may be no other nearby.") }
        return Route(id: id, depart: depart, points: points, legs: legs, miles: miles, seconds: t, milesBySurface: bySurface,
                     cautions: cautions, notChecked: gaps,
                     edges: steps.map { .init(edge: $0.edge, forward: $0.forward) })
    }

    private static func near(_ line: [GeoPoint], _ p: GeoPoint) -> Double {
        line.map { let y = $0.lat - p.lat, x = ($0.lon - p.lon) * 0.7; return x * x + y * y }.min() ?? .infinity
    }

    /// The piece of a line between two fractions of its length (backward when from > to).
    static func part(_ line: [GeoPoint], from: Double, to: Double) -> [GeoPoint] {
        if from > to { return part(line, from: to, to: from).reversed() }
        if from <= 0, to >= 1 { return line }
        var lengths = [0.0]
        for i in 1..<line.count { lengths.append(lengths[i - 1] + Geo.distanceMiles(line[i - 1], line[i])) }
        let total = lengths.last!, a = from * total, b = to * total
        func at(_ d: Double) -> GeoPoint {
            let i = max(1, lengths.firstIndex { $0 >= d } ?? line.count - 1)
            let l = lengths[i] - lengths[i - 1], f = l == 0 ? 0 : (d - lengths[i - 1]) / l
            return GeoPoint(lat: line[i - 1].lat + (line[i].lat - line[i - 1].lat) * f, lon: line[i - 1].lon + (line[i].lon - line[i - 1].lon) * f)
        }
        return [at(a)] + line.indices.filter { lengths[$0] > a && lengths[$0] < b }.map { line[$0] } + [at(b)]
    }

    /// Side roads you could turn onto along a route: places to leave it.
    public struct TurnOff: Hashable, Sendable {
        public var at: Route.TimedPoint
        public var road: String
        public var surface: RoadSurface
        /// The way the side road leaves, degrees.
        public var heading: Double
        /// The only known way out of it is back the way you came.
        public var deadEnd: Bool
    }

    public func turnOffs(along route: Route) -> [TurnOff] {
        var out: [TurnOff] = []
        var t = 0.0
        let used = Set(route.edges.map(\.edge))
        for (i, s) in route.edges.enumerated() {
            let whole = conditions.seconds(network, s.edge) ?? 0
            let share = i == 0 ? min(1, route.firstShare(network)) : 1
            t += whole * share
            guard i < route.edges.count - 1 else { break }
            let node = Int(s.forward ? network.edgeB[s.edge] : network.edgeA[s.edge])
            for e32 in network.edges(at: node) where !used.contains(Int(e32)) && conditions.blocked(network, Int(e32)) == nil {
                let e = Int(e32), forward = Int(network.edgeA[e]) == node, f = network.flags(edge: e)
                if forward ? f.contains(.onewayBack) : f.contains(.onewayForward) { continue }
                var line = network.line(edge: e)
                if !forward { line.reverse() }
                out.append(TurnOff(at: .init(point: network.point(node: node), seconds: t), road: network.name(edge: e),
                                   surface: network.surface(edge: e), heading: Geo.bearing(from: line[0], to: line[line.count - 1]),
                                   deadEnd: isDeadEnd(edge: e, from: node)))
            }
        }
        return out
    }

    /// Going down this road, is there no way on except back? Roads you wouldn't use don't count as a way on.
    public func isDeadEnd(edge: Int, from node: Int) -> Bool { !conditions.through[network.other(edge, from: node)] }
}

private extension Route {
    /// How much of the first road piece the route covers.
    func firstShare(_ net: RoadNetwork) -> Double {
        guard let f = edges.first, let l = points.first?.point else { return 1 }
        let line = net.line(edge: f.edge), total = net.miles(edge: f.edge)
        guard total > 0 else { return 1 }
        return Geo.distanceMiles(l, f.forward ? line[line.count - 1] : line[0]) / total
    }
}

/// A plain binary heap of (cost, node). Old entries are skipped when they come out.
struct Heap {
    private var keys: [Float] = []
    private var nodes: [Int32] = []

    mutating func push(_ k: Float, _ n: Int32) {
        keys.append(k); nodes.append(n)
        var i = keys.count - 1
        while i > 0 {
            let p = (i - 1) / 2
            if keys[p] <= k { break }
            keys[i] = keys[p]; nodes[i] = nodes[p]
            i = p
        }
        keys[i] = k; nodes[i] = n
    }

    mutating func pop() -> (Float, Int32)? {
        guard let k = keys.first else { return nil }
        let n = nodes[0], lastK = keys.removeLast(), lastN = nodes.removeLast()
        guard !keys.isEmpty else { return (k, n) }
        var i = 0
        while true {
            var c = 2 * i + 1
            if c >= keys.count { break }
            if c + 1 < keys.count, keys[c + 1] < keys[c] { c += 1 }
            if keys[c] >= lastK { break }
            keys[i] = keys[c]; nodes[i] = nodes[c]
            i = c
        }
        keys[i] = lastK; nodes[i] = lastN
        return (k, n)
    }
}
