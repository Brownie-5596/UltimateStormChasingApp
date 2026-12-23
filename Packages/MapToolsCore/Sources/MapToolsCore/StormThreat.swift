import Foundation
import StormRadioCore

/// A storm the tools can work with: where it is, which way it's going, and how much of that is known.
public struct TrackedStorm: Identifiable, Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case warning(String)
        case radar
        case typed
    }

    public var id: String
    public var title: String
    public var source: Source
    /// Its position(s) at `time`. Two or more points are a line of storms.
    public var points: [GeoPoint]
    public var time: Date
    /// The way it's GOING, degrees (45 = toward the northeast). Nil when it isn't known. NWS warnings and radar
    /// tables give where a storm comes FROM: convert before filling this in.
    public var towardDegrees: Double?
    public var speedMPH: Double?
    /// The warned area.
    public var polygon: GeoShape?
    public var expires: Date?
    public var tornado: Bool

    public init(id: String, title: String, source: Source, points: [GeoPoint], time: Date, towardDegrees: Double?, speedMPH: Double?,
                polygon: GeoShape? = nil, expires: Date? = nil, tornado: Bool = false) {
        self.id = id
        self.title = title
        self.source = source
        self.points = points
        self.time = time
        self.towardDegrees = towardDegrees.map(Geo.normalizeDegrees)
        self.speedMPH = speedMPH
        self.polygon = polygon
        self.expires = expires
        self.tornado = tornado
    }

    /// From a warning. Without a motion line the storm sits in the middle of the warned area with unknown motion.
    public init?(alert: WeatherAlert) {
        let when = alert.motion?.time ?? alert.sent ?? alert.effective ?? alert.issuedTime
        guard let when else { return nil }
        var points = alert.motion?.points ?? []
        if points.isEmpty, let g = alert.geometry, let c = Geo.centroid(g) { points = [c] }
        guard !points.isEmpty else { return nil }
        // `StormMotion.fromDegrees` is where it comes from; `headingDegrees` is where it goes. A 0° / 0 kt line means the
        // forecaster gave no motion (or the storm is parked).
        var toward: Double?, mph: Double?
        if let m = alert.motion {
            mph = m.speedMPH
            if m.speedKnots >= 1 { toward = m.headingDegrees }
        }
        self.init(id: alert.id, title: alert.event, source: .warning(alert.event), points: points, time: when, towardDegrees: toward,
                  speedMPH: mph, polygon: alert.geometry, expires: alert.endTime,
                  tornado: alert.event == "Tornado Warning" || alert.tornadoDetection != .unknown)
    }

    public enum Motion: Hashable, Sendable { case moving, nearlyParked, unknown }

    public var motion: Motion {
        guard let v = speedMPH else { return .unknown }
        if v < 3 { return .nearlyParked }
        return towardDegrees == nil ? .unknown : .moving
    }

    public func age(now: Date) -> TimeInterval { max(0, now.timeIntervalSince(time)) }

    /// Past this the position and motion aren't used at all.
    public static let uselessAfter: TimeInterval = 60 * 60
    /// Past this it's called old and the storm area is drawn bigger.
    public static let oldAfter: TimeInterval = 15 * 60

    /// Where it should be at `date`, moving the way it was.
    public func positions(at date: Date) -> [GeoPoint] {
        guard motion == .moving, let d = towardDegrees, let v = speedMPH else { return points }
        let miles = v * date.timeIntervalSince(time) / 3600
        return points.map { miles < 0 ? Geo.destination(from: $0, bearingDegrees: Geo.normalizeDegrees(d + 180), miles: -miles)
                                      : Geo.destination(from: $0, bearingDegrees: d, miles: miles) }
    }

    /// "moving northeast at 35 mph, as of 6 min ago"
    public func motionText(now: Date) -> String {
        let asOf = "as of \(RouteWords.ago(age(now: now)))"
        switch motion {
        case .moving: return "Moving \(Compass.name(for: towardDegrees!)) at \(Int(speedMPH!.rounded())) mph, \(asOf)"
        case .nearlyParked: return "Nearly parked, \(asOf)"
        case .unknown: return "Motion not known, position \(asOf)"
        }
    }

    /// What about this storm's data should make you careful. Shown above the routes.
    public func cautions(now: Date) -> [String] {
        var out: [String] = []
        let a = age(now: now)
        switch motion {
        case .unknown: out.append("This storm's motion isn't known. These routes only lead away from it, not out of its path.")
        case .nearlyParked: out.append("This storm was nearly parked. It can start moving any way.")
        case .moving: break
        }
        if a > Self.oldAfter { out.append("The storm's position and motion are \(Int(a / 60)) minutes old. It may have turned.") }
        if let e = expires, e < now { out.append("This warning has ended or expired. Look for a newer one.") }
        return out
    }
}

/// The dangerous area moving through time, in flat miles around `origin`. Time is seconds after `depart`.
public struct StormThreat: Sendable {
    /// The storm's own dangerous size (miles from its marked point).
    public static let coreMiles = 5.0

    public let storm: TrackedStorm
    public let origin: GeoPoint
    public let depart: Date
    let pts: [(x: Double, y: Double)]
    /// Miles per second.
    let vx: Double, vy: Double
    /// Radius at t = 0 and its growth (miles, miles per second): the farther ahead, the less sure.
    let r0: Double, growth: Double
    private let kx: Double, ky: Double

    public init(storm: TrackedStorm, depart: Date, coreMiles: Double = StormThreat.coreMiles) {
        self.storm = storm
        self.depart = depart
        let here = storm.positions(at: depart)
        let o = here[0]
        origin = o
        ky = Geo.earthRadiusMiles * .pi / 180
        kx = ky * cos(o.lat * .pi / 180)
        let (kx, ky) = (kx, ky)
        pts = here.map { (($0.lon - o.lon) * kx, ($0.lat - o.lat) * ky) }
        let perHour: Double
        if storm.motion == .moving, let d = storm.towardDegrees, let v = storm.speedMPH {
            vx = v * sin(d * .pi / 180) / 3600
            vy = v * cos(d * .pi / 180) / 3600
            perHour = 0.2 * v + 1
        } else {
            vx = 0; vy = 0
            perHour = 15
        }
        growth = perHour / 3600
        // Time already gone since the storm was marked adds the same doubt.
        r0 = coreMiles + growth * storm.age(now: depart)
    }

    func xy(_ p: GeoPoint) -> (x: Double, y: Double) { ((p.lon - origin.lon) * kx, (p.lat - origin.lat) * ky) }

    func radius(_ t: Double) -> Double { r0 + growth * max(0, t) }

    /// Miles from the edge of the dangerous area at time t (negative = inside).
    func clearance(_ x: Double, _ y: Double, _ t: Double) -> Double { distance(x - vx * t, y - vy * t) - radius(t) }

    public func clearanceMiles(_ p: GeoPoint, at date: Date) -> Double {
        let q = xy(p)
        return clearance(q.x, q.y, date.timeIntervalSince(depart))
    }

    /// Distance to the storm's point or line at t = 0.
    private func distance(_ x: Double, _ y: Double) -> Double {
        var best = Double.infinity
        if pts.count == 1 { return hypot(x - pts[0].x, y - pts[0].y) }
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1], dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy
            let t = l2 == 0 ? 0 : max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / l2))
            best = min(best, hypot(x - a.x - t * dx, y - a.y - t * dy))
        }
        return best
    }

    /// The closest the dangerous area comes in the next `horizon` seconds: (miles, when). The distance to a moving
    /// point is convex in time, so a narrowing search finds the smallest.
    func closest(_ x: Double, _ y: Double, horizon: Double) -> (miles: Double, at: Double) {
        var lo = 0.0, hi = horizon
        for _ in 0..<24 {
            let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
            if clearance(x, y, a) <= clearance(x, y, b) { hi = b } else { lo = a }
        }
        let t = (lo + hi) / 2
        return [(clearance(x, y, 0), 0), (clearance(x, y, t), t), (clearance(x, y, horizon), horizon)].min { $0.0 < $1.0 }!
    }

    /// Is a place dangerous for someone there at time t? Counts the storm from a little before to `margin` seconds
    /// after, so a road is only used when you're off it well before the storm gets there.
    func dangerous(_ x: Double, _ y: Double, _ t: Double, margin: Double) -> Bool {
        clearance(x, y, t) < 0 || clearance(x, y, t + margin) < 0 || clearance(x, y, t + margin / 2) < 0
    }

    /// Storm-relative position: `along` = miles ahead of the storm (negative = behind), `right` = miles to the right of
    /// its path as it moves. Nil without a known motion.
    public func relative(_ p: GeoPoint, at date: Date) -> (along: Double, right: Double)? {
        guard storm.motion == .moving else { return nil }
        let q = xy(p), t = date.timeIntervalSince(depart), v = hypot(vx, vy)
        let cx = pts.map(\.x).reduce(0, +) / Double(pts.count), cy = pts.map(\.y).reduce(0, +) / Double(pts.count)
        let dx = q.x - vx * t - cx, dy = q.y - vy * t - cy
        return ((dx * vx + dy * vy) / v, (dx * vy - dy * vx) / v)
    }
}
