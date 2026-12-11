import Foundation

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
