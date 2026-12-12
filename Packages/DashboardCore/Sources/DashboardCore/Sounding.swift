import Foundation
import StormRadioCore

/// One level of a sounding. Temperatures °C, pressure hPa, height m above sea level, wind knots / degrees (from).
public struct SoundingLevel: Codable, Hashable, Sendable {
    public var pressure: Double
    public var height: Double
    public var temperature: Double?
    public var dewpoint: Double?
    public var windDirection: Double?
    public var windSpeed: Double?

    public init(pressure: Double, height: Double, temperature: Double?, dewpoint: Double?, windDirection: Double?, windSpeed: Double?) {
        self.pressure = pressure
        self.height = height
        self.temperature = temperature
        self.dewpoint = dewpoint
        self.windDirection = windDirection
        self.windSpeed = windSpeed
    }

    /// Wind as (u, v) in knots, or nil.
    public var wind: WindVector? {
        guard let d = windDirection, let s = windSpeed else { return nil }
        return WindVector(fromDirection: d, speed: s)
    }
}

/// A whole sounding, surface first (highest pressure first).
public struct Sounding: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case observed, model, radar
    }

    public var kind: Kind
    /// "KOAX 12Z" or "HRRR at your location".
    public var title: String
    public var station: String?
    public var point: GeoPoint?
    public var valid: Date
    public var levels: [SoundingLevel]

    public init(kind: Kind, title: String, station: String? = nil, point: GeoPoint? = nil, valid: Date, levels: [SoundingLevel]) {
        self.kind = kind
        self.title = title
        self.station = station
        self.point = point
        self.valid = valid
        self.levels = Sounding.clean(levels)
    }

    /// Sorted by pressure (surface first), duplicates and levels without a height dropped.
    static func clean(_ levels: [SoundingLevel]) -> [SoundingLevel] {
        var seen = Set<Double>()
        return levels
            .filter { $0.pressure > 0 && $0.height.isFinite }
            .sorted { $0.pressure > $1.pressure }
            .filter { seen.insert($0.pressure).inserted }
    }

    public var surface: SoundingLevel? { levels.first }
    public var surfaceHeight: Double { levels.first?.height ?? 0 }

    /// Levels with both temperature and dewpoint (for parcels).
    public var thermoLevels: [SoundingLevel] { levels.filter { $0.temperature != nil && $0.dewpoint != nil } }

    /// Wind profile by height above ground (m), lowest first.
    public var windProfile: WindProfile {
        WindProfile(levels.compactMap { l in l.wind.map { WindLevel(heightAGL: l.height - surfaceHeight, wind: $0) } })
    }
}

// MARK: - Observed soundings (IEM RAOB JSON)

/// Upper-air stations around the chase area (IEM uses the 4-letter id).
public struct RAOBStation: Hashable, Sendable {
    public var id: String
    public var name: String
    public var point: GeoPoint

    public static let all: [RAOBStation] = [
        RAOBStation(id: "KBIS", name: "Bismarck", point: GeoPoint(lat: 46.77, lon: -100.76)),
        RAOBStation(id: "KABR", name: "Aberdeen", point: GeoPoint(lat: 45.46, lon: -98.41)),
        RAOBStation(id: "KUNR", name: "Rapid City", point: GeoPoint(lat: 44.07, lon: -103.21)),
        RAOBStation(id: "KOAX", name: "Omaha (Valley)", point: GeoPoint(lat: 41.32, lon: -96.37)),
        RAOBStation(id: "KLBF", name: "North Platte", point: GeoPoint(lat: 41.13, lon: -100.70)),
        RAOBStation(id: "KMPX", name: "Chanhassen", point: GeoPoint(lat: 44.85, lon: -93.57)),
        RAOBStation(id: "KINL", name: "International Falls", point: GeoPoint(lat: 48.57, lon: -93.38)),
        RAOBStation(id: "KDDC", name: "Dodge City", point: GeoPoint(lat: 37.76, lon: -99.97)),
        RAOBStation(id: "KTOP", name: "Topeka", point: GeoPoint(lat: 39.07, lon: -95.63)),
        RAOBStation(id: "KDVN", name: "Davenport", point: GeoPoint(lat: 41.61, lon: -90.58)),
        RAOBStation(id: "KGGW", name: "Glasgow", point: GeoPoint(lat: 48.21, lon: -106.63)),
        RAOBStation(id: "KGRB", name: "Green Bay", point: GeoPoint(lat: 44.48, lon: -88.11)),
        RAOBStation(id: "KSGF", name: "Springfield", point: GeoPoint(lat: 37.24, lon: -93.40)),
        RAOBStation(id: "KDNR", name: "Denver", point: GeoPoint(lat: 39.77, lon: -104.87)),
        RAOBStation(id: "KOUN", name: "Norman", point: GeoPoint(lat: 35.18, lon: -97.44)),
    ]

    /// Nearest stations, closest first.
    public static func nearest(to p: GeoPoint, count: Int = 3) -> [(station: RAOBStation, miles: Double)] {
        all.map { ($0, Geo.distanceMiles(p, $0.point)) }.sorted { $0.1 < $1.1 }.prefix(count).map { ($0.0, $0.1) }
    }

    /// The most recent synoptic launch time (00Z or 12Z) whose data should be in by `now`
    /// (soundings come in about 1.5 hours after launch time).
    public static func latestSynopticTime(now: Date) -> Date {
        let ready = now.addingTimeInterval(-90 * 60)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day, .hour], from: ready)
        let hour = (c.hour ?? 0) >= 12 ? 12 : 0
        return cal.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: hour)) ?? ready
    }
}

public enum RAOBParser {
    /// IEM `json/raob.py` → the first profile with data.
    public static func parse(_ data: Data, stationName: String? = nil) throws -> Sounding {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = root["profiles"] as? [[String: Any]] else { throw DashboardParseError.format("sounding") }
        for p in profiles {
            guard let rows = p["profile"] as? [[String: Any]] else { continue }
            let levels: [SoundingLevel] = rows.compactMap { r in
                guard let pres = num(r["pres"]), let h = num(r["hght"]) else { return nil }
                return SoundingLevel(pressure: pres, height: h, temperature: num(r["tmpc"]), dewpoint: num(r["dwpc"]),
                                     windDirection: num(r["drct"]), windSpeed: num(r["sknt"]))
            }
            // Drop levels below the ground (no temperature before the first real one).
            guard let firstReal = levels.sorted(by: { $0.pressure > $1.pressure }).firstIndex(where: { $0.temperature != nil })
            else { continue }
            let trimmed = Array(levels.sorted(by: { $0.pressure > $1.pressure })[firstReal...])
            guard trimmed.count >= 5 else { continue }
            let station = p["station"] as? String
            let valid = (p["valid"] as? String).flatMap(DashboardDates.iso) ?? Date()
            let hour = DashboardDates.utcHourLabel(valid)
            return Sounding(kind: .observed, title: "\(stationName ?? station ?? "Sounding") \(hour)", station: station,
                            valid: valid, levels: trimmed)
        }
        throw DashboardParseError.empty("sounding")
    }
}

// MARK: - Model sounding at a point (Open-Meteo pressure levels)

public enum OpenMeteoSounding {
    /// Levels HRRR returns through Open-Meteo (hPa), surface to 100 hPa.
    public static let levels: [Int] = [1000, 975, 950, 925, 900, 875, 850, 825, 800, 775, 750, 700, 650, 600, 550, 500,
                                       450, 400, 350, 300, 275, 250, 225, 200, 175, 150, 125, 100]

    public static let surfaceVariables = ["temperature_2m", "dew_point_2m", "surface_pressure", "wind_speed_10m", "wind_direction_10m"]

    /// One request = about 15 of Open-Meteo's free calls (145 variables), for the next `hours` hours.
    public static func url(point: GeoPoint, model: String = "gfs_hrrr", hours: Int = 12) -> URL {
        var vars: [String] = []
        for l in levels {
            for v in ["temperature", "dew_point", "wind_speed", "wind_direction", "geopotential_height"] { vars.append("\(v)_\(l)hPa") }
        }
        vars += surfaceVariables
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.3f", point.lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.3f", point.lon)),
            URLQueryItem(name: "hourly", value: vars.joined(separator: ",")),
            URLQueryItem(name: "models", value: model),
            URLQueryItem(name: "forecast_hours", value: String(hours)),
            URLQueryItem(name: "past_hours", value: "1"),
            URLQueryItem(name: "wind_speed_unit", value: "kn"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
        ]
        return c.url!
    }

    /// Every forecast hour in the response as a sounding (hours with no data are skipped).
    public static func parse(_ data: Data, modelName: String = "HRRR") throws -> [Sounding] {
        let t = try OpenMeteoTable(data)
        let point = t.point
        let elevation = t.elevation ?? 0
        var out: [Sounding] = []
        for (i, time) in t.times.enumerated() {
            var lv: [SoundingLevel] = []
            let psfc = t.value("surface_pressure", i)
            if let ps = psfc {
                lv.append(SoundingLevel(pressure: ps, height: elevation, temperature: t.value("temperature_2m", i),
                                        dewpoint: t.value("dew_point_2m", i), windDirection: t.value("wind_direction_10m", i),
                                        windSpeed: t.value("wind_speed_10m", i)))
            }
            for p in levels {
                let pd = Double(p)
                if let ps = psfc, pd >= ps - 1 { continue }   // below (or at) the ground
                guard let z = t.value("geopotential_height_\(p)hPa", i) else { continue }
                if z <= elevation { continue }
                lv.append(SoundingLevel(pressure: pd, height: z, temperature: t.value("temperature_\(p)hPa", i),
                                        dewpoint: t.value("dew_point_\(p)hPa", i),
                                        windDirection: t.value("wind_direction_\(p)hPa", i),
                                        windSpeed: t.value("wind_speed_\(p)hPa", i)))
            }
            guard lv.filter({ $0.temperature != nil }).count >= 8 else { continue }
            out.append(Sounding(kind: .model, title: "\(modelName) at this spot", point: point, valid: time, levels: lv))
        }
        if out.isEmpty { throw DashboardParseError.empty("model sounding") }
        return out
    }
}

/// Open-Meteo's hourly table (`timeformat=unixtime`).
public struct OpenMeteoTable {
    public var times: [Date]
    public var columns: [String: [Double?]]
    /// Units per column ("m", "ft", "°F"…).
    public var units: [String: String]
    public var elevation: Double?
    public var point: GeoPoint?

    public init(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DashboardParseError.format("forecast") }
        if let reason = root["reason"] as? String { throw DashboardParseError.server(reason) }
        guard let hourly = root["hourly"] as? [String: Any], let time = hourly["time"] as? [Any] else {
            throw DashboardParseError.format("forecast")
        }
        times = time.compactMap { num($0).map { Date(timeIntervalSince1970: $0) } }
        var cols: [String: [Double?]] = [:]
        for (k, v) in hourly where k != "time" {
            if let arr = v as? [Any] { cols[k] = arr.map { num($0) } }
        }
        columns = cols
        units = (root["hourly_units"] as? [String: String]) ?? [:]
        elevation = num(root["elevation"])
        if let la = num(root["latitude"]), let lo = num(root["longitude"]) { point = GeoPoint(lat: la, lon: lo) }
    }

    public func value(_ column: String, _ i: Int) -> Double? {
        guard let c = columns[column], i < c.count else { return nil }
        return c[i]
    }
}

// MARK: - Shared helpers

public enum DashboardParseError: LocalizedError, Equatable {
    case format(String)
    case empty(String)
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .format(let what): return "The \(what) data wasn't in the expected format."
        case .empty(let what): return "No \(what) data right now."
        case .server(let reason): return reason
        }
    }
}

/// A JSON number, a numeric string, or nil ("M", "", null).
func num(_ any: Any?) -> Double? {
    switch any {
    case let d as Double: return d.isFinite ? d : nil
    case let i as Int: return Double(i)
    case let n as NSNumber: return n.doubleValue
    case let s as String:
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let d = Double(t), d.isFinite else { return nil }
        return d
    default: return nil
    }
}

public enum DashboardDates {
    static let isoFull: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func iso(_ s: String) -> Date? { isoFull.date(from: s) ?? isoFraction.date(from: s) }

    /// "12Z"
    public static func utcHourLabel(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return "\(cal.component(.hour, from: d))Z"
    }

    /// "2026-12-12 19:53" (UTC) etc.
    public static func utc(_ s: String, format: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = format
        return f.date(from: s)
    }
}
