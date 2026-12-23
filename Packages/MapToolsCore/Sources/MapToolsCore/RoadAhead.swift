import Foundation
import StormRadioCore

/// The road you'd be on if you keep going: for "busy road ahead" and "dead zone ahead" without typing a destination.
public struct RoadAhead: Sendable {
    /// From you onward.
    public var line: [GeoPoint]
    /// Miles from you to each point.
    public var miles: [Double]
    public var road: String

    public init(line: [GeoPoint], road: String = "") {
        self.line = line
        self.road = road
        var out = line.isEmpty ? [] : [0.0]
        for i in line.indices.dropFirst() { out.append(out[i - 1] + Geo.distanceMiles(line[i - 1], line[i])) }
        miles = out
    }

    /// A straight line, for when the roads aren't downloaded.
    public init(from p: GeoPoint, heading: Double, miles: Double) {
        self.init(line: [p, Geo.destination(from: p, bearingDegrees: heading, miles: miles)])
    }

    /// Miles down the road to the closest spot to `p`, and how far off the road it is in miles.
    public func nearest(_ p: GeoPoint) -> (ahead: Double, off: Double)? {
        guard line.count > 1 else { return nil }
        let kx = 69.17 * cos(p.lat * .pi / 180), ky = 69.05
        var best: (ahead: Double, off: Double)?
        for i in 1..<line.count {
            let ax = (line[i - 1].lon - p.lon) * kx, ay = (line[i - 1].lat - p.lat) * ky
            let dx = (line[i].lon - line[i - 1].lon) * kx, dy = (line[i].lat - line[i - 1].lat) * ky
            let l = dx * dx + dy * dy, f = l == 0 ? 0 : min(1, max(0, -(ax * dx + ay * dy) / l))
            let off = hypot(ax + dx * f, ay + dy * f)
            if off < (best?.off ?? .infinity) { best = (miles[i - 1] + (miles[i] - miles[i - 1]) * f, off) }
        }
        return best
    }
}

public extension RoadNetwork {
    /// Follows the road you're on: the same road name first, else the straightest way on. Stops where the road ends or
    /// turns more than 60 degrees.
    func ahead(from p: GeoPoint, heading: Double, miles want: Double = 10) -> RoadAhead? {
        guard let s = snap(p, meters: 60, driving: heading) else { return nil }
        func turn(_ a: Double, _ b: Double) -> Double { let d = abs((a - b).truncatingRemainder(dividingBy: 360)); return min(d, 360 - d) }
        let f0 = flags(edge: s.edge)
        let forward = f0.contains(.onewayForward) || !f0.contains(.onewayBack) && turn(heading, s.bearing) <= 90
        let name = self.name(edge: s.edge)
        var points = Router.part(line(edge: s.edge), from: s.fraction, to: forward ? 1 : 0)
        var run = miles(edge: s.edge) * (forward ? 1 - s.fraction : s.fraction)
        var edge = s.edge, node = Int(forward ? edgeB[s.edge] : edgeA[s.edge]), used: Set<Int> = [s.edge]
        while run < want {
            guard points.count > 1 else { break }
            // Starting right at a junction, the piece up to it has no length and no direction.
            let going = Geo.distanceMiles(points[points.count - 2], points[points.count - 1]) < 0.002 && used.count == 1
                ? heading : Geo.bearing(from: points[points.count - 2], to: points[points.count - 1])
            var best: (edge: Int, line: [GeoPoint], score: Double)?
            for e32 in edges(at: node) where !used.contains(Int(e32)) {
                let e = Int(e32), out = Int(edgeA[e]) == node, f = flags(edge: e)
                if out ? f.contains(.onewayBack) : f.contains(.onewayForward) { continue }
                var l = line(edge: e)
                if !out { l.reverse() }
                let t = turn(going, Geo.bearing(from: l[0], to: l[1]))
                guard t <= 60 else { continue }
                let score = t - (!name.isEmpty && self.name(edge: e) == name ? 100 : 0)
                if score < (best?.score ?? .infinity) { best = (e, l, score) }
            }
            guard let b = best else { break }
            used.insert(b.edge)
            points += b.line.dropFirst()
            run += miles(edge: b.edge)
            edge = b.edge
            node = other(edge, from: node)
        }
        return RoadAhead(line: points, road: name)
    }
}

/// How many chasers are on the roads. Only where and when is used, never who.
public enum ChaserTraffic {
    public struct Car: Hashable, Sendable {
        public var point: GeoPoint
        public var time: Date
        public init(point: GeoPoint, time: Date) { self.point = point; self.time = time }
    }

    /// Older positions say little about traffic now.
    public static let maxAge: TimeInterval = 20 * 60

    public static func recent(_ cars: [Car], now: Date) -> [Car] {
        cars.filter { now.timeIntervalSince($0.time) <= maxAge && $0.time.timeIntervalSince(now) < 300 }
    }

    public struct Busy: Hashable, Sendable {
        public var cars: Int
        /// Miles ahead to the first of them.
        public var miles: Double
        public var road: String
        public var text: String {
            "Busy road ahead: \(cars) chasers" + (road.isEmpty ? "" : " on \(road)") + " starting \(RouteWords.miles(miles)) ahead. More are out than share their position."
        }
    }

    /// Five or more chasers within 300 meters of the road in one five-mile stretch ahead.
    public static func busy(_ cars: [Car], ahead: RoadAhead, now: Date, atLeast: Int = 5) -> Busy? {
        let on = recent(cars, now: now).compactMap { c in ahead.nearest(c.point) }.filter { $0.off <= 0.19 && $0.ahead > 0.1 }.map(\.ahead).sorted()
        for i in on.indices {
            let n = on[i...].prefix { $0 <= on[i] + 5 }.count
            if n >= atLeast { return Busy(cars: n, miles: on[i], road: ahead.road) }
        }
        return nil
    }
}

/// Where your own phone had data and where it didn't.
public enum SignalMap {
    public struct Spot: Hashable, Sendable {
        public var point: GeoPoint
        public var time: Date
        public var worked: Bool
        public var latencyMs: Double?
        public init(point: GeoPoint, time: Date, worked: Bool, latencyMs: Double? = nil) {
            self.point = point; self.time = time; self.worked = worked; self.latencyMs = latencyMs
        }
    }

    public enum Quality: String, Sendable { case good, slow, none }

    public static func quality(_ s: Spot) -> Quality { !s.worked ? .none : (s.latencyMs ?? 0) > 1500 ? .slow : .good }

    public struct DeadZone: Hashable, Sendable {
        /// Miles ahead to where it starts, and how long it's known to be.
        public var miles: Double
        public var length: Double
        public var text: String {
            "Your phone lost data \(RouteWords.miles(miles)) ahead before" + (length >= 1 ? ", for about \(RouteWords.miles(length))" : "") + "."
        }
    }

    /// The first stretch ahead where data failed at least twice within 500 meters of the road and hasn't worked there
    /// since. Samples over two years old don't count.
    public static func deadZone(_ spots: [Spot], ahead: RoadAhead, now: Date) -> DeadZone? {
        let near = spots.filter { now.timeIntervalSince($0.time) < 2 * 365 * 86400 }.compactMap { s -> (at: Double, s: Spot)? in
            guard let n = ahead.nearest(s.point), n.off <= 0.31, n.ahead > 0.05 else { return nil }
            return (n.ahead, s)
        }.sorted { $0.at < $1.at }
        let failed = near.filter { f in !f.s.worked && !near.contains { $0.s.worked && $0.s.time > f.s.time && abs($0.at - f.at) < 0.5 } }
        for i in failed.indices {
            var last = failed[i].at, n = 1
            // Two misses belong together when they're within 3 miles and nothing worked between them.
            for f in failed[(i + 1)...] where f.at - last <= 3 && !near.contains(where: { $0.s.worked && $0.at > last && $0.at < f.at }) { last = f.at; n += 1 }
            if n >= 2 { return DeadZone(miles: failed[i].at, length: last - failed[i].at) }
        }
        return nil
    }
}
