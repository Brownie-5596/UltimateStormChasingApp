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
    /// The storm itself as radar outlined it at `time`: it can reach many miles from the middle. Nil when there's none.
    public var outline: [GeoPoint]?
    public var expires: Date?
    /// A Tornado Warning (or a strong tornado chance on radar).
    public var tornado: Bool
    /// A severe thunderstorm warning whose tags say a tornado is possible. Not a tornado warning.
    public var tornadoPossible = false

    public init(id: String, title: String, source: Source, points: [GeoPoint], time: Date, towardDegrees: Double?, speedMPH: Double?,
                polygon: GeoShape? = nil, expires: Date? = nil, tornado: Bool = false, outline: [GeoPoint]? = nil) {
        self.outline = outline.flatMap { $0.count >= 3 ? $0 : nil }
        self.id = id
        self.title = title
        self.source = source
        self.points = points
        self.time = time
        self.towardDegrees = towardDegrees.flatMap { $0.isFinite ? Geo.normalizeDegrees($0) : nil }
        self.speedMPH = speedMPH.flatMap { $0.isFinite ? $0 : nil }
        self.polygon = polygon
        self.expires = expires
        self.tornado = tornado
    }

    /// A radar storm from its outline. Its middle is the outline's: NOAA's file gives a middle too, but cut to whole
    /// degrees, up to 55 miles off.
    public static func radar(id: String, title: String, outline: [GeoPoint], time: Date, towardDegrees: Double?, speedMPH: Double?,
                             tornado: Bool) -> TrackedStorm? {
        guard outline.count >= 3, let c = Geo.centroid(GeoShape(ring: outline)) else { return nil }
        return TrackedStorm(id: id, title: title, source: .radar, points: [c], time: time, towardDegrees: towardDegrees, speedMPH: speedMPH,
                            tornado: tornado, outline: outline)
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
        // The event's own number stays the same through its updates, so your pick and your routes stay when it's re-issued.
        self.init(id: alert.primaryVTEC?.eventKey ?? alert.id, title: alert.event, source: .warning(alert.event), points: points, time: when, towardDegrees: toward,
                  speedMPH: mph, polygon: alert.geometry, expires: alert.endTime,
                  tornado: alert.event == "Tornado Warning")
        tornadoPossible = !tornado && alert.tornadoDetection != .unknown
    }

    public enum Motion: Hashable, Sendable { case moving, nearlyParked, unknown }

    public var motion: Motion {
        guard let v = speedMPH, v <= Self.fastest else { return .unknown }
        if v < 3 { return .nearlyParked }
        return towardDegrees == nil ? .unknown : .moving
    }

    /// No storm moves faster. NOAA's radar file gives hundreds of miles an hour now and then, likely when storms split or merge.
    public static let fastest = 100.0

    /// Its warned area still counts then.
    func isWarned(at date: Date) -> Bool { polygon != nil && (expires ?? .distantFuture) > date }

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

    /// Its outline moved along to `date`.
    public func outline(at date: Date) -> [GeoPoint]? {
        guard let outline else { return nil }
        guard motion == .moving, let d = towardDegrees, let v = speedMPH else { return outline }
        let miles = v * date.timeIntervalSince(time) / 3600
        return outline.map { Geo.destination(from: $0, bearingDegrees: Geo.normalizeDegrees(miles < 0 ? d + 180 : d), miles: abs(miles)) }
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

/// The dangerous area moving through time, in flat miles around `origin`. Time is seconds after `depart`. It's a circle
/// around the storm's marked point plus its hook side (back right), and the storm's outline with some room around it when
/// radar gives one. The escape check and the storm side check both use
/// this one, so they can't disagree about where the danger is.
public struct StormThreat: Sendable {
    /// The storm's own dangerous size (miles from its marked point).
    public static let coreMiles = 5.0
    /// Around the marked point nothing leads you closer than this, ever: heavy rain, hail and any tornado.
    public static let middleMiles = 3.0
    /// How far the hook side reaches, back and to the right.
    public static let hookMiles = 7.0
    /// Room around the storm's outline: hail and wind reach past it.
    public static let edgeMiles = 2.0

    public let storm: TrackedStorm
    public let origin: GeoPoint
    public let depart: Date
    let pts: [(x: Double, y: Double)]
    /// Miles per second.
    let vx: Double, vy: Double
    /// Radius at t = 0 and its growth (miles, miles per second): the farther ahead, the less sure.
    let r0: Double, growth: Double
    private let kx: Double, ky: Double
    /// The way it moves (length 1), when that's known: without it nobody can say where its hook is.
    private let ux: Double, uy: Double
    private let hook: Bool
    /// The outline at t = 0, and how far it reaches from the marked point.
    private let ring: [(x: Double, y: Double)], ringReach: Double
    /// Room kept around it (miles).
    private let room: Double
    /// What the age of the data adds to every distance (miles).
    let doubt: Double

    /// `hook: false` leaves the hook side out (for choosing where to stand, which warns about it instead).
    public init(storm: TrackedStorm, depart: Date, coreMiles: Double = StormThreat.coreMiles, hook: Bool = true) {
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
            ux = sin(d * .pi / 180); uy = cos(d * .pi / 180)
            self.hook = hook
        } else {
            vx = 0; vy = 0; ux = 0; uy = 0
            self.hook = false
            perHour = 15
        }
        growth = perHour / 3600
        // Time already gone since the storm was marked adds the same doubt.
        doubt = growth * storm.age(now: depart)
        // In its core you're inside the outline itself.
        room = coreMiles < Self.coreMiles ? 0 : Self.edgeMiles
        ring = (storm.outline(at: depart) ?? []).map { (($0.lon - o.lon) * kx, ($0.lat - o.lat) * ky) }
        ringReach = ring.map { hypot($0.x, $0.y) }.max() ?? 0
        r0 = coreMiles + doubt
    }

    func xy(_ p: GeoPoint) -> (x: Double, y: Double) { ((p.lon - origin.lon) * kx, (p.lat - origin.lat) * ky) }

    func radius(_ t: Double) -> Double { r0 + growth * max(0, t) }

    /// Miles from the edge of the dangerous area at time t (negative = inside).
    func clearance(_ x: Double, _ y: Double, _ t: Double) -> Double {
        let px = x - vx * t, py = y - vy * t, more = doubt + growth * max(0, t)
        var out = distance(px, py) - radius(t), around = room
        if hook, let d = hookDistance(px, py) {
            out = min(out, d - Self.hookMiles - more)
            around = Self.edgeMiles
        }
        // The outline only when it can matter: it has many corners.
        if !ring.isEmpty, hypot(px, py) - ringReach - around - more < out { out = min(out, edge(px, py) - around - more) }
        return out
    }

    /// Miles to the storm's outline, negative inside it.
    private func edge(_ px: Double, _ py: Double) -> Double {
        guard var a = ring.last else { return .infinity }
        var best = Double.infinity, isIn = false
        for b in ring {
            let dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy
            let f = l2 == 0 ? 0 : max(0, min(1, ((px - a.x) * dx + (py - a.y) * dy) / l2))
            best = min(best, hypot(px - a.x - f * dx, py - a.y - f * dy))
            if (b.y > py) != (a.y > py), px < (a.x - b.x) * (py - b.y) / (a.y - b.y) + b.x { isIn.toggle() }
            a = b
        }
        return isIn ? -best : best
    }

    /// Miles from the storm's outline at time t (negative inside), or nil without one.
    func fromEdge(_ x: Double, _ y: Double, _ t: Double) -> Double? { ring.isEmpty ? nil : edge(x - vx * t, y - vy * t) }

    /// How far the outline reaches to the right of the storm's path.
    var rightReach: Double { ring.map { $0.x * uy - $0.y * ux }.max() ?? 0 }

    /// Never more than `clearance`, now or a little to any side of the place: for skipping roads that are far away.
    func least(_ x: Double, _ y: Double, _ t: Double) -> Double {
        let px = x - vx * t, py = y - vy * t, more = doubt + growth * max(0, t)
        let near = distance(px, py) - max(radius(t), hook ? Self.hookMiles + more : 0)
        return ring.isEmpty ? near : min(near, hypot(px, py) - ringReach - Self.edgeMiles - more)
    }

    /// Miles from the storm's middle (its marked point or line) at time t.
    func middle(_ x: Double, _ y: Double, _ t: Double) -> Double { distance(x - vx * t, y - vy * t) }

    public func milesFromMiddle(_ p: GeoPoint, at date: Date) -> Double {
        let q = xy(p)
        return middle(q.x, q.y, date.timeIntervalSince(depart))
    }

    /// In its back right quarter (with a mile of slack across its own line): miles from the nearest marked point.
    private func hookDistance(_ px: Double, _ py: Double) -> Double? {
        var best: Double?
        for p in pts {
            let dx = px - p.x, dy = py - p.y, along = dx * ux + dy * uy, right = dx * uy - dy * ux
            if along <= 1 + doubt, right >= -1 - doubt { best = min(best ?? .infinity, hypot(dx, dy)) }
        }
        return best
    }

    /// Is a place in the hook side at time t?
    func inHook(_ x: Double, _ y: Double, _ t: Double, more: Double = 0) -> Bool {
        guard ux != 0 || uy != 0, let d = hookDistance(x - vx * t, y - vy * t) else { return false }
        return d <= Self.hookMiles + more || (fromEdge(x, y, t).map { $0 <= Self.edgeMiles + more } ?? false)
    }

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

    /// The closest the dangerous area comes from `start` to `horizon` seconds: (miles, when). Looked at every minute:
    /// a storm goes a mile or so in that time.
    func closest(_ x: Double, _ y: Double, from start: Double = 0, horizon: Double) -> (miles: Double, at: Double) {
        var best = (miles: clearance(x, y, start), at: start), t = start
        while t < horizon {
            t = min(horizon, t + 60)
            let c = clearance(x, y, t)
            if c < best.miles { best = (c, t) }
        }
        return best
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
