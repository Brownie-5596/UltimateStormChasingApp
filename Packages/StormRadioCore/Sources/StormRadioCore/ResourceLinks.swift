import Foundation

/// What a link can be filled in with: where you are, your NWS office, radar and county.
public struct LinkContext: Sendable {
    public var point: GeoPoint?
    /// NWS office, e.g. "OUN".
    public var office: String?
    /// Nearest NWS radar, e.g. "KTLX".
    public var radar: String?
    /// Two-letter state, e.g. "OK".
    public var state: String?
    public var county: County?

    public init(point: GeoPoint? = nil, office: String? = nil, radar: String? = nil, state: String? = nil, county: County? = nil) {
        self.point = point
        self.office = office
        self.radar = radar
        self.state = state
        self.county = county
    }

    public init(point: GeoPoint?, info: PointInfo?) {
        self.point = point ?? info?.point
        office = info?.cwa.isEmpty == false ? info?.cwa : nil
        radar = info?.radarStation
        state = info?.state
        county = info?.countyUGC.flatMap(CountyDirectory.county(ugc:)) ?? (point ?? info?.point).flatMap(CountyDirectory.nearest(to:))
    }

    /// Placeholder values ("lat" -> "35.2200").
    public var values: [String: String] {
        var v: [String: String] = [:]
        if let p = point {
            v["lat"] = String(format: "%.4f", p.lat)
            v["lon"] = String(format: "%.4f", p.lon)
        }
        if let o = office, !o.isEmpty {
            v["office"] = o.uppercased()
            v["office_lower"] = o.lowercased()
        }
        if let r = radar, !r.isEmpty {
            v["radar"] = r.uppercased()
            v["radar3"] = String(r.uppercased().suffix(3))
        }
        if let s = state ?? county?.state {
            v["state"] = s.uppercased()
            v["state_lower"] = s.lowercased()
            if let f = CountyDirectory.stateFIPS(s) { v["state_fips"] = f }
        }
        if let c = county {
            v["county"] = c.shortName
            v["fips"] = c.fips
        }
        return v
    }
}

/// A web link, possibly with {placeholders} filled in from where you are.
public struct ResourceLink: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    /// URL with optional placeholders: {lat} {lon} {office} {office_lower} {radar} {radar3} {state} {state_lower}
    /// {state_fips} {county} {fips}.
    public var url: String
    /// Heading it is listed under.
    public var group: String

    public init(id: String = UUID().uuidString, title: String, url: String, group: String = "My links") {
        self.id = id
        self.title = title
        self.url = url
        self.group = group
    }
}

public enum ResourceLinks {
    public static let placeholders = ["lat", "lon", "office", "office_lower", "radar", "radar3", "state", "state_lower", "state_fips", "county", "fips"]

    /// Built-in links (every address was checked to load).
    public static let builtIn: [ResourceLink] = [
        ResourceLink(id: "nws-office", title: "NWS {office} office page", url: "https://www.weather.gov/{office_lower}", group: "Your NWS office"),
        ResourceLink(id: "nws-forecast", title: "Forecast for this spot", url: "https://forecast.weather.gov/MapClick.php?lat={lat}&lon={lon}", group: "Your NWS office"),
        ResourceLink(id: "nws-radar", title: "NWS radar {radar}", url: "https://radar.weather.gov/station/{radar}/standard", group: "Your NWS office"),
        ResourceLink(id: "nws-hwo", title: "Hazardous weather outlook (text)",
                     url: "https://forecast.weather.gov/product.php?site={office}&issuedby={office}&product=HWO&format=txt&version=1&glossary=0", group: "Your NWS office"),
        ResourceLink(id: "nws-lsr", title: "Local storm reports (text)",
                     url: "https://forecast.weather.gov/product.php?site={office}&issuedby={office}&product=LSR&format=txt&version=1&glossary=0", group: "Your NWS office"),
        ResourceLink(id: "nws-pns", title: "Damage surveys & public information statements",
                     url: "https://forecast.weather.gov/product.php?site={office}&issuedby={office}&product=PNS&format=txt&version=1&glossary=0", group: "Your NWS office"),
        ResourceLink(id: "spc-outlook", title: "SPC convective outlooks", url: "https://www.spc.noaa.gov/products/outlook/", group: "Storm Prediction Center"),
        ResourceLink(id: "spc-md", title: "SPC mesoscale discussions", url: "https://www.spc.noaa.gov/products/md/", group: "Storm Prediction Center"),
        ResourceLink(id: "spc-watch", title: "SPC watches", url: "https://www.spc.noaa.gov/products/watch/", group: "Storm Prediction Center"),
        ResourceLink(id: "spc-reports", title: "SPC storm reports today", url: "https://www.spc.noaa.gov/climo/reports/today.html", group: "Storm Prediction Center"),
        ResourceLink(id: "spc-meso", title: "SPC mesoanalysis", url: "https://www.spc.noaa.gov/exper/mesoanalysis/", group: "Storm Prediction Center"),
        ResourceLink(id: "spc-href", title: "SPC HREF ensemble", url: "https://www.spc.noaa.gov/exper/href/", group: "Storm Prediction Center"),
        ResourceLink(id: "cod-satrad", title: "College of DuPage satellite & radar", url: "https://weather.cod.edu/satrad/", group: "Radar, satellite & models"),
        ResourceLink(id: "pivotal", title: "Pivotal Weather models", url: "https://www.pivotalweather.com/", group: "Radar, satellite & models"),
        ResourceLink(id: "iem-lsr", title: "IEM storm report map", url: "https://mesonet.agron.iastate.edu/lsr/", group: "Reports & spotters"),
        ResourceLink(id: "spotternetwork", title: "SpotterNetwork", url: "https://www.spotternetwork.org/", group: "Reports & spotters"),
        ResourceLink(id: "broadcastify-state", title: "Broadcastify scanners in {state}", url: "https://www.broadcastify.com/listen/stid/{state_fips}", group: "Scanners"),
        ResourceLink(id: "openmhz", title: "OpenMHz (city trunked radio systems)", url: "https://openmhz.com/", group: "Scanners"),
    ]

    /// Fills in the placeholders. Nil when the link needs something that isn't known yet (e.g. no location).
    public static func resolve(_ link: ResourceLink, _ ctx: LinkContext) -> URL? {
        guard let s = fill(link.url, ctx.values, encode: true) else { return nil }
        return URL(string: s)
    }

    /// Title with placeholders filled in ("NWS {office} office page" -> "NWS OUN office page"); unknown ones are dropped.
    public static func title(_ link: ResourceLink, _ ctx: LinkContext) -> String {
        let v = ctx.values
        var t = link.title
        for p in placeholders { t = t.replacingOccurrences(of: "{\(p)}", with: v[p] ?? "") }
        return t.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Characters left alone in the fixed parts of a link (existing %-escapes stay as they are).
    static let literalAllowed = CharacterSet.urlQueryAllowed.union(.urlPathAllowed).union(CharacterSet(charactersIn: "%#?&=:/+"))
    /// Characters left alone in a filled-in value.
    static let valueAllowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?#+/"))

    static func fill(_ template: String, _ values: [String: String], encode: Bool) -> String? {
        func lit(_ s: Substring) -> String { encode ? (String(s).addingPercentEncoding(withAllowedCharacters: literalAllowed) ?? String(s)) : String(s) }
        var out = ""
        var rest = Substring(template.trimmingCharacters(in: .whitespacesAndNewlines))
        while let open = rest.firstIndex(of: "{") {
            out += lit(rest[..<open])
            guard let close = rest[open...].firstIndex(of: "}") else { out += lit(rest[open...]); return out }
            let name = String(rest[rest.index(after: open)..<close])
            if placeholders.contains(name) {
                guard let v = values[name] else { return nil }
                out += encode ? (v.addingPercentEncoding(withAllowedCharacters: valueAllowed) ?? v) : v
            } else {
                out += lit(rest[open...close])
            }
            rest = rest[rest.index(after: close)...]
        }
        return out + lit(rest)
    }

    /// Iowa Environmental Mesonet page for one warning: polygon, text, storm reports and updates.
    public static func iemEventPage(_ alert: WeatherAlert) -> URL? {
        guard let v = alert.primaryVTEC, v.eventNumber > 0 else { return nil }
        let date = v.begin ?? alert.issuedTime ?? alert.sent ?? Date()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let year = cal.component(.year, from: date)
        let office = v.office.count == 3 ? "K" + v.office : v.office
        return URL(string: "https://mesonet.agron.iastate.edu/vtec/?wfo=\(office)&phenomena=\(v.phenomena)&significance=\(v.significance)&eventid=\(String(format: "%04d", v.eventNumber))&year=\(year)")
    }
}
