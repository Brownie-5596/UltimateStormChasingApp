import Foundation
import StormRadioCore

/// Is the ground frozen, thawing or soft? Rain only makes mud when it isn't frozen, and snow isn't rain.
/// `crust`: frozen on top, but softer below or not known, so the truck may break through.
public enum GroundState: String, Codable, Sendable { case frozen, crust, thawing, soft, unknown }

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
    /// The same for the five days before those.
    public var olderShare: Double? = nil
    /// The colder of about 7 and 21 inches down. nil: not known.
    public var deepF: Double? = nil

    public var state: GroundState {
        guard let s = surfaceF else { return .unknown }
        // A cold night freezes the top. Only frozen at 2 inches too carries a truck.
        if s <= 32 { return belowF.map { $0 <= 32 } ?? false ? .frozen : .crust }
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
            ("hourly", "temperature_2m,rain,showers,snowfall,snow_depth,soil_temperature_0cm,soil_temperature_6cm,soil_temperature_18cm,soil_temperature_54cm"),
            ("past_days", "8"), ("forecast_days", "1"), ("temperature_unit", "fahrenheit"), ("precipitation_unit", "inch"), ("timeformat", "unixtime"), ("timezone", "GMT")])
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
            // Depth comes in feet with inches, or in meters.
            let perUnit = (units["snow_depth"] as? String) == "ft" ? 12.0 : 39.37
            let depth = column("snow_depth").map { $0.map { $0 * perUnit } }
            let air = column("temperature_2m")
            var melted = 0.0
            for k in max(1, i - 47)...max(1, i) where k <= i {
                if let a = depth[k - 1], let b = depth[k], b < a, let t = air[k], t > 33 { melted += a - b }
            }
            // Snowfall is a depth: about 7 inches of it to 1 inch of water, in this model.
            func share(_ r: ClosedRange<Int>) -> Double? {
                func sum(_ k: String) -> Double { column(k)[r].reduce(0) { $0 + max(0, $1 ?? 0) } }
                let rain = sum("rain") + sum("showers"), snow = sum("snowfall") / 7
                return rain + snow < 0.03 ? nil : rain / (rain + snow)
            }
            return GroundPoint(point: GeoPoint(lat: lat, lon: lon), time: at, surfaceF: column("soil_temperature_0cm")[i], belowF: column("soil_temperature_6cm")[i],
                               snowDepthInches: depth[i], melted: melted, rainShare: share(max(0, i - 71)...i),
                               olderShare: i >= 72 ? share(max(0, i - 191)...(i - 72)) : nil,
                               deepF: [column("soil_temperature_18cm")[i], column("soil_temperature_54cm")[i]].compactMap { $0 }.min())
        }
        guard !out.isEmpty else { throw HazardFeedError.empty("The ground temperature model") }
        return out
    }
}

/// What's known about the ground at one spot.
public struct GroundInfo: Hashable, Sendable {
    public var state: GroundState
    /// Share of the last three days' precipitation that was rain. nil: not known.
    public var rainShare: Double?
    /// The same for the days before. nil: not known.
    public var olderShare: Double?
    public var why: String
    /// False when part of it is a guess, so "not muddy" would be too.
    public var sure: Bool
    /// Thawed on top, but frozen farther down: water can't drain.
    public var frostBelow: Bool
    public var airF: Double?

    public init(state: GroundState, rainShare: Double?, why: String, olderShare: Double? = nil, sure: Bool? = nil, frostBelow: Bool = false, airF: Double? = nil) {
        self.state = state; self.rainShare = rainShare; self.why = why; self.olderShare = olderShare; self.sure = sure ?? (state != .unknown); self.frostBelow = frostBelow; self.airF = airF
    }

    /// A ground reading older than this can't say "frozen" anymore.
    static let frozenHours = 3.0

    /// The model if it's recent, else a careful guess from the nearest fresh weather station, else the season.
    public static func at(_ p: GeoPoint, model: [GroundPoint], obs: [RoadOb], now: Date) -> GroundInfo {
        let station = obs.filter { $0.isFresh(now) && $0.airF != nil }.map { ($0, Geo.distanceMiles($0.point, p)) }.filter { $0.1 <= 45 }.min { $0.1 < $1.1 }?.0
        let air = station?.airF, summer = summer(now)
        let near = model.filter { now.timeIntervalSince($0.time) < 6 * 3600 }.map { ($0, Geo.distanceMiles($0.point, p)) }.min { $0.1 < $1.1 }
        if let (m, d) = near, d <= 60, m.state != .unknown, let s = m.surfaceF {
            func f(_ v: Double) -> String { "\(Int(v.rounded()))°F" }
            var why = "ground surface about \(f(s)) (model)", state = m.state, sure = true
            let age = now.timeIntervalSince(m.time)
            if state == .frozen || state == .crust {
                if let b = m.belowF { why += ", \(f(b)) at 2 inches" } else { why += ", not known at 2 inches"; sure = false }
                if state == .frozen, age >= frozenHours * 3600 { state = .crust; sure = false; why += ", but that's from \(HazardWords.ago(age))" }
                if let a = air, a > 34, let n = station?.name { state = .crust; sure = false; why += ", but it's \(f(a)) at \(n)" }
            } else {
                if m.melted >= 1 { why += ", snow melting" }
                // Spring thaw: soaked ground over frost that hasn't gone yet, with or without rain.
                if state == .soft, thawSeason(now), m.deepF.map({ $0 <= 36 }) ?? true {
                    sure = false
                    why += m.deepF == nil ? ", spring thaw not checked farther down" : ", just thawed farther down"
                }
            }
            // No precipitation in the model, but the radar saw some: only sure it was rain well above freezing.
            return GroundInfo(state: state, rainShare: m.rainShare ?? (s >= 45 ? 1 : nil), why: why, olderShare: m.olderShare ?? (summer ? 1 : nil), sure: sure,
                              frostBelow: state != .frozen && (m.deepF ?? 99) <= 32.5, airF: air)
        }
        if let o = station, let a = air {
            let t = "\(Int(a.rounded()))°F at \(o.name)"
            // Cold air freezes the top. How deep isn't known from here.
            if a <= 25, (o.surfaceF ?? a) <= 30 { return GroundInfo(state: .crust, rainShare: 0, why: t + ", not known below the surface", sure: false, airF: a) }
            if a >= 55, !cold(now) { return GroundInfo(state: .soft, rainShare: 1, why: t, olderShare: 1, airF: a) }
        }
        return summer ? GroundInfo(state: .soft, rainShare: 1, why: "time of year", olderShare: 1, airF: air)
            : GroundInfo(state: .unknown, rainShare: nil, why: "ground temperature not known", sure: false, airF: air)
    }

    static func thawSeason(_ d: Date) -> Bool { (2...4).contains(month(d)) }
    static func month(_ d: Date) -> Int { Calendar(identifier: .gregorian).component(.month, from: d) }
    /// The ground can be frozen under warm air.
    static func cold(_ d: Date) -> Bool { [11, 12, 1, 2, 3, 4].contains(month(d)) }
    static func summer(_ d: Date) -> Bool { (6...9).contains(month(d)) }
}
