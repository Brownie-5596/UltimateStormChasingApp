import Foundation
import StormRadioCore

/// One hour of the point forecast.
public struct MeteogramHour: Codable, Hashable, Sendable {
    public var time: Date
    public var tempF: Double?
    public var dewF: Double?
    public var windMph: Double?
    public var gustMph: Double?
    public var windDirection: Double?
    public var cape: Double?
    /// inches in the hour
    public var precipInches: Double?
    public var snowInches: Double?
    public var visibilityMiles: Double?
    public var cloudCover: Double?
}

public struct Meteogram: Codable, Hashable, Sendable {
    public var model: String
    public var point: GeoPoint?
    public var hours: [MeteogramHour]
}

public enum MeteogramSource {
    static let variables = ["temperature_2m", "dew_point_2m", "wind_speed_10m", "wind_gusts_10m", "wind_direction_10m",
                            "cape", "precipitation", "snowfall", "visibility", "cloud_cover"]

    /// HRRR for the next `hours` hours (10 variables = 1 of Open-Meteo's free calls).
    public static func url(point: GeoPoint, model: String = "gfs_hrrr", hours: Int = 18) -> URL {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.3f", point.lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.3f", point.lon)),
            URLQueryItem(name: "hourly", value: variables.joined(separator: ",")),
            URLQueryItem(name: "models", value: model),
            URLQueryItem(name: "forecast_hours", value: String(hours)),
            URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
            URLQueryItem(name: "wind_speed_unit", value: "mph"),
            URLQueryItem(name: "precipitation_unit", value: "inch"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
        ]
        return c.url!
    }

    public static func parse(_ data: Data, modelName: String = "HRRR") throws -> Meteogram {
        let t = try OpenMeteoTable(data)
        let visFactor = t.units["visibility"].map { $0.lowercased().hasPrefix("ft") ? 1 / 5280.0 : 1 / 1609.344 } ?? 1 / 1609.344
        let hours = t.times.enumerated().map { i, time in
            MeteogramHour(time: time, tempF: t.value("temperature_2m", i), dewF: t.value("dew_point_2m", i),
                          windMph: t.value("wind_speed_10m", i), gustMph: t.value("wind_gusts_10m", i),
                          windDirection: t.value("wind_direction_10m", i), cape: t.value("cape", i),
                          precipInches: t.value("precipitation", i), snowInches: t.value("snowfall", i),
                          visibilityMiles: t.value("visibility", i).map { $0 * visFactor },
                          cloudCover: t.value("cloud_cover", i))
        }.filter { $0.tempF != nil }
        guard !hours.isEmpty else { throw DashboardParseError.empty("forecast") }
        return Meteogram(model: modelName, point: t.point, hours: hours)
    }
}
