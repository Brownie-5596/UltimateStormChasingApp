import Foundation
import StormRadioCore
import MapCore

/// One reading from an airport or road weather station.
public struct RoadOb: Codable, Hashable, Sendable, Identifiable {
    /// What the station says about the pavement.
    public enum Pavement: String, Codable, Sendable { case dry, wet, frozen }

    public var id: String
    public var name: String
    public var point: GeoPoint
    public var time: Date
    /// Pavement temperature, °F.
    public var surfaceF: Double?
    public var airF: Double?
    public var dewF: Double?
    public var visibilityMiles: Double?
    public var gustMPH: Double?
    /// Rain or melted snow in the past hour (inches).
    public var precipHour: Double?
    public var pavement: Pavement?
    /// METAR weather codes ("-SN", "FZRA", "BLSN").
    public var codes: [String]
    /// A road weather station (not an airport).
    public var roadStation: Bool
    /// Its temperatures come in steps of 3°F, so two readings 3° apart may be equal.
    public var coarse: Bool

    public init(id: String, name: String, point: GeoPoint, time: Date, surfaceF: Double? = nil, airF: Double? = nil, dewF: Double? = nil,
                visibilityMiles: Double? = nil, gustMPH: Double? = nil, precipHour: Double? = nil, pavement: Pavement? = nil, codes: [String] = [],
                roadStation: Bool = false, coarse: Bool = false) {
        self.id = id
        self.name = name
        self.point = point
        self.time = time
        self.surfaceF = surfaceF
        self.airF = airF
        self.dewF = dewF
        self.visibilityMiles = visibilityMiles
        self.gustMPH = gustMPH
        self.precipHour = precipHour
        self.pavement = pavement
        self.codes = codes
        self.roadStation = roadStation
        self.coarse = coarse
    }

    /// Readings older than this aren't used for anything.
    public static let freshFor: TimeInterval = 90 * 60
    public func isFresh(_ now: Date) -> Bool { let a = now.timeIntervalSince(time); return a <= Self.freshFor && a > -900 }
}

public enum StationFeeds {
    /// Temperatures no road or air here ever has are broken sensors.
    static func temp(_ v: Any?) -> Double? { J.num(v).flatMap { $0 > -60 && $0 < 160 ? $0 : nil } }

    /// The number at the start of "27° F" or "0.02 in".
    static func lead(_ v: Any?) -> Double? {
        guard let s = J.text(v), let r = s.range(of: "^-?[0-9]*\\.?[0-9]+", options: .regularExpression) else { return nil }
        return Double(s[r])
    }

    static func pavement(_ s: String?) -> RoadOb.Pavement? {
        guard let s, !s.isEmpty else { return nil }
        if RoadText.matches("ice|snow|frost|slush|icy", s) { return .frozen }
        if RoadText.matches("wet|moist|damp|absorption", s) { return .wet }
        return RoadText.matches("dry", s) ? .dry : nil
    }

    /// North Dakota's road stations (`ess.json`). Times are UTC without a "Z".
    public static func northDakota(_ data: Data) throws -> [RoadOb] {
        try J.features(data, "North Dakota's road stations").compactMap { f in
            guard let p = f["properties"] as? [String: Any], let pt = J.geometry(f["geometry"]).point,
                  let t = J.local(p["surface_timestamp"], zone: "UTC") ?? J.local(p["temp_timestamp"], zone: "UTC") else { return nil }
            let status = J.text(p["status_string"])
            return RoadOb(id: "nd-\(J.text(f["id"]) ?? "")", name: [J.text(p["name"]), J.text(p["primary_road"])].compactMap { $0 }.joined(separator: ", "),
                          point: pt, time: t, surfaceF: temp(p["surface_temp"]), airF: temp(p["air_temp"]), gustMPH: J.num(p["gust_speed"]),
                          pavement: pavement(status), roadStation: true)
        }
    }

    /// Minnesota's road stations. Everything comes in steps (temperatures of 3°F, visibility of 3 miles), so "0 miles"
    /// only means under about 3 miles: not enough to call a whiteout, and it's left out.
    public static let minnesotaURL = URL(string: "https://api-511x-mn.carsprogram.org/rwis/map-features")!
    public static func minnesota(_ data: Data) throws -> [RoadOb] {
        try J.features(data, "Minnesota's road stations").compactMap { f in
            guard let p = f["properties"] as? [String: Any], let pt = J.geometry(f["geometry"]).point,
                  let t = J.millis(p["dataUpdated"]) ?? J.millis(p["updated"]) else { return nil }
            var v: [String: Any] = [:]
            for d in (p["rwisData"] as? [[String: Any]]) ?? [] { if let n = J.text(d["name"]) { v[n] = d["value"] } }
            return RoadOb(id: "mn-\(J.text(p["id"]) ?? "")", name: [J.text(p["name"]), J.text(p["route"])].compactMap { $0 }.joined(separator: ", "),
                          point: pt, time: t, surfaceF: lead(v["PAVEMENT_SURFACE_TEMPERATURE"]).flatMap(temp), airF: lead(v["TEMP_AIR_TEMPERATURE"]).flatMap(temp),
                          dewF: lead(v["TEMP_DEW_POINT"]).flatMap(temp), visibilityMiles: lead(v["VIS_VISIBILITY"]).flatMap { $0 > 0 ? $0 : nil }, gustMPH: lead(v["WIND_MAX_SPEED"]),
                          precipHour: lead(v["PRECIP_PAST_HOUR"]), pavement: pavement(J.text(v["PAVEMENT_SURFACE_STATUS"])), roadStation: true, coarse: true)
        }
    }

    /// Iowa Environmental Mesonet: airport stations in every state, and Nebraska's and Iowa's road stations.
    public static func iemURL(_ network: String) -> URL { URL(string: "https://mesonet.agron.iastate.edu/api/1/currents.json?network=\(network)")! }

    public static func iem(_ data: Data) throws -> [RoadOb] {
        guard let rows = try J.object(data, "The weather stations")["data"] as? [[String: Any]] else { throw HazardFeedError.notTheFeed("The weather stations") }
        return rows.compactMap { r in
            guard let id = J.text(r["station"]), let lat = J.num(r["lat"]), let lon = J.num(r["lon"]), let t = J.text(r["utc_valid"]).flatMap(WxDate.iso) else { return nil }
            let road = J.text(r["network"])?.hasSuffix("RWIS") ?? false
            let air = temp(r["tmpf"])
            // Up to four pavement sensors, some of them broken: drop ones far from the air temperature, then take the
            // coldest, because one icy lane is enough.
            let surface = (0..<4).compactMap { temp(r["tsf\($0)"]) }.filter { s in air.map { s > $0 - 12 && s < $0 + 70 } ?? true }.min()
            var codes: [String] = []
            if let s = r["wxcodes"] as? String { codes = s.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init) }
            if let a = r["wxcodes"] as? [String] { codes = a }
            return RoadOb(id: "iem-\(id)", name: J.text(r["name"]) ?? id, point: GeoPoint(lat: lat, lon: lon), time: t, surfaceF: road ? surface : nil,
                          airF: air, dewF: temp(r["dwpf"]), visibilityMiles: J.num(r["vsby"]).flatMap { $0 >= 0 ? $0 : nil },
                          gustMPH: J.num(r["gust"]).map { $0 * Geo.mphPerKnot }, precipHour: J.num(r["phour"]), codes: codes, roadStation: road)
        }
    }

    /// What to download for one state.
    public static func urls(_ s: HazardState) -> [URL] {
        let airports = iemURL("\(s.rawValue)_ASOS")
        switch s {
        case .nd: return [airports, NorthDakota.url("ess")]
        case .mn: return [airports, minnesotaURL]
        case .ne, .ia: return [airports, iemURL("\(s.rawValue)_RWIS")]
        // South Dakota's road stations don't send pavement temperatures, and Kansas doesn't share its own.
        case .sd, .ks: return [airports]
        }
    }

    public static func parse(_ data: Data, from url: URL) throws -> [RoadOb] {
        if url == minnesotaURL { return try minnesota(data) }
        return url.host == "travelfiles.dot.nd.gov" ? try northDakota(data) : try iem(data)
    }
}

// MARK: - Black ice

public enum IceRisk: Int, Codable, Comparable, Sendable {
    case none = 0
    /// Likely on bridges and overpasses, which freeze first.
    case bridges
    /// Likely on the road too.
    case roads
    public static func < (a: IceRisk, b: IceRisk) -> Bool { a.rawValue < b.rawValue }
}

public struct IceCall: Hashable, Sendable {
    public var risk: IceRisk
    public var reasons: [String]
}

/// Works out where thin ice is likely from station readings. It is a guess and is always worded as one.
public enum BlackIce {
    public static let stationMiles = 25.0

    public static func assess(_ o: RoadOb) -> IceCall {
        func has(_ p: String) -> Bool { o.codes.contains { RoadText.matches(p, $0) } }
        let freezing = has("FZRA|FZDZ|PL"), rain = has("RA|DZ") && !freezing, snow = has("SN|SG"), fog = has("FG|BR")
        let wetHour = (o.precipHour ?? 0) > 0
        var why: [String] = []
        if freezing { why.append("freezing rain or drizzle reported") }
        if let s = o.surfaceF {
            // Frost needs the pavement below freezing and at or below the dew point.
            let frost = o.dewF.map { s <= 32 && $0 >= s + (o.coarse ? 3 : 0) } ?? false
            let moist = o.pavement == .wet || o.pavement == .frozen || freezing || rain || snow || wetHour
            let temp = "pavement \(Int(s.rounded()))°F"
            if o.pavement == .frozen, s <= 34 { return IceCall(risk: .roads, reasons: [temp, "the station senses ice, snow or frost on the road"] + why) }
            if s <= 32, moist {
                return IceCall(risk: .roads, reasons: [temp, o.pavement == .wet ? "wet road" : wetHour || rain || snow ? "rain or snow now or in the past hour" : ""].filter { !$0.isEmpty } + why)
            }
            // A dry reading with air below freezing: only frost is left, and that forms on bridges first.
            if frost, o.pavement != .dry || (o.dewF ?? -99) >= s + 2 { return IceCall(risk: .bridges, reasons: [temp, "at or below the dew point, so frost can form"]) }
            if s <= 36, moist, let a = o.airF, a <= 32 { return IceCall(risk: .bridges, reasons: [temp, "air \(Int(a.rounded()))°F and wet: bridges are colder than the road"] + why) }
            return IceCall(risk: .none, reasons: [])
        }
        guard let a = o.airF else { return freezing ? IceCall(risk: .roads, reasons: why) : IceCall(risk: .none, reasons: []) }
        let air = "air \(Int(a.rounded()))°F"
        if freezing, a <= 34 { return IceCall(risk: .roads, reasons: [air] + why) }
        if rain, a <= 32 { return IceCall(risk: .roads, reasons: [air, "rain or drizzle"]) }
        if rain, a <= 35 { return IceCall(risk: .bridges, reasons: [air, "rain or drizzle"]) }
        // Snow near freezing melts and refreezes; dry snow in the cold mostly blows off.
        if snow || wetHour, a <= 33, a >= 20 { return IceCall(risk: .bridges, reasons: [air, snow ? "snow" : "rain or snow in the past hour"]) }
        if fog, a <= 31, let d = o.dewF, a - d <= 2 { return IceCall(risk: .bridges, reasons: [air, "fog that freezes on bridges"]) }
        return IceCall(risk: .none, reasons: [])
    }

    /// The best station for a spot: the nearest fresh one, but a pavement reading up to 10 miles further wins.
    public static func station(for p: GeoPoint, in obs: [RoadOb], now: Date) -> (ob: RoadOb, miles: Double)? {
        let near = obs.filter { $0.isFresh(now) && abs($0.point.lat - p.lat) < 0.5 }.map { (ob: $0, miles: Geo.distanceMiles($0.point, p)) }
            .filter { $0.miles <= stationMiles }.sorted { $0.miles < $1.miles }
        guard let first = near.first(where: { $0.ob.surfaceF != nil || $0.ob.airF != nil }) else { return nil }
        if let road = near.first(where: { $0.ob.surfaceF != nil }), road.miles <= first.miles + 10 { return road }
        return first
    }

    public static func risk(at p: GeoPoint, obs: [RoadOb], now: Date) -> (call: IceCall, ob: RoadOb, miles: Double)? {
        guard let s = station(for: p, in: obs, now: now) else { return nil }
        let c = assess(s.ob)
        return c.risk == .none ? nil : (c, s.ob, s.miles)
    }
}

// MARK: - Bridges

/// Every highway bridge of the six states (built by data/pipelines/hazards/bridges_file.py), sorted by latitude.
public final class BridgeList: @unchecked Sendable {
    public static let shared = BridgeList(data: Bundle.module.url(forResource: "bridges", withExtension: "bin").flatMap { try? Data(contentsOf: $0) } ?? Data())

    public struct Bridge: Hashable, Sendable {
        public var point: GeoPoint
        /// The road on the bridge, as the inventory writes it ("Us 77", "I-29 NB").
        public var road: String
    }

    let lat: [Int32], lon: [Int32], name: [UInt32]
    let names: [String]
    public var count: Int { lat.count }

    public init(data: Data) {
        let b = [UInt8](data)
        func u32(_ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
        guard b.count > 12, Array(b[0..<4]) == Array("HZB1".utf8), 12 + Int(u32(8)) <= b.count else {
            lat = []; lon = []; name = []; names = []
            return
        }
        let start = 12 + Int(u32(8)), n = (b.count - start) / 12
        names = String(decoding: b[12..<start], as: UTF8.self).components(separatedBy: "\n")
        var la = [Int32](), lo = [Int32](), na = [UInt32]()
        la.reserveCapacity(n); lo.reserveCapacity(n); na.reserveCapacity(n)
        for i in 0..<n {
            la.append(Int32(bitPattern: u32(start + i * 12)))
            lo.append(Int32(bitPattern: u32(start + i * 12 + 4)))
            na.append(u32(start + i * 12 + 8))
        }
        lat = la; lon = lo; name = na
    }

    public func near(_ p: GeoPoint, miles: Double) -> [Bridge] {
        let dLat = miles / 69, dLon = miles / (69 * max(0.2, cos(p.lat * .pi / 180)))
        let lo = Int32((p.lat - dLat) * 1e5), hi = Int32((p.lat + dLat) * 1e5)
        let west = Int32((p.lon - dLon) * 1e5), east = Int32((p.lon + dLon) * 1e5)
        var a = 0, z = lat.count
        while a < z { let m = (a + z) / 2; if lat[m] < lo { a = m + 1 } else { z = m } }
        var out: [Bridge] = []
        while a < lat.count, lat[a] <= hi {
            if lon[a] >= west, lon[a] <= east {
                let n = Int(name[a])
                out.append(Bridge(point: GeoPoint(lat: Double(lat[a]) / 1e5, lon: Double(lon[a]) / 1e5), road: n < names.count ? names[n] : ""))
            }
            a += 1
        }
        return out
    }

    /// The next bridge on the road you're driving. A bridge carrying another road (an overpass above you) is skipped
    /// when that's clear from its name.
    public func next(_ ctx: AheadContext, routes: Set<String>, state: HazardState, miles: Double) -> (bridge: Bridge, miles: Double)? {
        for hit in AheadOfMe.points(near(ctx.position, miles: miles + 0.2), ctx: { var c = ctx; c.lookaheadMiles = miles; return c }(), corridorMiles: 0.15, location: \.point)
        where abs(hit.offsetMiles) <= 0.03 + 0.05 * hit.miles {
            if !routes.isEmpty {
                if let k = RoadText.routeKey(hit.item.road, state: state) { if !routes.contains(k) { continue } }
                else if RoadText.matches("\\b(st|street|ave|avenue|co|county|c\\.?r|csah|twp|township|local|city|rd|road|fas)\\b", hit.item.road) { continue }
            }
            return (hit.item, hit.miles)
        }
        return nil
    }
}
