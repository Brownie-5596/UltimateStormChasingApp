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

/// The seven days up to a recent morning, only in steps (NOAA's river forecast centers, as a map picture).
public struct WeekRain: Codable, Hashable, Sendable {
    /// 6 AM Central on the last day.
    public var ends: Date
    public var fetched: Date
    /// Middle of each step, inches. nil: no data.
    public var inches: [Float?]
    public init(ends: Date, fetched: Date, inches: [Float?]) { self.ends = ends; self.fetched = fetched; self.inches = inches }
}

/// Rain (and melted snow) the radars measured around you over the past days, from NOAA's radar rainfall service.
public struct RainGrid: Codable, Hashable, Sendable {
    public static let hours = [1, 24, 48, 72]
    public var box: GridBox
    /// The end of the period.
    public var validAt: Date
    /// Inches, by hours. nil: no radar data there.
    public var inches: [Int: [Float?]]
    public var week: WeekRain?

    public init(box: GridBox, validAt: Date, inches: [Int: [Float?]], week: WeekRain? = nil) { self.box = box; self.validAt = validAt; self.inches = inches; self.week = week }

    /// About how much fell in the days before the last three. nil: not known.
    public func older(_ p: GeoPoint) -> Double? {
        guard let w = week, let i = box.index(p), w.inches.indices.contains(i), let total = w.inches[i], let d3 = cell(i, hours: 72), let d1 = cell(i, hours: 24) else { return nil }
        let gap = validAt.timeIntervalSince(w.ends)
        guard gap > -3600, gap < 60 * 3600 else { return nil }
        // Rain after the week's end isn't in it, so it can't be taken off.
        return max(0, Double(total) - (gap >= 24 * 3600 ? d3 - min(d1, d3) : d3))
    }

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

    /// The services answer from the coarse copies of their pictures, not from the middle of the cell asked for: rain came
    /// from about a mile to the northwest, radar from a third of a mile to the north. Asking this much farther (degrees)
    /// evens it out (checked against NOAA's original files, docs/decisions/2A.md 2A-13).
    static let rainShift = (east: 0.01, south: 0.0075), radarShift = (east: 0.0, south: 0.005)

    static func image(_ base: String, _ id: Int, _ box: GridBox) -> URL {
        var ask = box
        let shift = base == rain ? rainShift : radarShift
        ask.west += shift.east
        ask.north -= shift.south
        return url(base, "/exportImage", [("bbox", ask.bbox), ("bboxSR", "4326"), ("imageSR", "4326"), ("size", "\(box.cols),\(box.rows)"), ("format", "bsq"),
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

    // MARK: The week before

    static let weekBase = "https://mapservices.weather.noaa.gov/raster/rest/services/obs/rfc_qpe/MapServer"
    static let weekTime = url(weekBase, "/55/query", [("where", "name='nws_precip_last7days_conus'"), ("outFields", "name,idp_issueddate"), ("returnGeometry", "false"), ("f", "json")])
    static func weekImage(_ b: GridBox) -> URL {
        url(weekBase, "/export", [("bbox", b.bbox), ("bboxSR", "4326"), ("imageSR", "4326"), ("size", "\(b.cols),\(b.rows)"), ("format", "bmp"), ("transparent", "false"), ("layers", "show:56"), ("f", "image")])
    }

    /// The legend's colors and the middle of each step.
    static let weekColors: [(UInt32, Float)] = [(0xFDFDFD, 0), (0x14C8FA, 0.05), (0x3E87C7, 0.17), (0x001496, 0.37), (0x00FA15, 0.75), (0x00A110, 1.25), (0x00630A, 1.75), (0xFAFA00, 2.5),
                                                (0xFFD966, 3.5), (0xFA9600, 4.5), (0xFA0000, 5.5), (0xB00000, 7), (0x7D0000, 9), (0xFA00FA, 12.5), (0x7C4AE0, 17.5), (0xDBDBDB, 20)]

    /// A 32-bit picture without compression, top row first.
    static func weekInches(_ data: Data, _ box: GridBox) throws -> [Float?] {
        let b = [UInt8](data), n = box.cols * box.rows
        func int(_ i: Int) -> Int { Int(Int32(bitPattern: UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24)) }
        guard b.count >= 54, b[0] == 0x42, b[1] == 0x4D, int(18) == box.cols, abs(int(22)) == box.rows, b[28] == 32, int(10) >= 54, b.count >= int(10) + n * 4 else { throw HazardFeedError.notTheFeed("The week's rainfall map") }
        let start = int(10), up = int(22) > 0, table = Dictionary(uniqueKeysWithValues: weekColors)
        let out: [Float?] = (0..<n).map { i in
            let r = i / box.cols, o = start + ((up ? box.rows - 1 - r : r) * box.cols + i % box.cols) * 4
            return table[UInt32(b[o + 2]) << 16 | UInt32(b[o + 1]) << 8 | UInt32(b[o])]
        }
        // Other colors than the legend's: not this map.
        guard out.contains(where: { $0 != nil }) else { throw HazardFeedError.notTheFeed("The week's rainfall map") }
        return out
    }

    /// New once a day. Without it the rain of the last three days still works, and clay just never counts as clear.
    static func loadWeek(_ box: GridBox, http: HazardFetching, now: Date) async throws -> WeekRain {
        guard let a = try J.features(try await http.fetch(weekTime).data, "The week's rainfall").first?["attributes"] as? [String: Any], let end = J.millis(a["idp_issueddate"]) else {
            throw HazardFeedError.empty("The week's rainfall")
        }
        return WeekRain(ends: end, fetched: now, inches: try weekInches(try await http.fetch(weekImage(box)).data, box))
    }

    public static func loadRain(_ box: GridBox, http: HazardFetching, last: RainGrid? = nil, now: Date = Date()) async throws -> RainGrid {
        let list = try rainPictures(try await http.fetch(rainList).data)
        var out: [Int: [Float?]] = [:]
        for h in RainGrid.hours { out[h] = try rainInches(try await http.fetch(image(rain, list.ids[h]!, box)).data, count: box.cols * box.rows) }
        // One without any data was probably replaced between the list and the download.
        guard out.values.allSatisfy({ $0.contains { $0 != nil } }) else { throw HazardFeedError.empty("The rainfall map") }
        var week = last.flatMap { $0.box == box ? $0.week : nil }
        if week.map({ now.timeIntervalSince($0.fetched) > 6 * 3600 }) ?? true { week = (try? await loadWeek(box, http: http, now: now)) ?? week }
        return RainGrid(box: box, validAt: list.validAt, inches: out, week: week)
    }

    // MARK: Radar

    static let radarList = url(radar, "/query", [("where", "name LIKE 'CONUS%'"), ("outFields", "objectid,name,idp_validtime"), ("returnGeometry", "false"),
                                                 ("orderByFields", "idp_validtime DESC"), ("resultRecordCount", "1"), ("f", "json")])

    public static func loadRadar(_ box: GridBox, http: HazardFetching) async throws -> RadarGrid {
        guard let a = try J.features(try await http.fetch(radarList).data, "The radar list").first?["attributes"] as? [String: Any], let id = J.num(a["objectid"]),
              let at = J.millis(a["idp_validtime"]) else { throw HazardFeedError.empty("The radar list") }
        let data = try await http.fetch(image(radar, Int(id), box)).data
        // A picture that was taken away in the meantime comes back empty instead of as an error, which looks like no rain.
        if isBlank(data, count: box.cols * box.rows) {
            guard try J.features(try await http.fetch(radarPicture(Int(id))).data, "The radar list").isEmpty == false else { throw HazardFeedError.empty("The radar map") }
        }
        return RadarGrid(box: box, at: at, dbz: try RadarColors.dbz(data, count: box.cols * box.rows))
    }

    static func radarPicture(_ id: Int) -> URL { url(radar, "/query", [("where", "objectid=\(id)"), ("outFields", "objectid"), ("returnGeometry", "false"), ("f", "json")]) }
    static func isBlank(_ d: Data, count: Int) -> Bool { d.count >= count * 4 && !d.dropFirst(count * 3).prefix(count).contains { $0 != 0 } }
}

/// Radar around you, only as finely as heavy rain needs.
public struct RadarGrid: Hashable, Sendable {
    public var box: GridBox
    public var at: Date
    /// 0: nothing there, or weaker than 40 dBZ. Not a number: a color the app doesn't know, so not known.
    public var dbz: [Float]

    public init(box: GridBox, at: Date, dbz: [Float]) { self.box = box; self.at = at; self.dbz = dbz }

    public func isFresh(_ now: Date) -> Bool { now.timeIntervalSince(at) < 15 * 60 }

    public func isUnknown(at p: GeoPoint) -> Bool { box.index(p).map { dbz[$0].isNaN } ?? true }
    public func rate(at p: GeoPoint) -> Double { box.index(p).map { RadarColors.inchesPerHour(Double(dbz[$0])) } ?? 0 }
}

public enum RadarColors {
    /// The radar service only sends its colors. Yellow starts at 40 dBZ and goes to orange, then red at 50, dark red at
    /// 55, back up through pink to white at 60, then light purple (worked out by comparing it with NOAA's and Iowa
    /// State's radar numbers, docs/decisions/2A.md). Weaker rain doesn't matter here and is 0. Any other color isn't "no
    /// rain" but not known (not a number).
    static func dbz(red r: Int, green g: Int, blue b: Int) -> Float {
        if r >= 250, b < 40 { return g >= 177 ? 40 + Float(max(0, 226 - g)) / 49 * 5 : 45 + Float(177 - g) / 177 * 5 }
        if r >= 120, g < 20, b < 20 { return 50 + Float(255 - r) / 7.7 * 0.5 }
        if r >= 177, abs(g - b) <= 6, g >= 20, g <= r, r - g >= 10 || r == 255 { return 55 + Float(g) / 51 }
        if r >= 250, b >= 250 { return 60 + Float(255 - g) / 27.5 }
        if r >= 120, b >= 100, g < min(r, b) - 25 { return 62 }
        return isWeak(r, g, b) ? 0 : .nan
    }

    /// The color scale below 40 dBZ, as corners with straight lines between: gray, tan, blue, green.
    private static let weak: [(Int, Int, Int)] = [(142, 131, 124), (150, 145, 83), (210, 212, 180), (170, 177, 180), (148, 155, 181), (99, 118, 168), (67, 94, 159), (94, 173, 207), (82, 214, 162), (14, 214, 20),
                                                  (11, 136, 15), (9, 94, 9), (255, 226, 0)]

    private static func isWeak(_ r: Int, _ g: Int, _ b: Int) -> Bool {
        for (p, q) in zip(weak, weak.dropFirst()) {
            let d = (q.0 - p.0, q.1 - p.1, q.2 - p.2), v = (r - p.0, g - p.1, b - p.2)
            let t = max(0, min(1, Double(d.0 * v.0 + d.1 * v.1 + d.2 * v.2) / Double(d.0 * d.0 + d.1 * d.1 + d.2 * d.2)))
            let x = (Double(v.0) - t * Double(d.0), Double(v.1) - t * Double(d.1), Double(v.2) - t * Double(d.2))
            if x.0 * x.0 + x.1 * x.1 + x.2 * x.2 <= 36 { return true }
        }
        return false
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
