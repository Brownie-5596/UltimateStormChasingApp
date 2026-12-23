import Foundation
import ChaseKit
import StormRadioCore

/// Where you are, which way you're going and how far to look, for "what's on the road ahead of me".
public struct AheadContext: Sendable {
    public var position: GeoPoint
    /// Direction of travel, degrees clockwise from true north.
    public var heading: Double
    public var speedMPH: Double
    /// How far ahead to look (miles).
    public var lookaheadMiles: Double
    /// How far to either side of the straight line ahead still counts as "on the road ahead" (miles).
    public var corridorMiles: Double
    public var time: Date

    public init(position: GeoPoint, heading: Double, speedMPH: Double, lookaheadMiles: Double = 2, corridorMiles: Double = 0.12,
                time: Date = Date()) {
        self.position = position
        self.heading = heading
        self.speedMPH = speedMPH
        self.lookaheadMiles = lookaheadMiles
        self.corridorMiles = corridorMiles
        self.time = time
    }

    /// The point `lookaheadMiles` straight ahead.
    public var farPoint: GeoPoint { Geo.destination(from: position, bearingDegrees: heading, miles: lookaheadMiles) }

    /// Minutes to cover `miles` at the current speed (nil when nearly stopped).
    public func minutes(toCover miles: Double) -> Double? { speedMPH >= 3 ? miles / speedMPH * 60 : nil }
}

/// Something found on the road ahead.
public struct AheadHit<Item> {
    public var item: Item
    /// Miles ahead along the direction of travel.
    public var miles: Double
    /// Miles to the side of the straight line ahead (positive = right).
    public var offsetMiles: Double
    public var point: GeoPoint
}

/// "Ahead of me": which features are on the road ahead, given the GPS track and heading. Uses a straight line along
/// the current heading with a narrow corridor on each side, which works well on the grid roads of the plains. Modules
/// use it in `drivingAlerts`.
public enum AheadOfMe {
    /// Heading and speed from the newest track points: the GPS course when moving, otherwise the bearing between the
    /// last point and the most recent earlier point at least 40 m away (within 2 minutes).
    public static func motion(from points: [TrackPoint]) -> (heading: Double, speedMPH: Double)? {
        guard let last = points.last else { return nil }
        if let course = last.course, course >= 0, let speed = last.speed, speed >= 2.2 {
            return (course, speed * 2.236_936)
        }
        for p in points.dropLast().reversed() {
            let dt = last.time.timeIntervalSince(p.time)
            if dt > 120 { break }
            let meters = TrackMath.meters(p, last)
            guard meters >= 40, dt > 0 else { continue }
            return (Geo.bearing(from: p.point, to: last.point), meters / dt * 2.236_936)
        }
        return nil
    }

    /// Older positions than this never count as "ahead of me" (iOS often hands out a saved one first).
    public static let maxFixAge: TimeInterval = 30

    /// The context for the newest point, or nil when the heading can't be told (parked, no track). With `now`, also nil
    /// when that point is old.
    public static func context(from points: [TrackPoint], lookaheadMiles: Double = 2, corridorMiles: Double = 0.12,
                               minimumMPH: Double = 5, now: Date? = nil) -> AheadContext? {
        if let now, let last = points.last, now.timeIntervalSince(last.time) > maxFixAge { return nil }
        guard let last = points.last, let m = motion(from: points), m.speedMPH >= minimumMPH else { return nil }
        return AheadContext(position: last.point, heading: m.heading, speedMPH: m.speedMPH, lookaheadMiles: lookaheadMiles,
                            corridorMiles: corridorMiles, time: last.time)
    }

    /// Along-track and cross-track miles of `p` (positive along = ahead, positive offset = right of the line).
    public static func alongAndOffset(_ p: GeoPoint, _ ctx: AheadContext) -> (along: Double, offset: Double) {
        let v = Geo.project(p, origin: ctx.position)
        let θ = ctx.heading * .pi / 180
        let hx = sin(θ), hy = cos(θ)
        let along = v.x * hx + v.y * hy
        let offset = v.x * hy - v.y * hx
        return (along, offset)
    }

    /// Point features ahead within the corridor, nearest first.
    public static func points<T>(_ items: [T], ctx: AheadContext, corridorMiles: Double? = nil, location: (T) -> GeoPoint) -> [AheadHit<T>] {
        let corridor = corridorMiles ?? ctx.corridorMiles
        return items.compactMap { item -> AheadHit<T>? in
            let p = location(item)
            // Quick reject before projecting.
            guard abs(p.lat - ctx.position.lat) < ctx.lookaheadMiles / 60 + 0.05 else { return nil }
            let (along, offset) = alongAndOffset(p, ctx)
            guard along > 0.01, along <= ctx.lookaheadMiles, abs(offset) <= corridor else { return nil }
            return AheadHit(item: item, miles: along, offsetMiles: offset, point: p)
        }.sorted { $0.miles < $1.miles }
    }

    /// Where the line straight ahead first crosses any of these lines or rings (e.g. a county line, a railroad).
    /// Returns the index of the line crossed, the miles to it and the crossing point.
    public static func firstCrossing(_ lines: [[GeoPoint]], ctx: AheadContext, closeRings: Bool = false) -> (index: Int, miles: Double, point: GeoPoint)? {
        let a = Geo.LocalXY(x: 0, y: 0)
        let far = Geo.project(ctx.farPoint, origin: ctx.position)
        var best: (Int, Double)?
        for (i, line) in lines.enumerated() {
            guard line.count >= 2 else { continue }
            let pts = line.map { Geo.project($0, origin: ctx.position) }
            let count = closeRings ? pts.count : pts.count - 1
            for j in 0..<count {
                let c = pts[j], d = pts[(j + 1) % pts.count]
                if let t = segmentIntersection(a, far, c, d), t > 1e-6 {
                    if best == nil || t < best!.1 { best = (i, t) }
                }
            }
        }
        guard let (i, t) = best else { return nil }
        let miles = t * ctx.lookaheadMiles
        return (i, miles, Geo.destination(from: ctx.position, bearingDegrees: ctx.heading, miles: miles))
    }

    /// Parameter t (0…1 along a→b) where segment a→b crosses c→d, or nil.
    static func segmentIntersection(_ a: Geo.LocalXY, _ b: Geo.LocalXY, _ c: Geo.LocalXY, _ d: Geo.LocalXY) -> Double? {
        let r = (x: b.x - a.x, y: b.y - a.y)
        let s = (x: d.x - c.x, y: d.y - c.y)
        let denom = r.x * s.y - r.y * s.x
        if abs(denom) < 1e-12 { return nil }
        let qp = (x: c.x - a.x, y: c.y - a.y)
        let t = (qp.x * s.y - qp.y * s.x) / denom
        let u = (qp.x * r.y - qp.y * r.x) / denom
        guard t >= 0, t <= 1, u >= 0, u <= 1 else { return nil }
        return t
    }

    // MARK: Wording

    /// Spoken distance: "just ahead", "in a quarter mile", "in half a mile", "in 1 mile", "in 1.5 miles".
    public static func spokenDistance(_ miles: Double) -> String {
        if miles < 0.15 { return "just ahead" }
        if miles < 0.35 { return "in a quarter mile" }
        if miles < 0.6 { return "in half a mile" }
        if miles < 0.85 { return "in three quarters of a mile" }
        if miles < 1.25 { return "in 1 mile" }
        let rounded = (miles * 2).rounded() / 2
        return rounded == rounded.rounded() ? "in \(Int(rounded)) miles" : String(format: "in %.1f miles", rounded)
    }

    /// Short distance for a banner: "0.3 mi", "2 mi".
    public static func shortDistance(_ miles: Double) -> String {
        miles < 10 ? String(format: "%.1f mi", miles) : "\(Int(miles.rounded())) mi"
    }
}

/// Something worth saying while driving ("Railroad crossing in half a mile").
public struct DrivingAlert: Identifiable, Hashable, Sendable {
    /// Stable id of the thing ahead ("roads.crossing.123456"): the same thing is not repeated for a while.
    public var id: String
    /// Short text for the banner ("Railroad crossing · 0.4 mi").
    public var title: String
    /// What the radio says (TTS-friendly: no URLs, spell out letters).
    public var spoken: String
    public var miles: Double
    public var systemImage: String
    /// "#RRGGBB"
    public var color: String
    /// 0 (an estimate), 1 (nice to know) … 3 (safety). Higher goes first.
    public var priority: Int
    /// Whether to read it aloud (the driver can still turn spoken alerts off in Settings › Map).
    public var speak: Bool
    /// The layer that made it (filled in by the engine).
    public var layerID: String

    public init(id: String, title: String, spoken: String, miles: Double, systemImage: String, color: String = "#FFCC00",
                priority: Int = 2, speak: Bool = true, layerID: String = "") {
        self.id = id
        self.title = title
        self.spoken = spoken
        self.miles = miles
        self.systemImage = systemImage
        self.color = color
        self.priority = priority
        self.speak = speak
        self.layerID = layerID
    }
}

/// Keeps driving alerts from repeating: each thing is shown once and spoken once per `repeatAfter`, with at most one
/// spoken every `spacing` seconds (safety alerts, priority 3, don't wait for that). Whatever has to wait (another alert goes first, or a warning is being read) stays
/// waiting for as long as it's still ahead of you, instead of being lost.
public struct DrivingAlertGate: Sendable {
    public var repeatAfter: TimeInterval
    public var spacing: TimeInterval
    /// A banner stays at least this long before another of the same or lower priority replaces it. An estimate (priority 0)
    /// waits for as long as banners are shown.
    public var hold: TimeInterval
    public var shownFor: TimeInterval = 15
    public private(set) var lastShown: [String: Date] = [:]
    public private(set) var lastSaid: [String: Date] = [:]
    public private(set) var lastSpoken: Date?
    private var banner: (priority: Int, at: Date)?

    public init(repeatAfter: TimeInterval = 15 * 60, spacing: TimeInterval = 15, hold: TimeInterval = 6) {
        self.repeatAfter = repeatAfter
        self.spacing = spacing
        self.hold = hold
    }

    /// What to show and what to say now, given everything ahead: the most important and nearest first. `mayTalk` is
    /// false while the radio is reading anything, while snoozed, or when spoken driving alerts are off.
    public mutating func next(_ alerts: [DrivingAlert], now: Date, mayTalk: Bool) -> (show: DrivingAlert?, say: DrivingAlert?) {
        lastShown = lastShown.filter { now.timeIntervalSince($0.value) < repeatAfter }
        lastSaid = lastSaid.filter { now.timeIntervalSince($0.value) < repeatAfter }
        let sorted = alerts.sorted { ($0.priority, -$0.miles) > ($1.priority, -$1.miles) }
        var show = sorted.first { lastShown[$0.id] == nil }
        if let s = show, let b = banner, now.timeIntervalSince(b.at) < (s.priority < min(1, b.priority) ? shownFor : hold), s.priority <= b.priority { show = nil }
        if let s = show {
            lastShown[s.id] = now
            banner = (s.priority, now)
        }
        var say: DrivingAlert?
        if mayTalk {
            let quiet = lastSpoken.map { now.timeIntervalSince($0) >= spacing } ?? true
            say = sorted.first { $0.speak && lastSaid[$0.id] == nil && (quiet || $0.priority >= 3) }
            if let a = say {
                lastSaid[a.id] = now
                lastSpoken = now
            }
        }
        return (show, say)
    }
}
