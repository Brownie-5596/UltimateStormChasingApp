import Foundation
import StormRadioCore

/// A lat/lon box (degrees).
public struct GeoBox: Codable, Hashable, Sendable {
    public var south: Double
    public var west: Double
    public var north: Double
    public var east: Double

    /// A box around `center` `latSpan` degrees tall whose shape matches a picture `aspect` (width / height) wide
    /// in a plain lat/lon picture (so the map isn't squashed at northern latitudes).
    public static func around(_ center: GeoPoint, latSpan: Double = 5, aspect: Double = 4.0 / 3.0) -> GeoBox {
        let lonSpan = latSpan * aspect / max(cos(center.lat * .pi / 180), 0.2)
        return GeoBox(south: center.lat - latSpan / 2, west: center.lon - lonSpan / 2,
                      north: center.lat + latSpan / 2, east: center.lon + lonSpan / 2)
    }

    /// The middle of the wall's half-degree square: pictures are kept per square, so they must all be centered on the
    /// same spot, or the "you are here" dot lands in the wrong place once you've moved.
    public static func gridCenter(_ p: GeoPoint) -> GeoPoint {
        GeoPoint(lat: (p.lat * 2).rounded() / 2, lon: (p.lon * 2).rounded() / 2)
    }

    /// Where a point falls in the box as fractions (0,0 = top-left), for drawing "you are here".
    public func fraction(of p: GeoPoint) -> (x: Double, y: Double) {
        ((p.lon - west) / (east - west), (north - p.lat) / (north - south))
    }

    func f(_ v: Double) -> String { String(format: "%.2f", v) }
}

/// Every panel on the weather wall.
public enum PanelID: String, Codable, CaseIterable, Identifiable, Sendable {
    case surface, stormMotion, sounding, mesoanalysis, storms, lightningCast, satellite, meteogram, outlook,
         surfaceMap, wssi, wofs, models, backupTargets, initiation, und

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .surface: return "Surface obs"
        case .stormMotion: return "Storm motion"
        case .sounding: return "Sounding"
        case .mesoanalysis: return "SPC mesoanalysis"
        case .storms: return "ProbSevere storms"
        case .lightningCast: return "LightningCast"
        case .satellite: return "Satellite"
        case .meteogram: return "Forecast meteogram"
        case .outlook: return "SPC outlook"
        case .surfaceMap: return "Surface analysis"
        case .wssi: return "Winter storm severity"
        case .wofs: return "Warn-on-Forecast"
        case .models: return "Model images"
        case .backupTargets: return "Backup targets"
        case .initiation: return "Initiation timing"
        case .und: return "UND weather wall"
        }
    }

    public var systemImage: String {
        switch self {
        case .surface: return "thermometer.medium"
        case .stormMotion: return "arrow.up.right.circle"
        case .sounding: return "chart.xyaxis.line"
        case .mesoanalysis: return "map"
        case .storms: return "hurricane"
        case .lightningCast: return "bolt"
        case .satellite: return "globe.americas"
        case .meteogram: return "chart.line.uptrend.xyaxis"
        case .outlook: return "exclamationmark.triangle"
        case .surfaceMap: return "wind"
        case .wssi: return "snowflake"
        case .wofs: return "square.stack.3d.up"
        case .models: return "cpu"
        case .backupTargets: return "scope"
        case .initiation: return "clock.badge.exclamationmark"
        case .und: return "building.columns"
        }
    }

    /// Panels that download pictures (Data Saver shows the last copy and waits for a tap).
    public var isImage: Bool {
        switch self {
        case .mesoanalysis, .lightningCast, .satellite, .outlook, .surfaceMap, .wssi: return true
        default: return false
        }
    }
}

/// Which panels each mode shows, in order.
public enum PanelLayout {
    public static func panels(for mode: DashboardMode, nearGrandForks: Bool = false) -> [PanelID] {
        switch mode {
        case .planning, .auto:
            var p: [PanelID] = [.outlook, .sounding, .mesoanalysis, .meteogram, .satellite, .surface, .stormMotion,
                                .surfaceMap, .initiation, .backupTargets, .wofs, .models]
            if nearGrandForks { p.append(.und) }
            return p
        case .road:
            return [.stormMotion, .storms, .surface, .lightningCast]
        case .winter:
            var p: [PanelID] = [.wssi, .surface, .meteogram, .satellite, .surfaceMap, .sounding, .models]
            if nearGrandForks { p.append(.und) }
            return p
        case .night:
            return [.storms, .lightningCast, .satellite, .stormMotion, .surface, .meteogram]
        }
    }

    /// Columns for the iPad grid: On the road uses a few big tiles.
    public static func columns(for mode: DashboardMode, width: Double) -> Int {
        let tile: Double = mode == .road ? 460 : 320
        return max(1, min(4, Int(width / tile)))
    }

    /// Auto mode: Winter from November to March (day and night: the night panels are for thunderstorms), Night after
    /// dusk the rest of the year, Planning before 1 PM, else On the road.
    public static func autoMode(sunAltitude: Double, month: Int, localHour: Int) -> DashboardMode {
        if month >= 11 || month <= 3 { return .winter }
        if sunAltitude < -6 { return .night }
        return localHour < 13 ? .planning : .road
    }
}

/// When a Winter Storm Severity Index map was issued and what it covers.
public struct WSSITimes: Codable, Hashable, Sendable {
    public var issued: Date
    public var start: Date?
    public var end: Date?

    /// How the picture on screen goes with the times: they're separate downloads.
    public enum PictureMatch: Equatable, Sendable {
        case matches
        /// The picture is from before the latest issue (or before the times were checked): never label it with them.
        case pictureOlder
        /// The picture is newer than the times, so its issue time isn't known.
        case timesOlder
    }

    /// Both download together; more than 5 minutes apart they may belong to different issues.
    public static func match(pictureAt: Date, timesAt: Date, issued: Date?, slack: TimeInterval = 5 * 60) -> PictureMatch {
        if let issued, pictureAt < issued { return .pictureOlder }
        let gap = pictureAt.timeIntervalSince(timesAt)
        return gap < -slack ? .pictureOlder : (gap > slack ? .timesOlder : .matches)
    }
}

/// URLs for the picture panels. All public NOAA / university sources, no keys.
public enum PanelSources {
    // MARK: SPC

    /// SPC mesoanalysis sector for a point: 13 northern Plains, 14 central Plains, 15 southern Plains, 20 Midwest,
    /// 11 Northwest, 12 Southwest, 16 Northeast, 17 Mid-Atlantic, 18 Southeast.
    public static func mesoSector(for p: GeoPoint) -> String {
        if p.lon < -104 { return p.lat >= 40 ? "11" : "12" }
        if p.lon < -90 { return p.lat >= 43 ? "13" : (p.lat >= 36.5 ? "14" : "15") }
        if p.lon < -80 { return p.lat >= 36.5 ? "20" : "18" }
        return p.lat >= 40 ? "16" : (p.lat >= 35 ? "17" : "18")
    }

    /// Mesoanalysis parameters (SPC names; each checked to exist).
    public static let mesoParams: [(id: String, title: String)] = [
        ("stpc", "Sig tornado (STP)"), ("scp", "Supercell composite"), ("sbcp", "Surface-based CAPE"),
        ("mlcp", "Mixed-layer CAPE"), ("mucp", "Most-unstable CAPE"), ("mlcp_eshr", "ML CAPE + effective shear"),
        ("srh1", "0–1 km SRH"), ("srh3", "0–3 km SRH"), ("effh", "Effective SRH"), ("shr6", "0–6 km shear"),
        ("eshr", "Effective shear"), ("laps", "Mid-level lapse rates"), ("dcape", "Downdraft CAPE"),
        ("mcon", "Moisture convergence"), ("thea", "Theta-e advection"), ("pwtr", "Precipitable water"),
        ("ttd", "Temperature and dewpoint"), ("pmsl", "Pressure and wind"),
    ]

    /// Layers, bottom to top: terrain, counties, the parameter (transparent), highways.
    public static func mesoanalysisLayers(sector: String, param: String) -> [URL] {
        ["topo", "cnty", param, "hiway"].map { mesoURL(sector: sector, name: $0) }
    }

    static func mesoURL(sector: String, name: String) -> URL {
        URL(string: "https://www.spc.noaa.gov/exper/mesoanalysis/s\(sector)/\(name)/\(name).gif")!
    }

    public static let outlookDay1 = URL(string: "https://www.spc.noaa.gov/products/outlook/day1otlk.png")!
    public static let outlookDay2 = URL(string: "https://www.spc.noaa.gov/products/outlook/day2otlk.png")!
    public static let wpcSurface = URL(string: "https://www.wpc.ncep.noaa.gov/sfc/namussfcwbg.gif")!

    // MARK: RealEarth (CIMSS): satellite and LightningCast, any box

    public static func satelliteProduct(_ choice: SatelliteChoice, daylight: Bool) -> String {
        switch choice {
        case .visible: return "G19-ABI-CONUS-BAND02"
        case .infrared: return "G19-ABI-CONUS-BAND13"
        case .water: return "G19-ABI-CONUS-BAND09"
        case .auto: return daylight ? "G19-ABI-CONUS-BAND02" : "G19-ABI-CONUS-BAND13"
        }
    }

    public static let lightningCastProduct = "PLTG-abi-mrms-GOESEastRadC"

    /// A picture of `products` (bottom first) for the box, with place names and borders.
    public static func realEarthImage(products: [String], box: GeoBox, width: Int, height: Int, time: String? = nil) -> URL {
        var c = URLComponents(string: "https://realearth.ssec.wisc.edu/api/image")!
        var q = [
            URLQueryItem(name: "products", value: products.joined(separator: ",")),
            URLQueryItem(name: "bounds", value: "\(box.f(box.south)),\(box.f(box.west)),\(box.f(box.north)),\(box.f(box.east))"),
            URLQueryItem(name: "width", value: String(width)), URLQueryItem(name: "height", value: String(height)),
            URLQueryItem(name: "labels", value: "google"), URLQueryItem(name: "borders", value: "true"),
        ]
        if let time { q.append(URLQueryItem(name: "time", value: time)) }
        c.queryItems = q
        return c.url!
    }

    /// Picture times for a product (for the loop).
    public static func realEarthTimes(product: String) -> URL {
        URL(string: "https://realearth.ssec.wisc.edu/api/times?products=\(product)")!
    }

    /// `{"G19-ABI-CONUS-BAND13": ["20261212.200117", …]}` → newest last.
    public static func parseRealEarthTimes(_ data: Data, product: String) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let times = root[product] as? [String] else { return [] }
        return times.sorted()
    }

    /// "20261212.200117" → date (UTC).
    public static func realEarthDate(_ s: String) -> Date? { DashboardDates.utc(s, format: "yyyyMMdd.HHmmss") }

    /// Infrared brightness temperature (K) at a point (one tiny request), for the sprite finder's clear-sky check.
    public static func realEarthIRValue(at p: GeoPoint) -> URL {
        URL(string: String(format: "https://realearth.ssec.wisc.edu/api/data?products=G19-ABI-CONUS-BAND13&lat=%.3f&lon=%.3f", p.lat, p.lon))!
    }

    /// `{"G19-ABI-CONUS-BAND13":["266.4 brightness temp. (K)"]}` → 266.4
    public static func parseIRValue(_ data: Data) -> Double? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for v in root.values {
            if let arr = v as? [String], let s = arr.first,
               let n = Double(s.split(separator: " ").first.map(String.init) ?? "") { return n }
        }
        return nil
    }

    // MARK: WPC winter storm severity index (small pictures from the MapServer)

    /// Layer ids: 1–4 overall impact day 1, 2, 3, days 1–3; 24–27 blowing snow day 1, 2, 3, days 1–3.
    public static let wssiLayers: [(id: Int, title: String)] = [
        (1, "Overall, day 1"), (2, "Overall, day 2"), (3, "Overall, day 3"), (4, "Overall, days 1–3"),
        (24, "Blowing snow, day 1"), (25, "Blowing snow, day 2"), (26, "Blowing snow, day 3"), (27, "Blowing snow, days 1–3"),
        (6, "Snow amount, day 1"), (16, "Ice, day 1"),
    ]

    /// When the index was issued and the hours it covers (a small question to the same server).
    public static func wssiTimesURL(layer: Int) -> URL {
        var c = URLComponents(string: "https://mapservices.weather.noaa.gov/vector/rest/services/outlooks/wpc_wssi/MapServer/\(layer)/query")!
        c.queryItems = [
            URLQueryItem(name: "where", value: "1=1"), URLQueryItem(name: "outFields", value: "issue_time,start_time,end_time"),
            URLQueryItem(name: "returnDistinctValues", value: "true"), URLQueryItem(name: "returnGeometry", value: "false"),
            URLQueryItem(name: "f", value: "json"),
        ]
        return c.url!
    }

    /// `{"features":[{"attributes":{"issue_time":"00Z 2026/12/23",…}}]}`. nil when nothing is outlooked.
    public static func parseWSSITimes(_ data: Data) throws -> WSSITimes? {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else { throw DashboardParseError.format("winter severity times") }
        func date(_ a: [String: Any], _ key: String) -> Date? {
            (a[key] as? String).flatMap { DashboardDates.utc($0, format: "HH'Z' yyyy/MM/dd") }
        }
        let all = features.compactMap { $0["attributes"] as? [String: Any] }.compactMap { a in
            date(a, "issue_time").map { WSSITimes(issued: $0, start: date(a, "start_time"), end: date(a, "end_time")) }
        }
        // Areas without a readable date must not read as "no winter impacts".
        if all.isEmpty, !features.isEmpty { throw DashboardParseError.format("winter severity times") }
        return all.max { $0.issued < $1.issued }
    }

    /// The index's colored areas only (transparent), drawn over a RealEarth map of the same box.
    public static func wssiOverlay(layer: Int, box: GeoBox, width: Int, height: Int) -> URL {
        var c = URLComponents(string: "https://mapservices.weather.noaa.gov/vector/rest/services/outlooks/wpc_wssi/MapServer/export")!
        c.queryItems = [
            URLQueryItem(name: "bbox", value: "\(box.f(box.west)),\(box.f(box.south)),\(box.f(box.east)),\(box.f(box.north))"),
            URLQueryItem(name: "bboxSR", value: "4326"), URLQueryItem(name: "imageSR", value: "4326"),
            URLQueryItem(name: "size", value: "\(width),\(height)"), URLQueryItem(name: "layers", value: "show:\(layer)"),
            URLQueryItem(name: "transparent", value: "true"), URLQueryItem(name: "format", value: "png32"),
            URLQueryItem(name: "f", value: "image"),
        ]
        return c.url!
    }

    /// A plain labeled map for under the WSSI (infrared satellite; no extra product needed).
    public static func wssiUnderlay(box: GeoBox, width: Int, height: Int) -> URL {
        realEarthImage(products: ["G19-ABI-CONUS-BAND13"], box: box, width: width, height: height)
    }

    // MARK: Web pages

    public static let wofsNSSL = URL(string: "https://cbwofs.nssl.noaa.gov/forecast")!
    public static let wofsVLab = URL(string: "https://cbwofs.vlab.noaa.gov/forecast")!
    public static let wofsCredit = "WoFS data courtesy of the National Severe Storms Laboratory using federal funding."
    public static let undWeatherWall = URL(string: "https://weather.atmos.und.edu/weather-wall")!
    public static let wssiPage = URL(string: "https://www.wpc.ncep.noaa.gov/wwd/wssi/wssi.php")!
    public static let spcMesoPage = URL(string: "https://www.spc.noaa.gov/exper/mesoanalysis/")!
    public static let lightningCastPage = URL(string: "https://cimss.ssec.wisc.edu/severe_conv/pltg.html")!
    public static let probSeverePage = URL(string: "https://cimss.ssec.wisc.edu/severe_conv/probsev.html")!

    /// Grand Forks area (for the UND weather-wall link).
    public static func nearGrandForks(_ p: GeoPoint) -> Bool {
        Geo.distanceMiles(p, GeoPoint(lat: 47.925, lon: -97.033)) < 120
    }
}
