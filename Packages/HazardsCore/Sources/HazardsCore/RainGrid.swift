import Foundation
import StormRadioCore
import MapCore

/// A box of evenly spaced samples around you. Rows go north to south, columns west to east.
public struct GridBox: Codable, Hashable, Sendable {
    public var west: Double
    public var north: Double
    public var step: Double
    public var cols: Int
    public var rows: Int

    /// Centered near `p` (moved in steps, so a short drive asks for the same box again).
    public init(around p: GeoPoint, lonDegrees: Double, latDegrees: Double, step: Double) {
        self.step = step
        cols = Int((lonDegrees / step).rounded())
        rows = Int((latDegrees / step).rounded())
        west = (((p.lon * 5).rounded() / 5 - lonDegrees / 2) * 1000).rounded() / 1000
        north = (((p.lat * 5).rounded() / 5 + latDegrees / 2) * 1000).rounded() / 1000
    }

    public var east: Double { west + Double(cols) * step }
    public var south: Double { north - Double(rows) * step }
    var bbox: String { [west, south, east, north].map { String(format: "%.4f", $0) }.joined(separator: ",") }

    public func index(_ p: GeoPoint) -> Int? {
        let c = Int(floor((p.lon - west) / step)), r = Int(floor((north - p.lat) / step))
        return c >= 0 && c < cols && r >= 0 && r < rows ? r * cols + c : nil
    }

    public func center(_ i: Int) -> GeoPoint { GeoPoint(lat: north - (Double(i / cols) + 0.5) * step, lon: west + (Double(i % cols) + 0.5) * step) }

    public var outline: [GeoPoint] {
        [GeoPoint(lat: north, lon: west), GeoPoint(lat: north, lon: east), GeoPoint(lat: south, lon: east), GeoPoint(lat: south, lon: west), GeoPoint(lat: north, lon: west)]
    }

    /// Cells within `miles` of a spot.
    func cells(near p: GeoPoint, miles: Double) -> [Int] {
        let dy = miles / 69, dx = dy / max(0.2, cos(p.lat * .pi / 180))
        let r0 = Int(floor((north - p.lat - dy) / step)), r1 = Int(floor((north - p.lat + dy) / step))
        let c0 = Int(floor((p.lon - dx - west) / step)), c1 = Int(floor((p.lon + dx - west) / step))
        guard r1 >= 0, r0 < rows, c1 >= 0, c0 < cols else { return [] }
        var out: [Int] = []
        for r in max(0, r0)...min(rows - 1, r1) { for c in max(0, c0)...min(cols - 1, c1) {
            let i = r * cols + c
            if Geo.distanceMiles(center(i), p) <= miles + step * 35 { out.append(i) }
        } }
        return out
    }

    /// Rectangles covering the cells where `value` gives the same non-nil answer (side by side cells are joined).
    func runs<T: Equatable>(_ value: (Int) -> T?) -> [(value: T, ring: [GeoPoint])] {
        var out: [(T, [GeoPoint])] = []
        for r in 0..<rows {
            var c = 0
            while c < cols {
                guard let v = value(r * cols + c) else { c += 1; continue }
                var e = c + 1
                while e < cols, value(r * cols + e) == v { e += 1 }
                let n = north - Double(r) * step, s = n - step, w = west + Double(c) * step, x = west + Double(e) * step
                out.append((v, [GeoPoint(lat: n, lon: w), GeoPoint(lat: n, lon: x), GeoPoint(lat: s, lon: x), GeoPoint(lat: s, lon: w)]))
                c = e
            }
        }
        return out
    }
}

/// Rain (and melted snow) the radars measured around you over the past days, from NOAA's radar rainfall service.
public struct RainGrid: Codable, Hashable, Sendable {
    public static let hours = [1, 24, 48, 72]
    public var box: GridBox
    /// The end of the period.
    public var validAt: Date
    /// Inches, by hours. nil: no radar data there.
    public var inches: [Int: [Float?]]

    public init(box: GridBox, validAt: Date, inches: [Int: [Float?]]) { self.box = box; self.validAt = validAt; self.inches = inches }

    /// Published hourly, a few minutes after the hour. After 3 hours it may have rained again.
    public func isCurrent(_ now: Date) -> Bool { now.timeIntervalSince(validAt) < 3 * 3600 }
    /// Still worth something: rain that fell is still in the ground.
    public func isUsable(_ now: Date) -> Bool { now.timeIntervalSince(validAt) < 12 * 3600 }

    public func at(_ p: GeoPoint, hours: Int) -> Double? { box.index(p).flatMap { cell($0, hours: hours) } }
    func cell(_ i: Int, hours: Int) -> Double? {
        guard let a = inches[hours], a.indices.contains(i) else { return nil }
        return a[i].map(Double.init)
    }

    /// The most within `miles`: nil unless every sample there has data, since the missing one could be the wet one.
    public func most(near p: GeoPoint, miles: Double, hours: Int) -> (inches: Double, complete: Bool)? {
        let c = box.cells(near: p, miles: miles)
        let v = c.compactMap { cell($0, hours: hours) }
        guard let m = v.max(), box.index(p) != nil else { return nil }
        return (m, v.count == c.count)
    }
}

/// The two NOAA image services read as plain numbers (no picture decoding).
public enum GridFeed {
    static let rain = "https://mapservices.weather.noaa.gov/raster/rest/services/obs/mrms_qpe/ImageServer"
    static let radar = "https://mapservices.weather.noaa.gov/eventdriven/rest/services/radar/radar_base_reflectivity_time/ImageServer"

    static func url(_ base: String, _ path: String, _ q: [(String, String)]) -> URL {
        var c = URLComponents(string: base + path)!
        c.queryItems = q.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c.url!
    }

    static func image(_ base: String, _ id: Int, _ box: GridBox) -> URL {
        url(base, "/exportImage", [("bbox", box.bbox), ("bboxSR", "4326"), ("imageSR", "4326"), ("size", "\(box.cols),\(box.rows)"), ("format", "bsq"),
                                   ("interpolation", "RSP_NearestNeighbor"), ("mosaicRule", "{\"mosaicMethod\":\"esriMosaicLockRaster\",\"lockRasterIds\":[\(id)]}"), ("f", "image")])
    }

    // MARK: Rain

    static let rainList = url(rain, "/query", [("where", "name LIKE 'conus_QPE_%'"), ("outFields", "objectid,name,idp_validendtime"), ("returnGeometry", "false"), ("f", "json")])

    /// Which picture has which period. They get new numbers every hour, and are replaced one at a time over 20 minutes or
    /// so: until then some end an hour earlier. The oldest end time counts for all.
    static func rainPictures(_ data: Data) throws -> (validAt: Date, ids: [Int: Int]) {
        var newest: [Int: (end: Date, id: Int)] = [:]
        for f in try J.features(data, "The rainfall list") {
            guard let a = f["attributes"] as? [String: Any], let name = J.text(a["name"]), let id = J.num(a["objectid"]), let end = J.millis(a["idp_validendtime"]),
                  name.hasPrefix("conus_QPE_"), let h = Int(name.dropFirst(10).prefix(2)), RainGrid.hours.contains(h) else { continue }
            if newest[h].map({ $0.end < end }) ?? true { newest[h] = (end, Int(id)) }
        }
        guard newest.count == RainGrid.hours.count, let oldest = newest.values.map(\.end).min() else { throw HazardFeedError.empty("The rainfall list") }
        return (oldest, newest.mapValues(\.id))
    }

    /// Little-endian 32-bit numbers, then one bit per cell saying whether there's data. The service's description says
    /// inches, but the numbers are millimeters (checked against airport gauges, docs/decisions/2A.md).
    static func rainInches(_ data: Data, count: Int) throws -> [Float?] {
        guard data.count >= count * 4 else { throw HazardFeedError.notTheFeed("The rainfall map") }
        let b = [UInt8](data)
        let hasMask = b.count >= count * 4 + (count + 7) / 8
        return try (0..<count).map { i in
            if hasMask, b[count * 4 + i / 8] >> (7 - UInt8(i % 8)) & 1 == 0 { return nil }
            let v = Float(bitPattern: UInt32(b[i * 4]) | UInt32(b[i * 4 + 1]) << 8 | UInt32(b[i * 4 + 2]) << 16 | UInt32(b[i * 4 + 3]) << 24)
            guard v.isFinite, v >= 0 else { return nil }
            // More than any rain on record: these aren't millimeters.
            guard v < 2000 else { throw HazardFeedError.notTheFeed("The rainfall map") }
            return v / 25.4
        }
    }

    public static func loadRain(_ box: GridBox, http: HazardFetching) async throws -> RainGrid {
        let list = try rainPictures(try await http.fetch(rainList).data)
        var out: [Int: [Float?]] = [:]
        for h in RainGrid.hours { out[h] = try rainInches(try await http.fetch(image(rain, list.ids[h]!, box)).data, count: box.cols * box.rows) }
        // One without any data was probably replaced between the list and the download.
        guard out.values.allSatisfy({ $0.contains { $0 != nil } }) else { throw HazardFeedError.empty("The rainfall map") }
        return RainGrid(box: box, validAt: list.validAt, inches: out)
    }

    // MARK: Radar

    static let radarList = url(radar, "/query", [("where", "name LIKE 'CONUS%'"), ("outFields", "objectid,name,idp_validtime"), ("returnGeometry", "false"),
                                                 ("orderByFields", "idp_validtime DESC"), ("resultRecordCount", "1"), ("f", "json")])

    public static func loadRadar(_ box: GridBox, http: HazardFetching) async throws -> RadarGrid {
        guard let a = try J.features(try await http.fetch(radarList).data, "The radar list").first?["attributes"] as? [String: Any], let id = J.num(a["objectid"]),
              let at = J.millis(a["idp_validtime"]) else { throw HazardFeedError.empty("The radar list") }
        return RadarGrid(box: box, at: at, dbz: try RadarColors.dbz(try await http.fetch(image(radar, Int(id), box)).data, count: box.cols * box.rows))
    }
}

/// Radar around you, only as finely as heavy rain needs.
public struct RadarGrid: Hashable, Sendable {
    public var box: GridBox
    public var at: Date
    /// 0: nothing there, or weaker than 40 dBZ.
    public var dbz: [Float]

    public init(box: GridBox, at: Date, dbz: [Float]) { self.box = box; self.at = at; self.dbz = dbz }

    public func isFresh(_ now: Date) -> Bool { now.timeIntervalSince(at) < 15 * 60 }

    public func rate(at p: GeoPoint) -> Double { box.index(p).map { RadarColors.inchesPerHour(Double(dbz[$0])) } ?? 0 }
}

public enum RadarColors {
    /// The radar service only sends its colors. Yellow starts at 40 dBZ and goes to orange, then red at 50, and pink or
    /// purple above 60 (worked out by comparing it with Iowa State's radar numbers, docs/decisions/2A.md). Weaker rain
    /// doesn't matter here and is 0.
    static func dbz(red r: Int, green g: Int, blue b: Int) -> Float {
        if r >= 250, b < 40 { return g >= 177 ? 40 + Float(max(0, 226 - g)) / 49 * 5 : 45 + Float(177 - g) / 177 * 5 }
        if r >= 120, g < 40, b < 40 { return 50 + Float(255 - r) / 7.7 * 0.5 }
        if r >= 120, b >= 100, g < min(r, b) - 25 { return 60 }
        return 0
    }

    /// Four bytes planes (red, green, blue, see-through), each `count` long.
    static func dbz(_ data: Data, count: Int) throws -> [Float] {
        guard data.count >= count * 4 else { throw HazardFeedError.notTheFeed("The radar map") }
        let d = [UInt8](data)
        return (0..<count).map { d[$0 + count * 3] == 0 ? 0 : dbz(red: Int(d[$0]), green: Int(d[$0 + count]), blue: Int(d[$0 + count * 2])) }
    }

    /// The usual rain formula (Z = 300 R^1.4), capped at 53 dBZ because above that it's mostly hail.
    public static func inchesPerHour(_ dbz: Double) -> Double {
        guard dbz >= 40 else { return 0 }
        return pow(pow(10, min(53, dbz) / 10) / 300, 1 / 1.4) / 25.4
    }
}
