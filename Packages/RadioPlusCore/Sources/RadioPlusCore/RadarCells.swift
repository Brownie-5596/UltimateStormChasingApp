import Foundation
import StormRadioCore
import DashboardCore

/// One radar storm cell (from NOAA ProbSevere), reduced to what the radio needs.
public struct RadarCell: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var time: Date
    public var center: GeoPoint
    /// Direction the cell moves toward (degrees true) and its speed, when known.
    public var heading: Double?
    public var speedMPH: Double?
    /// Percent (0–100).
    public var probSevere: Double
    public var probTor: Double
    /// Radar hail size estimate (inches).
    public var hailInches: Double?
    /// Lightning flashes per minute.
    public var flashRate: Double?

    public init(id: String, time: Date, center: GeoPoint, heading: Double? = nil, speedMPH: Double? = nil, probSevere: Double = 0,
                probTor: Double = 0, hailInches: Double? = nil, flashRate: Double? = nil) {
        self.id = id
        self.time = time
        self.center = center
        self.heading = heading
        self.speedMPH = speedMPH
        self.probSevere = probSevere
        self.probTor = probTor
        self.hailInches = hailInches
        self.flashRate = flashRate
    }

    /// ProbSevere gives probabilities 0–100 (v3) and motion as a wind vector.
    public init(_ c: ProbSevereCell, time: Date) {
        self.init(id: c.id, time: time, center: c.center, heading: c.headingDegrees, speedMPH: c.speedMph,
                  probSevere: Self.percent(c.probSevere), probTor: Self.percent(c.probTor), hailInches: c.mesh, flashRate: c.flashRate)
    }

    static func percent(_ v: Double) -> Double { v <= 1 && v > 0 ? v * 100 : v }

    public static func cells(from s: ProbSevereSnapshot, fetchedAt: Date) -> [RadarCell] {
        s.cells.map { RadarCell($0, time: s.valid ?? fetchedAt) }
    }

    /// The cell's motion as the radio's `StormMotion`, so `StormPath.evaluate` gives the arrival time.
    public var motion: StormRadioCore.StormMotion? {
        guard let h = heading, let v = speedMPH, v >= 3 else { return nil }
        return StormRadioCore.StormMotion(time: time, fromDegrees: Geo.normalizeDegrees(h + 180), speedKnots: v / Geo.mphPerKnot, points: [center])
    }

    public func position(at date: Date) -> GeoPoint { motion?.positions(at: date).first ?? center }

    /// "a storm with a 35 percent chance of a tornado" / "a storm with up to 1 and three quarter inch hail"
    public var threatPhrase: String {
        if probTor >= 20 { return "a storm with a \(Int(probTor.rounded())) percent chance of a tornado" }
        if let h = hailInches, h >= 1.0 { return "a storm with up to \(Spoken.inches(Self.roundHail(h))) hail" }
        if probSevere >= 10 { return "a storm with a \(Int(probSevere.rounded())) percent chance of severe weather" }
        return "a storm"
    }

    static func roundHail(_ h: Double) -> Double { (h * 4).rounded() / 4 }
}

/// Radar storm cells headed your way: "Radar estimate. A storm with up to 1 and a half inch hail is headed your way,
/// ahead and to your left. Arrival in about 25 minutes, around 6:40. It is 18 miles to the west, moving east at 35
/// miles per hour." Fires once per lead time (30, 15, 5 minutes) per storm, like the warning path alerts.
public struct StormTrackWatch: Codable, Hashable, Sendable {
    struct Seen: Codable, Hashable, Sendable {
        var scans: Set<Date>
        var last: RadarCell
        var fired: Set<Int>
    }
    var cells: [String: Seen] = [:]

    public init() {}

    /// The soonest storm in your path from the last update (for the Live Activity and widget).
    public var soonest: (id: String, arrival: Date, title: String)? { soonestStore.map { ($0.id, $0.arrival, $0.title) } }
    struct Soonest: Codable, Hashable, Sendable { var id: String; var arrival: Date; var title: String }
    var soonestStore: Soonest?

    public func qualifies(_ c: RadarCell, _ o: StormTrackOptions) -> Bool {
        c.probSevere >= o.minProbSevere || c.probTor >= o.minProbTor || (c.hailInches ?? 0) >= o.minHailInches
    }

    public mutating func update(cells new: [RadarCell], you: GeoPoint, heading: Double?, now: Date, warnings: [GeoShape],
                                announcer: RadioPlusAnnouncer, options o: StormTrackOptions, compass: CompassStyle = .eight,
                                timeZone: TimeZone = .current, directions: Bool = true) -> [Announcement] {
        // Continuity: a new id close to where a vanished cell should be now inherits its history (no repeats).
        let ids = Set(new.map(\.id))
        let vanished = cells.filter { !ids.contains($0.key) }
        for c in new where cells[c.id] == nil {
            if let (oldID, old) = vanished.min(by: { Geo.distanceMiles($0.value.last.position(at: c.time), c.center) < Geo.distanceMiles($1.value.last.position(at: c.time), c.center) }),
               Geo.distanceMiles(old.last.position(at: c.time), c.center) <= 6 {
                cells[c.id] = old
                cells[oldID] = nil
            }
        }
        // Forget cells not seen for 20 minutes.
        cells = cells.filter { ids.contains($0.key) || now.timeIntervalSince($0.value.last.time) < 1200 }

        var out: [Announcement] = []
        var best: Soonest?
        let leads = o.leadTimesMinutes.filter { $0 > 0 }.sorted(by: >)
        for c in new {
            var seen = cells[c.id] ?? Seen(scans: [], last: c, fired: [])
            seen.scans.insert(c.time)
            seen.last = c
            defer { cells[c.id] = seen }
            guard announcer.isOn, qualifies(c, o), seen.scans.count >= max(1, o.minScans), let m = c.motion else { continue }
            let miles = Geo.distanceMiles(you, c.position(at: now))
            guard announcer.inRange(miles) else { continue }
            if o.skipWarnedStorms, warnings.contains(where: { Geo.contains($0, c.position(at: now)) }) { continue }
            let path = StormPath.evaluate(motion: m, point: you, now: now, halfWidthMiles: o.pathHalfWidthMiles,
                                          maxMinutes: Double(leads.first ?? 30) + 5)
            guard path.inPath, let eta = path.etaMinutes, let arrival = path.arrival else { continue }
            let title = "Storm headed your way · \(max(1, Int(eta.rounded()))) min"
            if best == nil || arrival < best!.arrival { best = Soonest(id: c.id, arrival: arrival, title: "Storm arrives") }
            let crossed = leads.filter { Double($0) >= eta && !seen.fired.contains($0) }
            guard !crossed.isEmpty else { continue }
            seen.fired.formUnion(leads.filter { Double($0) >= eta })
            let text = Self.spoken(c, you: you, heading: directions ? heading : nil, eta: eta, arrival: arrival, now: now,
                                   compass: compass, timeZone: timeZone)
            let bearing = Geo.bearing(from: you, to: c.position(at: now))
            if let a = announcer.make(id: "track-\(c.id)-\(crossed.min()!)", date: now,
                                      title: "\(title) · \(Int(miles.rounded())) mi \(Compass.abbreviation(for: bearing))",
                                      spoken: text, point: c.position(at: now), miles: miles) {
                out.append(a)
            }
        }
        soonestStore = best
        return out
    }

    public static func spoken(_ c: RadarCell, you: GeoPoint, heading: Double?, eta: Double, arrival: Date, now: Date,
                              compass: CompassStyle, timeZone: TimeZone) -> String {
        let pos = c.position(at: now)
        let miles = Geo.distanceMiles(you, pos)
        let bearing = Geo.bearing(from: you, to: pos)
        var s = ["Radar estimate"]
        var first = "\(Spoken.capitalizeFirst(c.threatPhrase)) is headed your way"
        if let r = RelativeDirection.phrase(bearing: bearing, heading: heading) { first += ", \(r)" }
        s.append(first)
        if eta < 2.5 {
            s.append("It is arriving now")
        } else {
            s.append("Arrival in about \(Spoken.duration(minutes: max(1, Int(eta.rounded())))), around \(Spoken.clock(arrival, use24Hour: false, sayAMPM: false, timeZone: timeZone))")
            var where_ = "It is \(Spoken.distance(miles)) to the \(Compass.name(for: bearing, style: compass))"
            if let h = c.heading, let v = c.speedMPH {
                where_ += ", moving \(Compass.name(for: h, style: compass)) at \(Int(v.rounded())) miles per hour"
            }
            s.append(where_)
        }
        if let f = c.flashRate, f >= 10 { s.append("It has frequent lightning") }
        return Spoken.joinSentences(s)
    }
}

/// "First storm going up" without the engine's detector: the first radar storm object near the target after a quiet
/// spell. The first check only learns what's already there (storms already up aren't "first").
public struct FirstEchoWatch: Codable, Hashable, Sendable {
    var initialized = false
    var lastStormNear: Date?

    public init() {}

    /// The new storm, or nil.
    public mutating func update(cells: [RadarCell], target: GeoPoint, radiusMiles: Double, quietMinutes: Int, now: Date) -> RadarCell? {
        let near = cells.filter { Geo.distanceMiles($0.center, target) <= radiusMiles }
            .sorted { Geo.distanceMiles($0.center, target) < Geo.distanceMiles($1.center, target) }
        defer { initialized = true; if !near.isEmpty { lastStormNear = now } }
        guard initialized, let first = near.first else { return nil }
        if let last = lastStormNear, now.timeIntervalSince(last) < Double(quietMinutes) * 60 { return nil }
        return first
    }

    public static func spoken(_ c: RadarCell, target: GeoPoint, targetName: String, you: GeoPoint?, heading: Double?, compass: CompassStyle) -> String {
        let miles = Geo.distanceMiles(target, c.center)
        let bearing = Geo.bearing(from: target, to: c.center)
        let place = targetName.isEmpty ? (you.map { Geo.distanceMiles($0, target) < 2 } == true ? "you" : "your target") : Spoken.placeCase(targetName)
        var first = "First storm going up. Radar shows a first echo \(Spoken.distance(miles)) \(Compass.name(for: bearing, style: compass)) of \(place)"
        if let y = you, let r = RelativeDirection.phrase(bearing: Geo.bearing(from: y, to: c.center), heading: heading) { first += ", \(r)" }
        var s = [first]
        if let f = c.flashRate, f >= 1 { s.append("It already has lightning") }
        return Spoken.joinSentences(s)
    }
}

/// Close lightning, from the engine's GOES lightning mapper flashes or (fallback) ProbSevere storms with lightning.
public struct LightningWatch: Codable, Hashable, Sendable {
    var lastAnnounced: Date?
    var lastMiles: Double?

    public init() {}

    public struct Hit: Hashable, Sendable {
        public var point: GeoPoint
        public var miles: Double
        public var time: Date
        /// From ProbSevere (a storm with lightning) rather than flashes.
        public var stormEstimate: Bool
        public var flashRate: Double?
    }

    /// The closest lightning worth saying, or nil (also nil while repeating too soon, unless it got 3+ miles closer).
    public mutating func update(flashes: [LightningFlash], cells: [RadarCell]?, you: GeoPoint, now: Date, maxMiles: Double,
                                options o: LightningOptions) -> Hit? {
        var hits: [Hit] = []
        if o.useEngine {
            hits += flashes.compactMap { f in
                guard now.timeIntervalSince(f.time) <= 600 else { return nil }
                let p = GeoPoint(lat: f.lat, lon: f.lon)
                return Hit(point: p, miles: Geo.distanceMiles(you, p), time: f.time, stormEstimate: false, flashRate: nil)
            }
        }
        if hits.isEmpty, o.probSevereFallback, let cells {
            hits += cells.compactMap { c in
                guard let f = c.flashRate, f >= o.minFlashRate else { return nil }
                let p = c.position(at: now)
                return Hit(point: p, miles: Geo.distanceMiles(you, p), time: c.time, stormEstimate: true, flashRate: f)
            }
        }
        let limit = maxMiles > 0 ? maxMiles : 10
        guard let nearest = hits.filter({ $0.miles <= limit }).min(by: { $0.miles < $1.miles }) else {
            // Quiet for the repeat time: the next one is new again.
            if let l = lastAnnounced, now.timeIntervalSince(l) >= Double(o.repeatMinutes) * 60 { lastAnnounced = nil; lastMiles = nil }
            return nil
        }
        if let l = lastAnnounced, now.timeIntervalSince(l) < Double(o.repeatMinutes) * 60,
           nearest.miles > (lastMiles ?? .infinity) - 3 { return nil }
        lastAnnounced = now
        lastMiles = nearest.miles
        return nearest
    }

    public static func spoken(_ h: Hit, you: GeoPoint, heading: Double?, now: Date, compass: CompassStyle) -> String {
        let bearing = Geo.bearing(from: you, to: h.point)
        var where_ = "\(Spoken.distance(h.miles)) to the \(Compass.name(for: bearing, style: compass))"
        if let r = RelativeDirection.phrase(bearing: bearing, heading: heading) { where_ += ", \(r)" }
        if h.stormEstimate {
            var s = ["Close lightning. A storm with lightning is \(where_)"]
            if let f = h.flashRate { s.append("About \(Int(f.rounded())) flashes a minute. Satellite estimate, not exact strikes") }
            return Spoken.joinSentences(s)
        }
        let ago = Spoken.minutesBetween(h.time, now)
        return Spoken.joinSentences(["Close lightning. A flash \(where_)" + (ago >= 2 ? ", \(Spoken.duration(minutes: ago)) ago" : "")])
    }
}

/// The background engine's `lightning` feed item (engine/FEED_FORMAT.md).
public struct LightningFlash: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var time: Date
    public var lat: Double
    public var lon: Double
    public var distanceMiles: Double?
    public var direction: String?

    public init(id: String, time: Date, lat: Double, lon: Double, distanceMiles: Double? = nil, direction: String? = nil) {
        self.id = id
        self.time = time
        self.lat = lat
        self.lon = lon
        self.distanceMiles = distanceMiles
        self.direction = direction
    }
}

/// The background engine's `engine-pings` feed item (engine/FEED_FORMAT.md); `type == "first-storm"` is spec 14's
/// storm detector.
public struct EnginePing: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var type: String?
    public var title: String
    public var message: String?
    public var priority: Int?
    public var time: Date?
    public var url: String?
    public var lat: Double?
    public var lon: Double?

    public init(id: String, type: String?, title: String, message: String? = nil, priority: Int? = nil, time: Date? = nil,
                url: String? = nil, lat: Double? = nil, lon: Double? = nil) {
        self.id = id
        self.type = type
        self.title = title
        self.message = message
        self.priority = priority
        self.time = time
        self.url = url
        self.lat = lat
        self.lon = lon
    }

    public var point: GeoPoint? { lat.flatMap { la in lon.map { GeoPoint(lat: la, lon: $0) } } }

    /// Spoken text without links: "Tower going up 12 mi W of you. Cooling minus 18 degrees in 10 minutes."
    public var spoken: String {
        var parts = [Self.speakable(title)]
        if let m = message, !m.isEmpty { parts.append(Self.speakable(Spoken.firstSentence(m))) }
        return Spoken.joinSentences(parts)
    }

    static func speakable(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "−", with: "minus ").replacingOccurrences(of: "°C", with: " degrees")
            .replacingOccurrences(of: "°F", with: " degrees").replacingOccurrences(of: "…", with: "")
        t = t.replacingOccurrences(of: #"(\d+) mi\b"#, with: "$1 miles", options: .regularExpression)
            .replacingOccurrences(of: #"(\d+) min\b"#, with: "$1 minutes", options: .regularExpression)
        for (abbr, word) in [("NNW", "north-northwest"), ("NNE", "north-northeast"), ("SSW", "south-southwest"), ("SSE", "south-southeast"),
                             ("WNW", "west-northwest"), ("ENE", "east-northeast"), ("WSW", "west-southwest"), ("ESE", "east-southeast"),
                             ("NW", "northwest"), ("NE", "northeast"), ("SW", "southwest"), ("SE", "southeast"),
                             ("N", "north"), ("S", "south"), ("E", "east"), ("W", "west")] {
            t = t.replacingOccurrences(of: "\\b\(abbr)\\b", with: word, options: .regularExpression)
        }
        return Spoken.tidy(Spoken.normalizeForSpeech(t))
    }
}
