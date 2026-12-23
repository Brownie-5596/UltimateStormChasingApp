import Foundation
import StormRadioCore
import MapCore

/// A river gauge at action stage or higher, or one that can't be trusted right now.
public struct RiverGauge: Codable, Hashable, Sendable, Identifiable {
    public enum Stage: String, Codable, Sendable, CaseIterable {
        case action, minor, moderate, major
        public var label: String {
            switch self {
            case .action: return "Near flood stage"
            case .minor: return "Minor flooding"
            case .moderate: return "Moderate flooding"
            case .major: return "Major flooding"
            }
        }
        public var color: String { ["#FFCC00", "#FF9500", "#FF3B30", "#AF52DE"][Self.allCases.firstIndex(of: self)!] }
    }

    public var id: String
    public var river: String
    public var place: String
    public var point: GeoPoint
    public var stage: Stage
    public var time: Date
    public var observed: String
    public var floodStage: String?

    /// Ice and stuck sensors make old readings worthless.
    public func isFresh(_ now: Date) -> Bool { now.timeIntervalSince(time) < 6 * 3600 }
}

/// A stream the National Water Model expects to flood within 18 hours.
public struct RisingStream: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var line: [GeoPoint]
    public var starts: Date
    public var ends: Date?
}

public enum FloodFeeds {
    public static let gaugeMiles = 120.0

    static func box(_ p: GeoPoint, miles: Double) -> String {
        let dy = miles / 69, dx = dy / max(0.2, cos(p.lat * .pi / 180))
        return [(p.lon - dx), (p.lat - dy), (p.lon + dx), (p.lat + dy)].map { String(format: "%.1f", $0) }.joined(separator: ",")
    }

    public static func gaugesURL(around p: GeoPoint) -> URL {
        GridFeed.url("https://mapservices.weather.noaa.gov/eventdriven/rest/services/water/riv_gauges/MapServer/0", "/query", [
            ("where", "1=1"), ("geometry", box(p, miles: gaugeMiles)), ("geometryType", "esriGeometryEnvelope"), ("inSR", "4326"),
            ("outFields", "gaugelid,status,location,waterbody,state,obstime,flood,observed,units"), ("outSR", "4326"), ("f", "geojson")])
    }

    /// Only the ones at action stage or higher. There are always some gauges, so an empty list is a broken answer.
    public static func gauges(_ data: Data) throws -> [RiverGauge] {
        let all = try J.features(data, "The river gauges")
        guard !all.isEmpty else { throw HazardFeedError.empty("The river gauge list") }
        return all.compactMap { f in
            guard let a = f["properties"] as? [String: Any], let stage = J.text(a["status"]).flatMap(RiverGauge.Stage.init), let id = J.text(a["gaugelid"]),
                  let p = J.geometry(f["geometry"]).point, let t = time(a["obstime"]) else { return nil }
            // Devils Lake's "flood stage" is 0.1 feet, a placeholder that makes it "major" all year.
            if let f = J.num(a["flood"]), f < 1 { return nil }
            let unit = J.text(a["units"]) ?? "ft"
            return RiverGauge(id: id, river: J.text(a["waterbody"]) ?? "River", place: J.text(a["location"]) ?? "", point: p, stage: stage, time: t,
                              observed: "\(J.text(a["observed"]) ?? "?") \(unit)", floodStage: J.num(a["flood"]).flatMap { $0 > 0 ? "\(J.text(a["flood"])!) \(unit)" : nil })
        }
    }

    static func risingURL(around p: GeoPoint, miles: Double) -> URL {
        GridFeed.url("https://maps.water.noaa.gov/server/rest/services/nwm/srf_18hr_rapid_onset_flooding/MapServer/0", "/query", [
            ("where", "1=1"), ("geometry", box(p, miles: miles)), ("geometryType", "esriGeometryEnvelope"), ("inSR", "4326"),
            ("outFields", "feature_id,name,reference_time,flood_start_time,flood_end_time"), ("maxAllowableOffset", "0.0005"), ("outSR", "4326"), ("f", "geojson")])
    }

    /// The server sends 2,000 streams at most, which a wet day can fill, so a full answer is asked again for a smaller
    /// area. Still full: an error, because the missing ones could be the ones near you.
    public static func loadRising(around p: GeoPoint, http: HazardFetching) async throws -> (list: [RisingStream], miles: Double) {
        for miles in [45.0, 20, 10] {
            let data = try await http.fetch(risingURL(around: p, miles: miles)).data
            if !isCut(data) { return (try rising(data), miles) }
        }
        throw HazardFeedError.notTheFeed("The stream flood forecast")
    }

    static func isCut(_ data: Data) -> Bool {
        guard let o = try? J.object(data, "") else { return false }
        let flag = o["exceededTransferLimit"] ?? (o["properties"] as? [String: Any])?["exceededTransferLimit"]
        return (flag as? NSNumber)?.boolValue ?? false || ((o["features"] as? [Any])?.count ?? 0) >= 2000
    }

    /// Usually empty, which is a normal answer here.
    public static func rising(_ data: Data) throws -> [RisingStream] {
        try J.features(data, "The stream flood forecast").compactMap { f in
            guard let a = f["properties"] as? [String: Any], let id = J.text(a["feature_id"]), let s = time(a["flood_start_time"]) else { return nil }
            let lines = J.geometry(f["geometry"]).lines
            guard let l = lines.first else { return nil }
            return RisingStream(id: id, name: J.text(a["name"]) ?? "A stream", line: lines.count == 1 ? l : lines.flatMap { $0 }, starts: s, ends: time(a["flood_end_time"]))
        }
    }

    /// "2026-12-23 02:15:00", UTC.
    static func time(_ v: Any?) -> Date? {
        guard let s = J.text(v), s.count >= 19 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: String(s.prefix(19)))
    }
}

/// Could a crossing be under water? Always an estimate.
public struct WaterCall: Hashable, Sendable {
    public enum Level: Int, Sendable { case none, possible, likely }
    public var level: Level
    /// Rain or ground data is missing or old, so "none" would be a guess.
    public var unsure: Bool
    public var reasons: [String]

    public var title: String {
        switch level {
        case .likely: return "Could well be under water"
        case .possible: return "Could be under water"
        case .none: return unsure ? "Water not checked here" : "No heavy rain nearby"
        }
    }

    /// A gauge this close is most likely about the same water. Farther, up to `gaugeFar`, it only raises doubt.
    static let gaugeNear = 3.0, gaugeFar = 8.0

    /// `floodedMark`: hours since you marked it flooded. `floodsChecked`: gauges and stream forecasts cover this spot.
    public static func assess(_ c: LowCrossing, rain: RainGrid?, ground: GroundInfo, gauges: [RiverGauge], rising: [RisingStream], floodedMark: Double? = nil, floodsChecked: Bool = true, now: Date) -> WaterCall {
        var level = Level.none, reasons: [String] = [], unsure = false
        func raise(_ l: Level) { if l.rawValue > level.rawValue { level = l } }
        if let h = floodedMark {
            if h <= 48 { raise(.likely); reasons.append("You marked it flooded \(HazardWords.ago(h * 3600))") } else { reasons.append("You've marked it flooded before") }
        }
        if let s = rising.first(where: { $0.starts <= now.addingTimeInterval(3 * 3600) && ($0.ends ?? .distantFuture) >= now && LineTools.distance(from: c.point, to: [$0.line]) <= 0.6 }) {
            raise(.likely)
            reasons.append("\(s.name) is forecast to flood")
        }
        if let g = gauges.filter({ $0.isFresh(now) }).map({ ($0, Geo.distanceMiles($0.point, c.point)) }).filter({ $0.1 <= gaugeFar }).min(by: { $0.1 < $1.1 }) {
            // Ice at a gauge pushes the reading up without any flood.
            let ice = GroundInfo.cold(now) && (ground.state != .soft || (ground.airF ?? 99) <= 32)
            raise(g.0.stage == .action || g.1 > gaugeNear || ice ? .possible : .likely)
            if ice, level != .likely { unsure = true }
            reasons.append("\(g.0.river) gauge \(g.1 < 1 ? "nearby" : "\(Int(g.1.rounded())) miles away"): \(g.0.stage.label.lowercased())" + (ice ? " (could be ice, not water)" : ""))
        }
        if !floodsChecked { unsure = true; reasons.append("River gauges and flood forecasts not checked here") }
        // The rain that matters fell upstream. Which way that is isn't known here, so the most within 10 miles counts.
        if let r = rain, r.isUsable(now), let day = r.most(near: c.point, miles: 10, hours: 24), let hour = r.most(near: c.point, miles: 10, hours: 1) {
            let share = ground.rainShare
            let wet = day.inches * (share ?? 1), burst = hour.inches * (share ?? 1)
            let limit = c.ford || floodedMark != nil ? 0.5 : 1.0
            if share == nil, day.inches >= limit { unsure = true; raise(.possible) }
            else if wet >= limit * 2 || burst >= limit { raise(.likely) }
            else if wet >= limit { raise(.possible) }
            if !ground.sure, day.inches >= limit { unsure = true }
            if day.inches >= 0.1 { reasons.append(String(format: "Up to %.1f inches within 10 miles in 24 hours", day.inches) + ((share ?? 1) < 0.7 ? " (some or all of it snow)" : "")) }
            if !day.complete || !hour.complete { unsure = true; reasons.append("Part of the rain data nearby is missing") }
            if !r.isCurrent(now) { unsure = true; reasons.append("Rain checked \(HazardWords.ago(now.timeIntervalSince(r.validAt)))") }
        } else {
            unsure = true
            reasons.append("Rain not known here")
        }
        return WaterCall(level: level, unsure: unsure, reasons: reasons)
    }
}
