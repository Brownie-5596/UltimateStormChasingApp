import Foundation
import ChaseKit
import StormRadioCore

/// What the chase log works out from the GPS track.
public struct ChaseSummary: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var hours: Double
    public var miles: Double
    /// Hours spent moving (over 5 mph).
    public var drivingHours: Double
    public var maxMph: Double?
    /// "Cass, ND" in the order you reached them (nearest county center, so roughly right near borders).
    public var counties: [String]
    /// "ND", "MN"…
    public var states: [String]
    public var maxMilesFromHome: Double?
    public var homeName: String?
    /// Sunset on the chase day where the chase started.
    public var sunset: Date?
    public var warningsInside: [WarningInside]
    public var pointCount: Int
    /// Stops of 10 minutes or more.
    public var stops: Int
    /// The route thinned to about one point every half mile, kept so maps still work if old track days are deleted.
    public var route: [GeoPoint]

    public init(start: Date, end: Date, hours: Double = 0, miles: Double = 0, drivingHours: Double = 0, maxMph: Double? = nil,
                counties: [String] = [], states: [String] = [], maxMilesFromHome: Double? = nil, homeName: String? = nil,
                sunset: Date? = nil, warningsInside: [WarningInside] = [], pointCount: Int = 0, stops: Int = 0, route: [GeoPoint] = []) {
        self.start = start
        self.end = end
        self.hours = hours
        self.miles = miles
        self.drivingHours = drivingHours
        self.maxMph = maxMph
        self.counties = counties
        self.states = states
        self.maxMilesFromHome = maxMilesFromHome
        self.homeName = homeName
        self.sunset = sunset
        self.warningsInside = warningsInside
        self.pointCount = pointCount
        self.stops = stops
        self.route = route
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
        hours = c.value(.hours, 0)
        miles = c.value(.miles, 0)
        drivingHours = c.value(.drivingHours, 0)
        maxMph = c.value(.maxMph, nil)
        counties = c.value(.counties, [])
        states = c.value(.states, [])
        maxMilesFromHome = c.value(.maxMilesFromHome, nil)
        homeName = c.value(.homeName, nil)
        sunset = c.value(.sunset, nil)
        warningsInside = c.value(.warningsInside, [])
        pointCount = c.value(.pointCount, 0)
        stops = c.value(.stops, 0)
        route = c.value(.route, [])
    }

    public var warningMinutes: Int { warningsInside.map(\.minutes).reduce(0, +) }
    public var tornadoWarnings: [WarningInside] { warningsInside.filter { $0.event == "Tornado Warning" } }
}

public enum ChaseStats {
    /// Moving faster than this counts as driving.
    public static let movingMph = 5.0
    /// Stopped at least this long counts as a stop.
    public static let stopMinutes = 10.0

    public static func summarize(chase: ChaseRecord, points: [TrackPoint], homes: [HomePlace], now: Date = Date()) -> ChaseSummary {
        let end = chase.effectiveEnd(now: now)
        let pts = points.filter { $0.time >= chase.start && $0.time <= end }.sorted { $0.time < $1.time }
        var s = ChaseSummary(start: chase.start, end: end)
        s.hours = max(0, end.timeIntervalSince(chase.start) / 3600)
        s.miles = TrackMath.miles(pts)
        s.pointCount = pts.count
        s.drivingHours = drivingSeconds(pts) / 3600
        s.maxMph = maxSpeedMph(pts)
        s.stops = stops(pts).count
        let (counties, states) = places(pts)
        s.counties = counties
        s.states = states
        if let first = pts.first {
            let home = homes.map { ($0, Geo.distanceMiles($0.point, first.point)) }.min { $0.1 < $1.1 }?.0
            if let home {
                s.homeName = home.name
                s.maxMilesFromHome = pts.map { Geo.distanceMiles(home.point, $0.point) }.max()
            }
            s.sunset = SunTimes.day(chase.start, at: first.point, timeZone: chase.timeZone).sunset
        }
        s.warningsInside = WarningsInside.compute(track: pts, snapshots: chase.warnings)
        s.route = Season.thinRoute(pts, everyMiles: 0.5)
        return s
    }

    /// Speed of a point: its own GPS speed, or worked out from the previous point.
    static func mph(_ p: TrackPoint, previous: TrackPoint?) -> Double? {
        if let v = p.mph { return v }
        guard let prev = previous else { return nil }
        let dt = p.time.timeIntervalSince(prev.time)
        guard dt > 0 else { return nil }
        return Geo.distanceMiles(prev.point, p.point) / (dt / 3600)
    }

    public static func drivingSeconds(_ pts: [TrackPoint], maxGap: Double = 300) -> Double {
        guard pts.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<pts.count {
            let dt = pts[i].time.timeIntervalSince(pts[i - 1].time)
            guard dt > 0, dt <= maxGap else { continue }
            let segMph = Geo.distanceMiles(pts[i - 1].point, pts[i].point) / (dt / 3600)
            if segMph >= movingMph { total += dt }
        }
        return total
    }

    /// Fastest believable speed (GPS speeds; ignores single-point spikes over 110 mph).
    static func maxSpeedMph(_ pts: [TrackPoint]) -> Double? {
        let speeds = pts.compactMap(\.mph).filter { $0 < 110 }
        return speeds.max()
    }

    /// Stops of at least `stopMinutes`: (start, end) of each time you stayed within about 250 m.
    public static func stops(_ pts: [TrackPoint], minMinutes: Double = stopMinutes, radiusMeters: Double = 250) -> [(start: Date, end: Date)] {
        var out: [(Date, Date)] = []
        var i = 0
        while i < pts.count {
            var j = i
            while j + 1 < pts.count, TrackMath.meters(pts[i], pts[j + 1]) <= radiusMeters { j += 1 }
            let dur = pts[j].time.timeIntervalSince(pts[i].time)
            if dur >= minMinutes * 60 {
                out.append((pts[i].time, pts[j].time))
                i = j + 1
            } else {
                i += 1
            }
        }
        return out
    }

    /// Counties and states along the track (sampled about every 2 miles), in the order reached.
    public static func places(_ pts: [TrackPoint], everyMiles: Double = 2) -> (counties: [String], states: [String]) {
        var counties: [String] = []
        var states: [String] = []
        var lastSample: TrackPoint?
        for (i, p) in pts.enumerated() {
            if let l = lastSample, i != pts.count - 1, Geo.distanceMiles(l.point, p.point) < everyMiles { continue }
            lastSample = p
            guard let c = CountyDirectory.nearest(to: p.point) else { continue }
            let name = c.displayName
            if !counties.contains(name) { counties.append(name) }
            if !states.contains(c.state) { states.append(c.state) }
        }
        return (counties, states)
    }

    /// "4 h 25 min".
    public static func durationText(seconds: Double) -> String {
        let mins = Int((seconds / 60).rounded())
        if mins < 60 { return "\(mins) min" }
        let h = mins / 60, m = mins % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

/// Storm reports near your route.
public enum ReportMatcher {
    /// Reports from `slackHours` before the chase to its end, within `radiusMiles` of a track point.
    public static func near(_ reports: [StormReport], track: [TrackPoint], start: Date, end: Date, radiusMiles: Double,
                            slackHours: Double = 1) -> [NearbyReport] {
        guard !track.isEmpty else { return [] }
        let sampled = sample(track, everyMiles: max(0.5, radiusMiles / 4))
        let box = BBox(points: sampled.map(\.point))
        let padLat = radiusMiles / 69.0
        let padLon = radiusMiles / max(10, 69.172 * cos(box.minLat * .pi / 180))
        var out: [NearbyReport] = []
        for r in reports where r.eventTime >= start.addingTimeInterval(-slackHours * 3600) && r.eventTime <= end {
            let p = r.point
            guard p.lat >= box.minLat - padLat, p.lat <= box.maxLat + padLat, p.lon >= box.minLon - padLon, p.lon <= box.maxLon + padLon else { continue }
            let d = sampled.map { Geo.distanceMiles($0.point, p) }.min() ?? .infinity
            if d <= radiusMiles { out.append(NearbyReport(r, closestMiles: d)) }
        }
        return out.sorted { $0.time < $1.time }
    }

    /// Adds new reports to `list` (by id). Returns true when something was added.
    @discardableResult
    public static func merge(_ new: [NearbyReport], into list: inout [NearbyReport]) -> Bool {
        var changed = false
        for r in new {
            if let i = list.firstIndex(where: { $0.id == r.id }) {
                if r.closestMiles < list[i].closestMiles { list[i].closestMiles = r.closestMiles; changed = true }
            } else {
                list.append(r)
                changed = true
            }
        }
        if changed { list.sort { $0.time < $1.time } }
        return changed
    }

    static func sample(_ pts: [TrackPoint], everyMiles: Double) -> [TrackPoint] {
        var out: [TrackPoint] = []
        for p in pts {
            if let l = out.last, Geo.distanceMiles(l.point, p.point) < everyMiles { continue }
            out.append(p)
        }
        if let l = pts.last, out.last != l { out.append(l) }
        return out
    }
}
