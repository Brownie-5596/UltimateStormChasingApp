import Foundation
import StormRadioCore

/// One current surface observation (ASOS, RWIS…) from IEM.
public struct SurfaceOb: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(network):\(station)" }
    public var station: String
    public var name: String
    public var network: String
    public var point: GeoPoint
    public var time: Date
    public var tempF: Double?
    public var dewF: Double?
    public var windKnots: Double?
    public var gustKnots: Double?
    public var windDirection: Double?
    public var visibilityMiles: Double?
    public var pressureMb: Double?
    public var weather: String?

    public var isRWIS: Bool { network.hasSuffix("_RWIS") }
    public var windMph: Double? { windKnots.map { $0 * Geo.mphPerKnot } }
    public var gustMph: Double? { gustKnots.map { $0 * Geo.mphPerKnot } }
    public var wind: WindVector? {
        guard let d = windDirection, let s = windKnots else { return nil }
        return WindVector(fromDirection: d, speed: s)
    }
}

public enum SurfaceObs {
    /// All current obs in an NWS office's area (`wfo=FGF`), every network; we keep ASOS/AWOS and RWIS.
    public static func currentsURL(wfo: String) -> URL {
        URL(string: "https://mesonet.agron.iastate.edu/api/1/currents.json?wfo=\(wfo.uppercased())")!
    }

    public static func currentsURL(network: String) -> URL {
        URL(string: "https://mesonet.agron.iastate.edu/api/1/currents.json?network=\(network)")!
    }

    /// Networks worth showing: airports (ASOS/AWOS) and road sensors (RWIS).
    public static func wanted(_ network: String) -> Bool {
        network.hasSuffix("_ASOS") || network.hasSuffix("_RWIS") || network == "AWOS"
    }

    public static func parseCurrents(_ data: Data, maxAgeMinutes: Double = 120, now: Date = Date()) throws -> [SurfaceOb] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["data"] as? [[String: Any]] else { throw DashboardParseError.format("surface") }
        return rows.compactMap { r in
            guard let station = r["station"] as? String, let network = r["network"] as? String, wanted(network),
                  let lat = num(r["lat"]), let lon = num(r["lon"]),
                  let t = (r["utc_valid"] as? String).flatMap(DashboardDates.iso),
                  now.timeIntervalSince(t) <= maxAgeMinutes * 60 else { return nil }
            let wx = (r["wxcodes"] as? [String])?.joined(separator: " ") ?? (r["wxcodes"] as? String)
            return SurfaceOb(station: station, name: (r["name"] as? String) ?? station, network: network,
                             point: GeoPoint(lat: lat, lon: lon), time: t, tempF: num(r["tmpf"]), dewF: num(r["dwpf"]),
                             windKnots: num(r["sknt"]), gustKnots: num(r["gust"]), windDirection: num(r["drct"]),
                             visibilityMiles: num(r["vsby"]), pressureMb: num(r["mslp"]),
                             weather: (wx?.isEmpty ?? true) ? nil : wx)
        }
    }

    /// Older than this next to its neighbors (or the clock), a station has stopped reporting.
    public static let freshSeconds: TimeInterval = 90 * 60

    public static func isOld(_ o: SurfaceOb, now: Date = Date()) -> Bool { now.timeIntervalSince(o.time) > freshSeconds }

    /// "0.25", "0.5", "3": visibility with the quarter miles kept.
    public static func visibilityText(_ v: Double) -> String { v < 3 ? StormReport.number(v) : String(format: "%.0f", v) }

    /// Nearest obs with a temperature, closest first. Airports are preferred over road sensors at similar distance.
    /// Stations that stopped reporting while the others went on come after every working one.
    public static func nearest(_ obs: [SurfaceOb], to p: GeoPoint, count: Int = 5, now: Date = Date()) -> [(ob: SurfaceOb, miles: Double)] {
        let cutoff = cutoff(obs, now: now)
        func rank(_ x: (SurfaceOb, Double)) -> Double { x.1 + (x.0.isRWIS ? 10 : 0) + (x.0.time < cutoff ? 100_000 : 0) }
        return obs.filter { $0.tempF != nil }
            .map { ($0, Geo.distanceMiles(p, $0.point)) }
            .sorted { rank($0) < rank($1) }
            .prefix(count).map { ($0.0, $0.1) }
    }

    /// Never later than 90 minutes before `now`, so one station with a fast clock can't make the others look old.
    private static func cutoff(_ obs: [SurfaceOb], now: Date) -> Date {
        obs.map(\.time).max().map { min($0, now).addingTimeInterval(-freshSeconds) } ?? .distantPast
    }

    /// Obs within `miles` with visibility at or below `miles` (blizzard / fog hunting in winter mode).
    public static func lowVisibility(_ obs: [SurfaceOb], near p: GeoPoint, within miles: Double, below vis: Double = 1, now: Date = Date())
        -> [(ob: SurfaceOb, miles: Double)] {
        let cutoff = cutoff(obs, now: now)
        return obs.compactMap { o in
            guard let v = o.visibilityMiles, v <= vis, o.time >= cutoff else { return nil }
            let d = Geo.distanceMiles(p, o.point)
            return d <= miles ? (o, d) : nil
        }.sorted { ($0.ob.visibilityMiles ?? 9) < ($1.ob.visibilityMiles ?? 9) }
    }
}

/// One point of an ASOS time series.
public struct ObsPoint: Codable, Hashable, Sendable {
    public var time: Date
    public var tempF: Double?
    public var dewF: Double?
    public var windKnots: Double?
    public var gustKnots: Double?
    public var windDirection: Double?
    public var visibilityMiles: Double?
}

public enum ASOSSeries {
    /// Routine and special reports for the last `hours` hours (IEM `asos.py`, CSV).
    public static func url(station: String, hours: Int = 12, now: Date = Date()) -> URL {
        let start = now.addingTimeInterval(-Double(hours) * 3600)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let a = cal.dateComponents([.year, .month, .day, .hour], from: start)
        let b = cal.dateComponents([.year, .month, .day, .hour], from: now.addingTimeInterval(3600))
        var c = URLComponents(string: "https://mesonet.agron.iastate.edu/cgi-bin/request/asos.py")!
        var q = [URLQueryItem(name: "station", value: station)]
        for d in ["tmpf", "dwpf", "sknt", "gust", "drct", "vsby"] { q.append(URLQueryItem(name: "data", value: d)) }
        q += [
            URLQueryItem(name: "year1", value: "\(a.year!)"), URLQueryItem(name: "month1", value: "\(a.month!)"),
            URLQueryItem(name: "day1", value: "\(a.day!)"), URLQueryItem(name: "hour1", value: "\(a.hour!)"),
            URLQueryItem(name: "year2", value: "\(b.year!)"), URLQueryItem(name: "month2", value: "\(b.month!)"),
            URLQueryItem(name: "day2", value: "\(b.day!)"), URLQueryItem(name: "hour2", value: "\(b.hour!)"),
            URLQueryItem(name: "tz", value: "Etc/UTC"), URLQueryItem(name: "format", value: "onlycomma"),
            URLQueryItem(name: "latlon", value: "no"), URLQueryItem(name: "missing", value: "M"),
            URLQueryItem(name: "report_type", value: "3"), URLQueryItem(name: "report_type", value: "4"),
        ]
        c.queryItems = q
        return c.url!
    }

    /// `station,valid,tmpf,dwpf,sknt,gust,drct,vsby` (any column order), oldest first.
    public static func parse(_ data: Data) throws -> [ObsPoint] {
        guard let text = String(data: data, encoding: .utf8) else { throw DashboardParseError.format("station history") }
        var lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        guard !lines.isEmpty else { throw DashboardParseError.empty("station history") }
        let header = lines.removeFirst().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let iv = header.firstIndex(of: "valid") else {
            throw DashboardParseError.server(text.prefix(120).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        func col(_ name: String, _ f: [String]) -> Double? {
            guard let i = header.firstIndex(of: name), i < f.count else { return nil }
            return num(f[i])
        }
        let pts: [ObsPoint] = lines.compactMap { line in
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard iv < f.count, let t = DashboardDates.utc(f[iv], format: "yyyy-MM-dd HH:mm") else { return nil }
            return ObsPoint(time: t, tempF: col("tmpf", f), dewF: col("dwpf", f), windKnots: col("sknt", f),
                            gustKnots: col("gust", f), windDirection: col("drct", f), visibilityMiles: col("vsby", f))
        }
        return pts.sorted { $0.time < $1.time }
    }

    /// Change over the last `hours` (e.g. 3-hour dewpoint trend); nil when there aren't two points.
    public static func trend(_ pts: [ObsPoint], hours: Double, value: (ObsPoint) -> Double?) -> Double? {
        guard let last = pts.last(where: { value($0) != nil }), let now = value(last) else { return nil }
        let target = last.time.addingTimeInterval(-hours * 3600)
        guard let past = pts.filter({ value($0) != nil && $0.time <= target.addingTimeInterval(20 * 60) }).last,
              past.time < last.time, let then = value(past) else { return nil }
        return now - then
    }
}
