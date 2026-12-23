import Foundation
import StormRadioCore

/// Is the ground frozen, thawing or soft? Rain only makes mud when it isn't frozen, and snow isn't rain.
public enum GroundState: String, Codable, Sendable { case frozen, thawing, soft, unknown }

/// Open-Meteo's model of the ground at one spot (free, no key).
public struct GroundPoint: Codable, Hashable, Sendable {
    public var point: GeoPoint
    /// The hour these are for.
    public var time: Date
    public var surfaceF: Double?
    /// About 2 inches down.
    public var belowF: Double?
    public var snowDepthInches: Double?
    /// Snow that went away in the last two days (inches of depth) while it was above freezing.
    public var melted: Double
    /// Share of the last three days' precipitation that fell as rain (0…1). nil: none worth counting.
    public var rainShare: Double?

    public var state: GroundState {
        guard let s = surfaceF else { return .unknown }
        if s <= 32 { return .frozen }
        // Thawed on top of frozen ground, or soaked by melting snow: the water can't go anywhere.
        if let b = belowF, b <= 32.5 { return .thawing }
        if melted >= 1 { return .thawing }
        return .soft
    }
}

public enum GroundFeed {
    /// Nine spots about 60 miles apart, for the hours up to now.
    public static func url(around p: GeoPoint) -> URL {
        let y = p.lat.rounded(), x = p.lon.rounded()
        var lat: [String] = [], lon: [String] = []
        for dy in [-1.0, 0, 1] { for dx in [-1.0, 0, 1] { lat.append(String(format: "%.1f", y + dy)); lon.append(String(format: "%.1f", x + dx)) } }
        return GridFeed.url("https://api.open-meteo.com", "/v1/forecast", [
            ("latitude", lat.joined(separator: ",")), ("longitude", lon.joined(separator: ",")),
            ("hourly", "temperature_2m,rain,showers,snowfall,snow_depth,soil_temperature_0cm,soil_temperature_6cm"),
            ("past_days", "3"), ("forecast_days", "1"), ("temperature_unit", "fahrenheit"), ("precipitation_unit", "inch"), ("timeformat", "unixtime"), ("timezone", "GMT")])
    }

    public static func parse(_ data: Data, now: Date) throws -> [GroundPoint] {
        let any = try? JSONSerialization.jsonObject(with: data)
        // A list for several spots, one object for one, and an object with "error" when it's over its limit.
        guard let list = any as? [[String: Any]] ?? (any as? [String: Any]).map({ [$0] }), !list.contains(where: { $0["error"] != nil }) else {
            throw HazardFeedError.notTheFeed("The ground temperature model")
        }
        let out: [GroundPoint] = list.compactMap { o in
            guard let lat = J.num(o["latitude"]), let lon = J.num(o["longitude"]), let h = o["hourly"] as? [String: Any], let times = h["time"] as? [Any] else { return nil }
            let units = o["hourly_units"] as? [String: Any] ?? [:]
            func column(_ k: String) -> [Double?] {
                let a = (h[k] as? [Any])?.map { J.num($0) } ?? []
                return a.count == times.count ? a : [Double?](repeating: nil, count: times.count)
            }
            guard let i = times.lastIndex(where: { (J.seconds($0) ?? .distantFuture) <= now }), let at = J.seconds(times[i]), now.timeIntervalSince(at) < 3 * 3600 else { return nil }
            let past = max(0, i - 71)...i
            func sum(_ k: String) -> Double { column(k)[past].reduce(0) { $0 + max(0, $1 ?? 0) } }
            // Depth comes in feet with inches, or in meters.
            let perUnit = (units["snow_depth"] as? String) == "ft" ? 12.0 : 39.37
            let depth = column("snow_depth").map { $0.map { $0 * perUnit } }
            let air = column("temperature_2m")
            var melted = 0.0
            for k in max(1, i - 47)...max(1, i) where k <= i {
                if let a = depth[k - 1], let b = depth[k], b < a, let t = air[k], t > 33 { melted += a - b }
            }
            // Snowfall is a depth: about 7 inches of it to 1 inch of water, in this model.
            let rain = sum("rain") + sum("showers"), snow = sum("snowfall") / 7
            return GroundPoint(point: GeoPoint(lat: lat, lon: lon), time: at, surfaceF: column("soil_temperature_0cm")[i], belowF: column("soil_temperature_6cm")[i],
                               snowDepthInches: depth[i], melted: melted, rainShare: rain + snow < 0.03 ? nil : rain / (rain + snow))
        }
        guard !out.isEmpty else { throw HazardFeedError.empty("The ground temperature model") }
        return out
    }
}

/// What's known about the ground at one spot.
public struct GroundInfo: Hashable, Sendable {
    public var state: GroundState
    /// Share of recent precipitation that was rain. nil: not known.
    public var rainShare: Double?
    public var why: String

    public init(state: GroundState, rainShare: Double?, why: String) { self.state = state; self.rainShare = rainShare; self.why = why }

    /// The model if it's recent, else a careful guess from the nearest fresh weather station, else the season.
    public static func at(_ p: GeoPoint, model: [GroundPoint], obs: [RoadOb], now: Date) -> GroundInfo {
        let near = model.filter { now.timeIntervalSince($0.time) < 6 * 3600 }.map { ($0, Geo.distanceMiles($0.point, p)) }.min { $0.1 < $1.1 }
        if let (m, d) = near, d <= 60, m.state != .unknown, let s = m.surfaceF {
            let t = "ground surface about \(Int(s.rounded()))°F (model)"
            // No precipitation in the model, but the radar saw some: only sure it was rain well above freezing.
            return GroundInfo(state: m.state, rainShare: m.rainShare ?? (s >= 45 ? 1 : nil), why: m.melted >= 1 ? t + ", snow melting" : t)
        }
        let station = obs.filter { $0.isFresh(now) && ($0.airF != nil || $0.surfaceF != nil) }.map { ($0, Geo.distanceMiles($0.point, p)) }.min { $0.1 < $1.1 }
        if let (o, d) = station, d <= 45 {
            if let a = o.airF, a <= 25, (o.surfaceF ?? a) <= 30 { return GroundInfo(state: .frozen, rainShare: 0, why: "\(Int(a.rounded()))°F at \(o.name)") }
            if let a = o.airF, a >= 55, !cold(now) { return GroundInfo(state: .soft, rainShare: 1, why: "\(Int(a.rounded()))°F at \(o.name)") }
        }
        return summer(now) ? GroundInfo(state: .soft, rainShare: 1, why: "time of year") : GroundInfo(state: .unknown, rainShare: nil, why: "ground temperature not known")
    }

    static func month(_ d: Date) -> Int { Calendar(identifier: .gregorian).component(.month, from: d) }
    /// The ground can be frozen under warm air.
    static func cold(_ d: Date) -> Bool { [11, 12, 1, 2, 3, 4].contains(month(d)) }
    static func summer(_ d: Date) -> Bool { (6...9).contains(month(d)) }
}
