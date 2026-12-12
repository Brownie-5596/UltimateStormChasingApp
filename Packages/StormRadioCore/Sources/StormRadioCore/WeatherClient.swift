import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol HTTPFetching: Sendable {
    func get(_ url: URL, headers: [String: String]) async throws -> Data
}

public struct HTTPError: LocalizedError {
    public var status: Int
    public var url: URL
    public var errorDescription: String? { "HTTP \(status) from \(url.host ?? url.absoluteString)" }
}

/// URLSession-based fetcher (works on iOS, macOS and Linux).
public final class URLSessionFetcher: HTTPFetching, @unchecked Sendable {
    let session: URLSession

    public init(timeout: TimeInterval = 25) {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout * 2
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        session = URLSession(configuration: cfg)
    }

    public func get(_ url: URL, headers: [String: String]) async throws -> Data {
        var req = URLRequest(url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        return try await withCheckedThrowingContinuation { cont in
            let task = session.dataTask(with: req) { data, resp, err in
                if let err = err { cont.resume(throwing: err); return }
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 200
                guard (200..<300).contains(status) else { cont.resume(throwing: HTTPError(status: status, url: url)); return }
                cont.resume(returning: data ?? Data())
            }
            task.resume()
        }
    }
}

/// What the NWS knows about a location (office, county, zone, state).
public struct PointInfo: Codable, Hashable, Sendable {
    public var point: GeoPoint
    public var cwa: String           // "OUN"
    public var countyUGC: String?    // "OKC027"
    public var zoneUGC: String?      // "OKZ029"
    public var state: String?        // "OK"
    public var city: String?         // "Norman"
    public var timeZone: String?
    public var officeName: String?
    /// Nearest NWS radar, e.g. "KTLX".
    public var radarStation: String?

    public var ugcCodes: Set<String> { Set([countyUGC, zoneUGC].compactMap { $0 }) }
}

/// A product listed by the NWS API (id + issuance time).
public struct ProductRef: Hashable, Sendable {
    public var id: String
    public var issued: Date
    public var office: String?
    /// "TOR", "PNS"... (from product lists)
    public var code: String? = nil
    /// "Tornado Warning"...
    public var name: String? = nil
}

/// All data-source endpoints in one place.
public final class WeatherClient: @unchecked Sendable {
    public let fetcher: HTTPFetching
    public var contactInfo: String
    public var mpingAPIKey: String

    public init(fetcher: HTTPFetching = URLSessionFetcher(), contactInfo: String = "", mpingAPIKey: String = "") {
        self.fetcher = fetcher
        self.contactInfo = contactInfo
        self.mpingAPIKey = mpingAPIKey
    }

    var userAgent: String {
        let contact = contactInfo.trimmingCharacters(in: .whitespaces)
        return "StormRadio/1.0 (personal storm alert app\(contact.isEmpty ? "" : "; \(contact)"))"
    }

    func nws(_ path: String) -> URL { URL(string: "https://api.weather.gov\(path)")! }

    func getNWS(_ url: URL) async throws -> Data {
        try await fetcher.get(url, headers: ["User-Agent": userAgent, "Accept": "application/geo+json"])
    }

    func getPlain(_ url: URL) async throws -> Data {
        try await fetcher.get(url, headers: ["User-Agent": userAgent])
    }

    // MARK: NWS alerts

    /// Active alerts, optionally limited to some states (two-letter codes).
    public func activeAlerts(states: [String]? = nil) async throws -> [WeatherAlert] {
        var comps = URLComponents(string: "https://api.weather.gov/alerts/active")!
        var q = [URLQueryItem(name: "status", value: "actual")]
        if let s = states, !s.isEmpty { q.append(URLQueryItem(name: "area", value: s.joined(separator: ","))) }
        comps.queryItems = q
        return try NWSAlertParser.parseCollection(try await getNWS(comps.url!))
    }

    public func pointInfo(_ p: GeoPoint) async throws -> PointInfo {
        let url = nws(String(format: "/points/%.4f,%.4f", p.lat, p.lon))
        let data = try await getNWS(url)
        struct R: Decodable {
            struct P: Decodable {
                var cwa: String?
                var county: String?
                var forecastZone: String?
                var timeZone: String?
                var radarStation: String?
                var relativeLocation: RL?
            }
            struct RL: Decodable { var properties: RLP? }
            struct RLP: Decodable { var city: String?; var state: String? }
            var properties: P
        }
        let r = try JSONDecoder().decode(R.self, from: data).properties
        func last(_ s: String?) -> String? { s.flatMap { $0.split(separator: "/").last.map(String.init) } }
        return PointInfo(point: p, cwa: r.cwa ?? "", countyUGC: last(r.county), zoneUGC: last(r.forecastZone),
                         state: r.relativeLocation?.properties?.state ?? last(r.county).map { String($0.prefix(2)) },
                         city: r.relativeLocation?.properties?.city, timeZone: r.timeZone, officeName: nil,
                         radarStation: r.radarStation)
    }

    /// NWS county code ("OKC027") for the county containing a point.
    public func countyUGC(at p: GeoPoint) async throws -> String? {
        var comps = URLComponents(string: "https://api.weather.gov/zones")!
        comps.queryItems = [URLQueryItem(name: "type", value: "county"), URLQueryItem(name: "point", value: String(format: "%.4f,%.4f", p.lat, p.lon))]
        struct R: Decodable {
            struct F: Decodable { struct P: Decodable { var id: String? }; var properties: P }
            var features: [F]?
        }
        return try JSONDecoder().decode(R.self, from: try await getNWS(comps.url!)).features?.compactMap { $0.properties.id }.first
    }

    /// Outline of an NWS zone or county, from its API URL (as listed in `affectedZones`).
    public func zoneShape(_ zoneURL: String) async throws -> GeoShape? {
        guard let url = URL(string: zoneURL) else { return nil }
        struct Z: Decodable { var geometry: GeoJSONGeometry? }
        return try JSONDecoder().decode(Z.self, from: try await getNWS(url)).geometry?.shape
    }

    // MARK: NWS text products

    /// Products of a type, newest first. `location` is e.g. "OUN" for AFDs or "MCD"/"DY1" for SWO.
    public func products(type: String, location: String? = nil) async throws -> [ProductRef] {
        let path = location.map { "/products/types/\(type)/locations/\($0)" } ?? "/products/types/\(type)"
        let data = try await getNWS(nws(path))
        struct R: Decodable {
            struct G: Decodable { var id: String; var issuanceTime: String?; var issuingOffice: String? }
            var graph: [G]?
            enum CodingKeys: String, CodingKey { case graph = "@graph" }
        }
        let r = try JSONDecoder().decode(R.self, from: data)
        return (r.graph ?? []).compactMap { g in
            guard let t = WxDate.iso(g.issuanceTime) else { return nil }
            return ProductRef(id: g.id, issued: t, office: g.issuingOffice)
        }.sorted { $0.issued > $1.issued }
    }

    /// Newest products from several offices (API ids like "KOUN") limited to some product codes.
    /// (Comma-separated lists: `?office=KOUN,KTSA&type=TOR,SVR` — checked against the live API.)
    public func productList(offices: [String], types: [String], limit: Int = 60) async throws -> [ProductRef] {
        var comps = URLComponents(string: "https://api.weather.gov/products")!
        // The API wants comma-separated lists (repeating a parameter keeps only the last one).
        comps.queryItems = [URLQueryItem(name: "office", value: offices.joined(separator: ",")),
                            URLQueryItem(name: "type", value: types.joined(separator: ",")),
                            URLQueryItem(name: "limit", value: String(limit))]
        struct R: Decodable {
            struct G: Decodable { var id: String; var issuanceTime: String?; var issuingOffice: String?; var productCode: String?; var productName: String? }
            var graph: [G]?
            enum CodingKeys: String, CodingKey { case graph = "@graph" }
        }
        let r = try JSONDecoder().decode(R.self, from: try await getNWS(comps.url!))
        return (r.graph ?? []).compactMap { g in
            guard let t = WxDate.iso(g.issuanceTime) else { return nil }
            return ProductRef(id: g.id, issued: t, office: g.issuingOffice, code: g.productCode, name: g.productName)
        }.sorted { $0.issued > $1.issued }
    }

    public func productText(id: String) async throws -> String {
        struct R: Decodable { var productText: String? }
        return try JSONDecoder().decode(R.self, from: try await getNWS(nws("/products/\(id)"))).productText ?? ""
    }

    // MARK: SPC outlook GeoJSON

    /// `kind`: "cat", "torn", "wind", "hail" (days 1-2) or "prob" (day 3).
    public func outlookLayer(day: Int, kind: String) async throws -> OutlookLayer {
        let url = URL(string: "https://www.spc.noaa.gov/products/outlook/day\(day)otlk_\(kind).nolyr.geojson")!
        return try OutlookLayer.parse(try await getPlain(url))
    }

    // MARK: Storm reports

    public func localStormReports(hours: Int, states: [String]? = nil) async throws -> [StormReport] {
        var comps = URLComponents(string: "https://mesonet.agron.iastate.edu/geojson/lsr.geojson")!
        var q = [URLQueryItem(name: "hours", value: String(max(1, hours)))]
        if let s = states, !s.isEmpty { q.append(URLQueryItem(name: "states", value: s.joined(separator: ","))) }
        comps.queryItems = q
        return try ReportParsers.parseLSR(try await getPlain(comps.url!))
    }

    /// SpotterNetwork's public positions feed (everyone sharing their location).
    public func spotterPositions() async throws -> [SpotterPosition] {
        let data = try await getPlain(SpotterNetworkFeed.positionsURL)
        return SpotterNetworkFeed.parsePositions(String(decoding: data, as: UTF8.self))
    }

    // MARK: YouTube (public channel feeds; the Data API only with your own key)

    public func youtubeFeed(channelID: String) async throws -> [YouTubeVideo] {
        YouTubeFeed.parseRSS(try await fetcher.get(YouTubeFeed.rssURL(channelID: channelID), headers: ["User-Agent": userAgent]))
    }

    /// Looks up a channel id from a handle via the channel's public page (one time, when you add a chaser).
    public func youtubeChannelID(handle: String) async throws -> String? {
        guard let url = YouTubeFeed.channelPageURL(handle: handle) else { return nil }
        let data = try await fetcher.get(url, headers: ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                                                        "Accept-Language": "en-US,en;q=0.9"])
        return YouTubeFeed.channelID(fromPage: String(decoding: data, as: UTF8.self))
    }

    /// Raw `videos.list` response (live status) for up to 50 video ids.
    public func youtubeVideoStatus(ids: [String], key: String) async throws -> Data {
        try await fetcher.get(YouTubeFeed.apiURL(ids: ids, key: key), headers: ["User-Agent": userAgent, "Accept": "application/json"])
    }

    public func spotterNetworkReports() async throws -> [StormReport] {
        let data = try await getPlain(URL(string: "https://www.spotternetwork.org/feeds/reports.txt")!)
        return ReportParsers.parseSpotterNetwork(String(decoding: data, as: UTF8.self))
    }

    public func mpingReports(since: Date) async throws -> [StormReport] {
        guard !mpingAPIKey.isEmpty else { return [] }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var comps = URLComponents(string: "https://mping.ou.edu/mping/api/v2/reports")!
        comps.queryItems = [URLQueryItem(name: "obtime_gte", value: f.string(from: since))]
        let data = try await fetcher.get(comps.url!, headers: [
            "User-Agent": userAgent, "Authorization": "Token \(mpingAPIKey)", "Accept": "application/json",
        ])
        return try ReportParsers.parseMPing(data)
    }
}

// MARK: - US state neighbors (used to limit alert downloads)

public enum StateNeighbors {
    public static let map: [String: [String]] = [
        "AL": ["MS", "TN", "GA", "FL"], "AZ": ["CA", "NV", "UT", "CO", "NM"], "AR": ["MO", "TN", "MS", "LA", "TX", "OK"],
        "CA": ["OR", "NV", "AZ"], "CO": ["WY", "NE", "KS", "OK", "NM", "AZ", "UT"], "CT": ["NY", "MA", "RI"],
        "DE": ["MD", "PA", "NJ"], "DC": ["MD", "VA"], "FL": ["AL", "GA"], "GA": ["FL", "AL", "TN", "NC", "SC"],
        "ID": ["MT", "WY", "UT", "NV", "OR", "WA"], "IL": ["IN", "KY", "MO", "IA", "WI"], "IN": ["MI", "OH", "KY", "IL"],
        "IA": ["MN", "WI", "IL", "MO", "NE", "SD"], "KS": ["NE", "MO", "OK", "CO"], "KY": ["IN", "OH", "WV", "VA", "TN", "MO", "IL"],
        "LA": ["TX", "AR", "MS"], "ME": ["NH"], "MD": ["VA", "WV", "PA", "DE", "DC"], "MA": ["RI", "CT", "NY", "NH", "VT"],
        "MI": ["OH", "IN", "WI"], "MN": ["WI", "IA", "SD", "ND"], "MS": ["LA", "AR", "TN", "AL"],
        "MO": ["IA", "IL", "KY", "TN", "AR", "OK", "KS", "NE"], "MT": ["ND", "SD", "WY", "ID"], "NE": ["SD", "IA", "MO", "KS", "CO", "WY"],
        "NV": ["ID", "UT", "AZ", "CA", "OR"], "NH": ["VT", "ME", "MA"], "NJ": ["DE", "PA", "NY"], "NM": ["AZ", "UT", "CO", "OK", "TX"],
        "NY": ["NJ", "PA", "CT", "MA", "VT"], "NC": ["VA", "TN", "GA", "SC"], "ND": ["MN", "SD", "MT"], "OH": ["PA", "WV", "KY", "IN", "MI"],
        "OK": ["KS", "MO", "AR", "TX", "NM", "CO"], "OR": ["CA", "NV", "ID", "WA"], "PA": ["NY", "NJ", "DE", "MD", "WV", "OH"],
        "RI": ["CT", "MA"], "SC": ["GA", "NC"], "SD": ["ND", "MN", "IA", "NE", "WY", "MT"], "TN": ["KY", "VA", "NC", "GA", "AL", "MS", "AR", "MO"],
        "TX": ["NM", "OK", "AR", "LA"], "UT": ["ID", "WY", "CO", "NM", "AZ", "NV"], "VT": ["NY", "NH", "MA"],
        "VA": ["NC", "TN", "KY", "WV", "MD", "DC"], "WA": ["ID", "OR"], "WV": ["OH", "PA", "MD", "VA", "KY"],
        "WI": ["MI", "MN", "IA", "IL"], "WY": ["MT", "SD", "NE", "CO", "UT", "ID"], "AK": [], "HI": [], "PR": [],
    ]

    public static func withNeighbors(_ states: [String]) -> [String] {
        var out: [String] = []
        for s in states {
            let u = s.uppercased()
            for x in [u] + (map[u] ?? []) where !out.contains(x) { out.append(x) }
        }
        return out
    }
}

// MARK: - Backup alerts (Iowa Environmental Mesonet)

extension WeatherClient {
    /// The Iowa Environmental Mesonet's list of current storm-based warnings (tornado, severe thunderstorm, flash
    /// flood, snow squall, flood, special marine...). Used only while api.weather.gov isn't answering.
    public static let iemWarningsURL = URL(string: "https://mesonet.agron.iastate.edu/geojson/sbw.geojson")!

    /// Current warnings from the backup source, as alerts (marked with `backupSource`).
    public func backupWarnings(now: Date = Date()) async throws -> [WeatherAlert] {
        try IEMWarningsParser.parse(try await getPlain(Self.iemWarningsURL), now: now)
    }
}

/// Turns the Iowa Environmental Mesonet's current-warnings GeoJSON into alerts the radio can track like NWS ones:
/// the same VTEC event keys, polygons, hail/wind/tornado/damage tags. There is no full text.
public enum IEMWarningsParser {
    public static let sourceName = "Iowa Environmental Mesonet"

    struct Collection: Decodable { var features: [Feature] }
    struct Feature: Decodable {
        var properties: Props
        var geometry: GeoJSONGeometry?
    }
    struct Props: Decodable {
        var status: String?
        var phenomena: String?
        var significance: String?
        var ps: String?
        var wfo: String?
        var eventid: Int?
        var polygon_begin: String?
        var polygon_end: String?
        var expire: String?
        var issue: String?
        var product_id: String?
        var href: String?
        var windtag: Double?
        var hailtag: Double?
        var tornadotag: String?
        var damagetag: String?
        var waterspouttag: String?
        var is_emergency: Bool?
        var is_pds: Bool?
        var windthreat: String?
        var hailthreat: String?
        var floodtag_damage: String?
        var squalltag: String?
    }

    public static func parse(_ data: Data, now: Date = Date()) throws -> [WeatherAlert] {
        let col = try JSONDecoder().decode(Collection.self, from: data)
        return col.features.compactMap { convert($0, now: now) }
    }

    static func convert(_ f: Feature, now: Date) -> WeatherAlert? {
        let p = f.properties
        guard let ph = p.phenomena, let sig = p.significance, let wfo = p.wfo, let num = p.eventid,
              let shape = f.geometry?.shape else { return nil }
        let action = VTECAction(rawValue: (p.status ?? "CON").uppercased()) ?? .con
        if action == .can || action == .exp || action == .upg { return nil }
        let end = WxDate.iso(p.polygon_end) ?? WxDate.iso(p.expire)
        if let end, end <= now { return nil }
        let office = NWSOffices.office(wfo)?.icao ?? (wfo.count == 3 ? "K" + wfo : wfo)
        let begin = WxDate.iso(p.issue)
        let vtec = VTEC(productClass: "O", action: action, office: office, phenomena: ph, significance: sig,
                        eventNumber: num, begin: begin, end: end)
        let event = p.ps?.isEmpty == false ? p.ps! : "\(ph).\(sig)"
        var a = WeatherAlert(id: "iem:\(vtec.eventKey):\(p.product_id ?? "")", event: event)
        a.messageType = action == .new ? "Alert" : "Update"
        a.sent = WxDate.iso(p.polygon_begin) ?? begin
        a.effective = a.sent
        a.onset = begin
        a.expires = end
        a.ends = end
        a.vtec = [vtec]
        a.geometry = shape
        a.backupSource = sourceName
        let city = NWSOffices.office(wfo)?.city
        a.senderName = city.map { "NWS \($0)" } ?? "NWS \(wfo)"
        a.severity = sig == "W" ? "Severe" : "Moderate"
        a.certainty = "Observed"
        a.urgency = "Immediate"

        // Counties whose middle is inside the polygon (the backup has no county list).
        let counties = CountyDirectory.all.filter { Geo.contains(shape, $0.point) }
        let inside = counties.isEmpty
            ? Geo.centroid(shape).flatMap { CountyDirectory.nearest(to: $0) }.map { [$0] } ?? []
            : counties
        a.ugc = inside.map { "\($0.state)C\($0.fips.suffix(3))" }
        a.sameCodes = inside.map { "0\($0.fips)" }
        a.areaDesc = inside.map { "\($0.name), \($0.state)" }.joined(separator: "; ")

        // Impact-based warning tags.
        if let w = p.windtag, w > 0 { a.maxWindMPH = Int(w.rounded()) }
        if let h = p.hailtag, h > 0 { a.maxHailInches = h }
        a.windBasis = ThreatBasis(tag: p.windthreat)
        a.hailBasis = ThreatBasis(tag: p.hailthreat)
        a.tornadoDetection = ThreatBasis(tag: p.tornadotag)
        a.waterspoutDetection = ThreatBasis(tag: p.waterspouttag)
        let damage = DamageTag(tag: p.damagetag)
        switch ph {
        case "TO": a.tornadoDamage = damage
        case "SV": a.thunderstormDamage = damage
        default: break
        }
        a.flashFloodDamage = DamageTag(tag: p.floodtag_damage)
        var headline: [String] = []
        if p.is_emergency == true {
            headline.append(ph == "FF" ? "FLASH FLOOD EMERGENCY" : "TORNADO EMERGENCY")
        }
        if p.is_pds == true { headline.append("PARTICULARLY DANGEROUS SITUATION") }
        a.nwsHeadline = headline.isEmpty ? nil : headline.joined(separator: "... ")
        a.description = "This is a backup copy from the \(sourceName), because the N W S alert server isn't answering. "
            + "The full text isn't available until it comes back."
        return a
    }
}
