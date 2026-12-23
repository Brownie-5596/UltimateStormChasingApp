import Foundation
import StormRadioCore

/// One surface observation (ASOS / AWOS / road weather station) from the Iowa Environmental Mesonet.
public struct SurfaceOb: Codable, Hashable, Identifiable, Sendable {
    public var id: String { station }
    public var station: String
    public var name: String
    public var state: String
    public var point: GeoPoint
    public var time: Date
    public var visibilityMiles: Double?
    public var windKnots: Double?
    public var gustKnots: Double?
    public var tempF: Double?
    /// METAR present-weather codes ("-SN", "BLSN").
    public var wxcodes: [String]

    public init(station: String, name: String, state: String, point: GeoPoint, time: Date, visibilityMiles: Double? = nil,
                windKnots: Double? = nil, gustKnots: Double? = nil, tempF: Double? = nil, wxcodes: [String] = []) {
        self.station = station
        self.name = name
        self.state = state
        self.point = point
        self.time = time
        self.visibilityMiles = visibilityMiles
        self.windKnots = windKnots
        self.gustKnots = gustKnots
        self.tempF = tempF
        self.wxcodes = wxcodes
    }

    public var gustMPH: Double? { gustKnots.map { $0 * Geo.mphPerKnot } }
    public var windMPH: Double? { windKnots.map { $0 * Geo.mphPerKnot } }
    public var blowingSnow: Bool { wxcodes.contains { $0.contains("BLSN") } }
}

/// IEM's "currents" service: the latest observation of every station in a network (`ND_ASOS`, `MN_RWIS`).
public enum IEMCurrents {
    public static func url(network: String) -> URL {
        URL(string: "https://mesonet.agron.iastate.edu/api/1/currents.json?network=\(network)")!
    }

    /// Networks to check around a point: ASOS for each state within `miles`, plus Minnesota's road stations.
    /// (North Dakota and Kansas road stations aren't in IEM, and SD/NE/IA ones don't report visibility.)
    public static func networks(near p: GeoPoint, miles: Double, roadStations: Bool) -> [String] {
        // County centers sit up to ~25 miles inside a county, so look a bit further than the stations' distance.
        var states = Set(CountyDirectory.within(miles: miles + 25, of: p).map(\.county.state))
        if states.isEmpty, let c = CountyDirectory.nearest(to: p) { states.insert(c.state) }
        var out = states.sorted().map { "\($0)_ASOS" }
        if roadStations && states.contains("MN") { out.append("MN_RWIS") }
        return out
    }

    /// Parses `{"data": [{station, name, state, lat, lon, utc_valid, vsby, sknt, gust, tmpf, wxcodes}, …]}`.
    public static func parse(_ data: Data) throws -> [SurfaceOb] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["data"] as? [[String: Any]] else { throw RadioPlusParseError.format("IEM currents") }
        return rows.compactMap { r in
            guard let st = r["station"] as? String, let lat = num(r["lat"]), let lon = num(r["lon"]),
                  let t = (r["utc_valid"] as? String).flatMap(WxDate.iso) else { return nil }
            var codes: [String] = []
            if let s = r["wxcodes"] as? String { codes = s.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init) }
            if let a = r["wxcodes"] as? [String] { codes = a }
            return SurfaceOb(station: st, name: (r["name"] as? String) ?? st, state: (r["state"] as? String) ?? "",
                             point: GeoPoint(lat: lat, lon: lon), time: t, visibilityMiles: num(r["vsby"]), windKnots: num(r["sknt"]),
                             gustKnots: gust(num(r["gust"]), wind: num(r["sknt"])), tempF: num(r["tmpf"]), wxcodes: codes)
        }
    }

    /// Drops impossible gusts: road stations sometimes report a broken sensor's value (190 knots with a 16-knot wind).
    static func gust(_ g: Double?, wind: Double?) -> Double? {
        guard let g, g >= 0, g <= 100 else { return nil }
        if let w = wind, g > 50, g > w * 3 + 20 { return nil }
        return g
    }

    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d.isFinite ? d : nil }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }
}

/// WPC Winter Storm Severity Index impact levels.
public enum WSSIImpact: Int, Codable, CaseIterable, Comparable, Sendable {
    case none = 0, limited, minor, moderate, major, extreme

    public init(text: String) {
        switch text.uppercased() {
        case let t where t.contains("EXTREME"): self = .extreme
        case let t where t.contains("MAJOR"): self = .major
        case let t where t.contains("MODERATE"): self = .moderate
        case let t where t.contains("MINOR"): self = .minor
        case let t where t.contains("LIMITED") || t.contains("WINTER WEATHER AREA"): self = .limited
        default: self = .none
        }
    }

    public static func < (a: WSSIImpact, b: WSSIImpact) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .none: return "None"
        case .limited: return "Limited"
        case .minor: return "Minor"
        case .moderate: return "Moderate"
        case .major: return "Major"
        case .extreme: return "Extreme"
        }
    }
}

/// The WSSI's blowing snow layer at a point (ArcGIS map service query).
public enum WSSI {
    /// Layer 24 = Blowing Snow, Day 1 (25/26 = days 2/3, 27 = days 1–3).
    public static func pointURL(_ p: GeoPoint, layer: Int = 24) -> URL {
        URL(string: String(format: "https://mapservices.weather.noaa.gov/vector/rest/services/outlooks/wpc_wssi/MapServer/%d/query?geometry=%.4f,%.4f&geometryType=esriGeometryPoint&inSR=4326&spatialRel=esriSpatialRelIntersects&outFields=impact,valid_time,start_time,end_time&returnGeometry=false&f=json",
                          layer, p.lon, p.lat))!
    }

    public struct Result: Codable, Hashable, Sendable {
        public var impact: WSSIImpact
        public var start: Date?
        public var end: Date?
    }

    /// The highest impact among the returned areas (nil when the point isn't in any).
    public static func parse(_ data: Data) throws -> Result? {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RadioPlusParseError.format("WSSI") }
        if root["error"] != nil { throw RadioPlusParseError.format("WSSI error") }
        let feats = (root["features"] as? [[String: Any]]) ?? []
        let results: [Result] = feats.compactMap { f in
            guard let a = f["attributes"] as? [String: Any], let i = a["impact"] as? String else { return nil }
            return Result(impact: WSSIImpact(text: i), start: (a["start_time"] as? String).flatMap(time),
                          end: (a["end_time"] as? String).flatMap(time))
        }
        return results.max { $0.impact < $1.impact }.flatMap { $0.impact == .none ? nil : $0 }
    }

    /// "18Z 2026/12/13" → Date.
    static func time(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "HH'Z' yyyy/MM/dd"
        return f.date(from: s.trimmingCharacters(in: .whitespaces))
    }
}

public enum RadioPlusParseError: Error, LocalizedError {
    case format(String)
    public var errorDescription: String? {
        switch self { case .format(let what): return "\(what) wasn't in the expected format." }
    }
}

/// Ground blizzard / blowing snow: stations near you with low visibility and strong gusts (or blowing snow), and the
/// WSSI's blowing snow impact where you are and ahead of you.
public struct BlowingSnowWatch: Codable, Hashable, Sendable {
    var announcedStations: [String: Date] = [:]
    var announcedWSSI: WSSIImpact?
    var announcedWSSIAt: Date?

    public init() {}

    public static func inSeason(_ date: Date, calendar: Calendar = .current) -> Bool {
        let m = calendar.component(.month, from: date)
        return m >= 10 || m <= 4
    }

    public static func qualifies(_ o: SurfaceOb, _ opt: BlowingSnowOptions, now: Date) -> Bool {
        guard now.timeIntervalSince(o.time) <= 75 * 60, let v = o.visibilityMiles else { return false }
        let wind = max(o.gustMPH ?? 0, o.windMPH ?? 0)
        if v <= opt.maxVisibilityMiles && wind >= opt.minGustMPH { return true }
        return o.blowingSnow && v <= max(opt.maxVisibilityMiles, 3) && wind >= 20
    }

    public mutating func update(obs: [SurfaceOb], you: GeoPoint, heading: Double?, now: Date, announcer: RadioPlusAnnouncer,
                                options opt: BlowingSnowOptions, compass: CompassStyle = .eight) -> Announcement? {
        announcedStations = announcedStations.filter { now.timeIntervalSince($0.value) < 3600 }
        let limit = announcer.rule.maxDistanceMiles > 0 ? announcer.rule.maxDistanceMiles : 30
        let bad = obs.filter { Self.qualifies($0, opt, now: now) && Geo.distanceMiles(you, $0.point) <= limit }
            .sorted { ($0.visibilityMiles ?? 10, Geo.distanceMiles(you, $0.point)) < ($1.visibilityMiles ?? 10, Geo.distanceMiles(you, $1.point)) }
        guard announcer.isOn, let worst = bad.first, announcedStations[worst.station] == nil else { return nil }
        for o in bad { announcedStations[o.station] = now }
        let miles = Geo.distanceMiles(you, worst.point)
        let text = Self.spoken(worst, others: bad.count - 1, you: you, heading: heading, compass: compass)
        return announcer.make(id: "blsn-\(worst.station)-\(Int(now.timeIntervalSince1970 / 3600))", date: now,
                              title: "Ground blizzard · \(Self.visibilityShort(worst.visibilityMiles)) at \(worst.name)",
                              spoken: text, point: worst.point, miles: miles)
    }

    public static func spoken(_ o: SurfaceOb, others: Int, you: GeoPoint, heading: Double?, compass: CompassStyle) -> String {
        let miles = Geo.distanceMiles(you, o.point)
        let bearing = Geo.bearing(from: you, to: o.point)
        var cond = "visibility \(visibility(o.visibilityMiles ?? 0))"
        if let g = o.gustMPH, g >= 20 { cond += " with gusts to \(Int(g.rounded())) miles per hour" }
        else if let w = o.windMPH, w >= 20 { cond += " with winds of \(Int(w.rounded())) miles per hour" }
        if o.blowingSnow { cond += " and blowing snow" }
        let place = Spoken.placeCase(o.name.capitalized)
        var where_ = miles < 3 ? "right around you" : "\(Spoken.distance(miles)) to the \(Compass.name(for: bearing, style: compass))"
        if miles >= 3, let r = RelativeDirection.phrase(bearing: bearing, heading: heading) { where_ += ", \(r)" }
        var s = ["Ground blizzard conditions. \(place) reports \(cond), \(where_)"]
        if others > 0 { s.append(others == 1 ? "One more station nearby reports the same" : "\(others) more stations nearby report the same") }
        return Spoken.joinSentences(s)
    }

    /// "one quarter mile", "half a mile", "1 mile", "3 miles"
    public static func visibility(_ v: Double) -> String {
        switch v {
        case ..<0.2: return "less than a quarter mile"
        case ..<0.375: return "one quarter mile"
        case ..<0.625: return "one half mile"
        case ..<0.875: return "three quarters of a mile"
        case ..<1.5: return "1 mile"
        default: return "\(Int(v.rounded())) miles"
        }
    }

    static func visibilityShort(_ v: Double?) -> String {
        guard let v else { return "low visibility" }
        switch v {
        case ..<0.375: return "¼ mi"
        case ..<0.625: return "½ mi"
        case ..<0.875: return "¾ mi"
        default: return "\(Int(v.rounded())) mi"
        }
    }

    /// WSSI blowing snow impact at your position (or ahead). Announced when it first reaches the minimum, and again
    /// when it gets worse; repeated at most every 6 hours.
    public mutating func update(wssi: WSSI.Result?, ahead: Bool, now: Date, announcer: RadioPlusAnnouncer, options opt: BlowingSnowOptions,
                                timeZone: TimeZone = .current) -> Announcement? {
        guard announcer.isOn, opt.useWSSI, let w = wssi, w.impact >= opt.wssiMinImpact else {
            if wssi == nil || (wssi?.impact ?? .none) < opt.wssiMinImpact { announcedWSSI = nil }
            return nil
        }
        if let last = announcedWSSI, w.impact <= last, let at = announcedWSSIAt, now.timeIntervalSince(at) < 6 * 3600 { return nil }
        announcedWSSI = w.impact
        announcedWSSIAt = now
        var text = "The Winter Storm Severity Index shows \(w.impact.label.lowercased()) blowing snow impacts \(ahead ? "ahead of you on your route" : "where you are")"
        if let end = w.end, end > now { text += ", through \(Self.dayAndTime(end, now: now, timeZone: timeZone))" }
        return announcer.make(id: "wssi-\(w.impact.rawValue)-\(Int(now.timeIntervalSince1970 / 3600))", date: now,
                              title: "Blowing snow impacts · \(w.impact.label) (WSSI)", spoken: Spoken.joinSentences([text]))
    }

    /// "6 PM tonight", "noon Tuesday"
    static func dayAndTime(_ d: Date, now: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let clock = Spoken.clock(d, use24Hour: false, sayAMPM: true, timeZone: timeZone).replacingOccurrences(of: ":00", with: "")
        if cal.isDate(d, inSameDayAs: now) { return "\(clock) today" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "EEEE"
        return "\(clock) \(f.string(from: d))"
    }
}
