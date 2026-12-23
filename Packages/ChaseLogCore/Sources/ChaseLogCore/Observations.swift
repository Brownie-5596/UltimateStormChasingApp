import Foundation
import StormRadioCore

/// The latest observation from the nearest NWS station (api.weather.gov), for the wind chill timer and to fill in
/// pressure on a Kestrel reading.
public struct StationObservation: Codable, Hashable, Sendable {
    public var stationID: String
    public var stationName: String?
    public var time: Date?
    public var tempF: Double?
    public var dewpointF: Double?
    public var humidity: Double?
    public var windMph: Double?
    public var gustMph: Double?
    public var windFromDegrees: Double?
    public var pressureInHg: Double?
    public var windChillF: Double?
    public var lat: Double?
    public var lon: Double?

    public init(stationID: String, stationName: String? = nil, time: Date? = nil, tempF: Double? = nil, dewpointF: Double? = nil,
                humidity: Double? = nil, windMph: Double? = nil, gustMph: Double? = nil, windFromDegrees: Double? = nil,
                pressureInHg: Double? = nil, windChillF: Double? = nil, lat: Double? = nil, lon: Double? = nil) {
        self.stationID = stationID
        self.stationName = stationName
        self.time = time
        self.tempF = tempF
        self.dewpointF = dewpointF
        self.humidity = humidity
        self.windMph = windMph
        self.gustMph = gustMph
        self.windFromDegrees = windFromDegrees
        self.pressureInHg = pressureInHg
        self.windChillF = windChillF
        self.lat = lat
        self.lon = lon
    }
}

/// Parses api.weather.gov station lists and observations.
public enum ObservationParser {
    struct Quantity: Decodable {
        var value: Double?
        var unitCode: String?
    }

    struct ObsResponse: Decodable {
        struct Geometry: Decodable { var coordinates: [Double]? }
        struct Props: Decodable {
            var station: String?
            var stationId: String?
            var stationName: String?
            var timestamp: String?
            var temperature: Quantity?
            var dewpoint: Quantity?
            var relativeHumidity: Quantity?
            var windSpeed: Quantity?
            var windGust: Quantity?
            var windDirection: Quantity?
            var barometricPressure: Quantity?
            var seaLevelPressure: Quantity?
            var windChill: Quantity?
        }
        var geometry: Geometry?
        var properties: Props
    }

    struct StationsResponse: Decodable {
        struct Feature: Decodable {
            struct Props: Decodable { var stationIdentifier: String; var name: String? }
            var properties: Props
        }
        var features: [Feature]
    }

    /// Station ids from `/points/{lat},{lon}/stations` (nearest first, as the NWS sorts them).
    public static func stations(_ data: Data) throws -> [(id: String, name: String?)] {
        try JSONDecoder().decode(StationsResponse.self, from: data).features.map { ($0.properties.stationIdentifier, $0.properties.name) }
    }

    /// `/stations/{id}/observations/latest`.
    public static func observation(_ data: Data, stationID: String, stationName: String? = nil) throws -> StationObservation {
        let r = try JSONDecoder().decode(ObsResponse.self, from: data)
        let p = r.properties
        var o = StationObservation(stationID: p.stationId ?? stationID, stationName: p.stationName ?? stationName)
        o.time = p.timestamp.flatMap(parseDate)
        o.tempF = temperatureF(p.temperature)
        o.dewpointF = temperatureF(p.dewpoint)
        o.humidity = p.relativeHumidity?.value
        o.windMph = speedMph(p.windSpeed)
        o.gustMph = speedMph(p.windGust)
        o.windFromDegrees = p.windDirection?.value
        o.pressureInHg = (p.barometricPressure?.value ?? p.seaLevelPressure?.value).map(WeatherMath.paToInHg)
        o.windChillF = temperatureF(p.windChill)
        if let c = r.geometry?.coordinates, c.count >= 2 { o.lon = c[0]; o.lat = c[1] }
        if o.windChillF == nil, let t = o.tempF, let v = o.windMph { o.windChillF = WeatherMath.windChillF(tempF: t, windMph: v) }
        return o
    }

    static func temperatureF(_ q: Quantity?) -> Double? {
        guard let v = q?.value else { return nil }
        let unit = q?.unitCode ?? ""
        return unit.hasSuffix("degF") ? v : WeatherMath.cToF(v)
    }

    static func speedMph(_ q: Quantity?) -> Double? {
        guard let v = q?.value else { return nil }
        let unit = q?.unitCode ?? ""
        if unit.hasSuffix("m_s-1") { return WeatherMath.msToMph(v) }
        if unit.hasSuffix("kn") || unit.hasSuffix("kt") { return v * 1.150779 }
        if unit.hasSuffix("mi_h-1") { return v }
        return WeatherMath.kmhToMph(v)
    }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}

// MARK: - Nearest station (spec 20)

extension ObservationParser {
    struct PointsResponse: Decodable {
        struct Props: Decodable { var observationStations: String? }
        var properties: Props
    }

    /// The `observationStations` link from `/points/{lat},{lon}` (a list of stations, nearest first).
    public static func observationStationsURL(_ data: Data) throws -> URL {
        let r = try JSONDecoder().decode(PointsResponse.self, from: data)
        guard let s = r.properties.observationStations, let url = URL(string: s) else { throw ObservationError.noStations }
        return url
    }
}

/// Why the nearest observation couldn't be had, in plain words.
public enum ObservationError: LocalizedError, Equatable {
    /// The server answered with an error number.
    case http(Int)
    case noStations
    case noData
    case offline

    public var errorDescription: String? {
        switch self {
        case .http(let code): return "The weather service didn't answer (error \(code)). Try again in a minute."
        case .noStations: return "The weather service didn't list any stations near you. Try again in a minute."
        case .noData: return "The stations near you haven't reported lately. Try again in a few minutes."
        case .offline: return "No internet connection. Try again once you have signal."
        }
    }
}

/// The nearest airport weather report (METAR) from the Aviation Weather Center's data API, when the NWS doesn't
/// answer: `https://aviationweather.gov/api/data/metar?bbox=...&format=json`.
public enum MetarParser {
    struct Metar: Decodable {
        var icaoId: String?
        var obsTime: Double?
        var temp: Double?
        var dewp: Double?
        var wdir: LooseNumber?
        var wspd: Double?
        var wgst: Double?
        var altim: Double?
        var lat: Double?
        var lon: Double?
        var name: String?
    }

    /// A number that may come as text ("VRB" for variable wind).
    struct LooseNumber: Decodable {
        var value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            value = (try? c.decode(Double.self)) ?? (try? c.decode(String.self)).flatMap(Double.init)
        }
    }

    /// The search box around a point (about 60 miles each way).
    public static func url(near p: GeoPoint, degrees: Double = 1) -> URL {
        let box = String(format: "%.2f,%.2f,%.2f,%.2f", p.lat - degrees, p.lon - degrees * 1.4, p.lat + degrees, p.lon + degrees * 1.4)
        return URL(string: "https://aviationweather.gov/api/data/metar?bbox=\(box)&format=json")!
    }

    /// The best report near `p` (see `ObservationChooser`): the closest recent one with a temperature and wind.
    public static func nearest(_ data: Data, to p: GeoPoint, now: Date = Date()) throws -> StationObservation {
        let list = try JSONDecoder().decode([Metar].self, from: data)
        let sorted = list.filter { $0.temp != nil && $0.lat != nil && $0.lon != nil && $0.icaoId != nil }
            .sorted { Geo.distanceMiles(GeoPoint(lat: $0.lat!, lon: $0.lon!), p) < Geo.distanceMiles(GeoPoint(lat: $1.lat!, lon: $1.lon!), p) }
            .map(observation)
        guard let best = ObservationChooser.best(sorted, now: now) else { throw ObservationError.noData }
        return best
    }

    private static func observation(_ m: Metar) -> StationObservation {
        var o = StationObservation(stationID: m.icaoId!, stationName: m.name.map(cleanName))
        o.time = m.obsTime.map { Date(timeIntervalSince1970: $0) }
        o.tempF = m.temp.map(WeatherMath.cToF)
        o.dewpointF = m.dewp.map(WeatherMath.cToF)
        o.windMph = m.wspd.map { $0 * 1.150779 }
        o.gustMph = m.wgst.map { $0 * 1.150779 }
        o.windFromDegrees = m.wdir?.value
        o.pressureInHg = m.altim.map { $0 * 0.0295300 }
        o.lat = m.lat
        o.lon = m.lon
        if let t = o.tempF, let v = o.windMph { o.windChillF = WeatherMath.windChillF(tempF: t, windMph: v) }
        return o
    }

    /// "Crookston Muni, MN, US" → "Crookston Muni, MN".
    static func cleanName(_ s: String) -> String {
        s.hasSuffix(", US") ? String(s.dropLast(4)) : s
    }
}

/// Picks which station to trust for the wind chill. A station that stopped reporting hours ago, or one whose wind
/// sensor is iced up, is passed over for the next one.
public enum ObservationChooser {
    /// Stations report about once an hour; older than this is old.
    public static let freshSeconds: TimeInterval = 90 * 60

    public static func isFresh(_ o: StationObservation, now: Date) -> Bool {
        guard let t = o.time else { return false }
        return now.timeIntervalSince(t) <= freshSeconds
    }

    /// Recent, with both temperature and wind: no need to look further.
    public static func isComplete(_ o: StationObservation, now: Date) -> Bool {
        isFresh(o, now: now) && o.tempF != nil && o.windMph != nil
    }

    /// The best of `list` (nearest first): the nearest recent one with wind, then the nearest recent one without,
    /// and if nothing is recent, the same among the newest there are (the screen shows how old it is).
    public static func best(_ list: [StationObservation], now: Date) -> StationObservation? {
        let usable = list.filter { $0.tempF != nil }
        var pool = usable.filter { isFresh($0, now: now) }
        if pool.isEmpty {
            let newest = usable.compactMap(\.time).max()
            pool = usable.filter { o in newest.map { n in o.time.map { n.timeIntervalSince($0) <= freshSeconds } ?? false } ?? true }
        }
        return pool.first { $0.windMph != nil } ?? pool.first
    }

    /// Minutes since the station reported, and whether that's too old to trust ("Reported 3 hr ago").
    public static func age(_ o: StationObservation, now: Date) -> (text: String, old: Bool) {
        guard let t = o.time else { return ("The station didn't say when it reported.", true) }
        let m = max(0, Int(now.timeIntervalSince(t) / 60))
        let old = !isFresh(o, now: now)
        let ago = m < 1 ? "just now" : m < 90 ? "\(m) min ago" : m < 48 * 60 ? "\(Int((Double(m) / 60).rounded())) hr ago" : "\(m / 1440) days ago"
        return (old ? "Old report: \(ago). It may be colder or windier now." : "Reported \(ago).", old)
    }
}

/// How a station's report reads on screen.
public enum StationText {
    /// "Grand Forks Intl (KGFK), 4 mi NW of you, at 2:53 PM: 12°F, wind 18 gusting 27 mph."
    public static func summary(_ o: StationObservation, from you: GeoPoint?, timeZone: TimeZone = .current) -> String {
        var head = o.stationName.map { "\($0) (\(o.stationID))" } ?? o.stationID
        if let lat = o.lat, let lon = o.lon, let you {
            let station = GeoPoint(lat: lat, lon: lon)
            let miles = Geo.distanceMiles(you, station)
            if miles < 1 {
                head += ", less than a mile away"
            } else {
                head += ", \(Int(miles.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: you, to: station))) of you"
            }
        }
        if let t = o.time {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = timeZone
            f.dateFormat = "h:mm a"
            head += ", at \(f.string(from: t))"
        }
        let temp = o.tempF.map { "\(Int($0.rounded()))°F" } ?? "no temperature"
        var wind = o.windMph == nil ? "wind not reported" : "wind calm"
        if let w = o.windMph, w >= 1 {
            wind = "wind \(Int(w.rounded()))" + (o.gustMph.map { " gusting \(Int($0.rounded()))" } ?? "") + " mph"
        }
        return "\(head): \(temp), \(wind)."
    }
}
