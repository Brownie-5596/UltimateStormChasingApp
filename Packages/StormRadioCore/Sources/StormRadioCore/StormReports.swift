import Foundation

/// A storm report from any source, normalized.
public struct StormReport: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var source: ReportSource
    public var category: ReportCategory
    /// What was reported, lowercased for speech ("hail", "tornado", "thunderstorm wind damage").
    public var typeText: String
    public var magnitude: Double?
    public var unit: String?
    /// true = measured, false = estimated, nil = unknown.
    public var measured: Bool?
    /// Who reported it ("Trained Spotter", "NWS Employee", a SpotterNetwork name...).
    public var reporter: String?
    /// "2 ENE Mcintyre"
    public var place: String?
    public var county: String?
    public var state: String?
    public var remark: String?
    public var point: GeoPoint
    /// When the event happened.
    public var eventTime: Date
    /// When the report was released (LSR product time). nil if the source doesn't say.
    public var releasedTime: Date?
    public var office: String?

    public init(id: String, source: ReportSource, category: ReportCategory, typeText: String, magnitude: Double? = nil, unit: String? = nil,
                measured: Bool? = nil, reporter: String? = nil, place: String? = nil, county: String? = nil, state: String? = nil,
                remark: String? = nil, point: GeoPoint, eventTime: Date, releasedTime: Date? = nil, office: String? = nil) {
        self.id = id
        self.source = source
        self.category = category
        self.typeText = typeText
        self.magnitude = magnitude
        self.unit = unit
        self.measured = measured
        self.reporter = reporter
        self.place = place
        self.county = county
        self.state = state
        self.remark = remark
        self.point = point
        self.eventTime = eventTime
        self.releasedTime = releasedTime
        self.office = office
    }

    /// Minutes between the event and its release (nil when unknown).
    public var delayMinutes: Int? {
        releasedTime.map { Spoken.minutesBetween(eventTime, $0) }
    }

    /// The magnitude is how far you could see (blowing snow, dust), not an amount.
    public var isVisibility: Bool {
        let u = (unit ?? "").uppercased()
        return u.hasPrefix("MILE") || u == "MI" || u == "MI."
    }

    /// A wind speed in mph (knots converted). nil for anything that isn't wind.
    public var windMph: Double? {
        guard category == .windGust, let m = magnitude else { return nil }
        let u = (unit ?? "").uppercased()
        return u.contains("KT") || u.contains("KNOT") ? m * Geo.mphPerKnot : m
    }

    /// Steady wind, not a gust ("HIGH SUST WINDS").
    public var isSustainedWind: Bool { category == .windGust && typeText.contains("sustained") }

    /// "6.5", "0.25", "12": two decimals at most, no trailing zeros.
    public static func number(_ v: Double) -> String {
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// Too little to measure (feeds send a trace as 0.0001).
    public var isTrace: Bool {
        guard let m = magnitude, !isVisibility else { return false }
        if category == .snow, typeText.contains("snow") { return m < 0.05 }
        return (category == .snow || category == .heavyRain) && m < 0.005
    }

    /// The amount with its unit: "6.5 in", "61 mph", "visibility 0.25 mi". nil when the report has no number.
    public var amountText: String? {
        guard let m = magnitude else { return nil }
        if let w = windMph { return "\(Int(w.rounded())) mph" }
        if isTrace { return "trace" }
        if isVisibility { return "visibility \(Self.number(m)) mi" }
        switch category {
        case .hail, .snow, .heavyRain: return "\(Self.number(m)) in"
        default: return [Self.number(m), unit?.lowercased() ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    /// What it is, short, for lists and map labels: "Snow, 6.5 in", "Blizzard", "Freezing rain, 0.25 in",
    /// "1.75\" hail", "61 mph gust", "Blowing snow, visibility 0.25 mi".
    public var shortTitle: String {
        if category == .hail, let m = magnitude { return String(format: "%.2f\" hail", m) }
        if let w = windMph { return "\(Int(w.rounded())) mph \(isSustainedWind ? "sustained wind" : "gust")" }
        switch category {
        case .snow, .heavyRain, .other:
            let name = typeText.isEmpty ? category.label : Spoken.capitalizeFirst(typeText)
            return amountText.map { "\(name), \($0)" } ?? name
        default: return category.label
        }
    }

    public var webLink: URL? {
        switch source {
        case .nwsLSR:
            return URL(string: "https://mesonet.agron.iastate.edu/lsr/")
        case .spotterNetwork:
            return URL(string: "https://www.spotternetwork.org/")
        case .mping:
            return URL(string: "https://mping.ou.edu/")
        }
    }
}

public enum ReportParsers {
    // MARK: NWS LSR via Iowa Environmental Mesonet GeoJSON

    struct LSRCollection: Decodable { var features: [LSRFeature] }
    struct LSRFeature: Decodable {
        var properties: LSRProps
        var geometry: GeoJSONGeometry?
    }
    struct LSRProps: Decodable {
        var wfo: String?
        var typetext: String?
        var magnitude: LooseString?
        var magf: Double?
        var unit: String?
        var qualifier: String?
        var city: String?
        var county: String?
        var state: String?
        var source: String?
        var remark: String?
        var valid: String?
        var lat: Double?
        var lon: Double?
        var product_id: String?
    }

    public static func lsrCategory(_ type: String) -> ReportCategory {
        let t = type.uppercased()
        if t.contains("TORNADO") || t.contains("WATERSPOUT") { return .tornado }
        if t.contains("FUNNEL") { return .funnelCloud }
        if t.contains("WALL CLOUD") { return .wallCloud }
        if t.contains("HAIL") { return .hail }
        if t.contains("WND GST") || t.contains("WIND GUST") || t.contains("MARINE TSTM WIND") || t.contains("SUST WIND") { return .windGust }
        if t.contains("WND DMG") || t.contains("WIND DAMAGE") || t == "DAMAGE" || t.contains("DOWNBURST") { return .windDamage }
        if t.contains("FLASH FLOOD") { return .flashFlood }
        if t.contains("FLOOD") { return .flood }
        // Winter types before rain: "FREEZING RAIN" is ice, not heavy rain.
        if t.contains("SNOW") || t.contains("ICE") || t.contains("SLEET") || t.contains("FREEZING") || t.contains("BLIZZARD") { return .snow }
        if t.contains("RAIN") { return .heavyRain }
        return .other
    }

    static func lsrSpokenType(_ t: String) -> String {
        let map: [String: String] = [
            "TSTM WND GST": "thunderstorm wind gust", "NON-TSTM WND GST": "non-thunderstorm wind gust",
            "TSTM WND DMG": "thunderstorm wind damage", "NON-TSTM WND DMG": "wind damage",
            "MARINE TSTM WIND": "marine thunderstorm wind", "FUNNEL CLOUD": "funnel cloud",
            "HIGH SUST WINDS": "high sustained winds",
        ]
        return map[t.uppercased()] ?? t.lowercased()
    }

    /// "&&" is only the end mark of the NWS text product.
    static func lsrRemark(_ s: String?) -> String? {
        guard var t = s?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        while t.hasSuffix("&&") { t = String(t.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines) }
        return t.isEmpty ? nil : t
    }

    public static func parseLSR(_ data: Data) throws -> [StormReport] {
        let col = try JSONDecoder().decode(LSRCollection.self, from: data)
        return col.features.compactMap { f in
            let p = f.properties
            guard let type = p.typetext, let valid = WxDate.iso(p.valid) else { return nil }
            let pt = f.geometry?.point ?? (p.lat.flatMap { la in p.lon.map { GeoPoint(lat: la, lon: $0) } })
            guard let point = pt else { return nil }
            let released = p.product_id.flatMap { WxDate.compact($0) }
            let mag = p.magf ?? p.magnitude?.value.flatMap(Double.init)
            let id = "LSR|\(p.product_id ?? "")|\(p.valid ?? "")|\(type)|\(point.lat),\(point.lon)"
            return StormReport(
                id: id, source: .nwsLSR, category: lsrCategory(type), typeText: lsrSpokenType(type),
                magnitude: (mag ?? 0) > 0 ? mag : nil, unit: p.unit,
                measured: p.qualifier.map { $0.uppercased() == "M" },
                reporter: p.source, place: p.city, county: p.county, state: p.state, remark: lsrRemark(p.remark),
                point: point, eventTime: valid, releasedTime: released, office: p.wfo)
        }
    }

    // MARK: SpotterNetwork placefile (https://www.spotternetwork.org/feeds/reports.txt)

    public static func spotterNetworkCategory(_ type: String) -> ReportCategory {
        let t = type.lowercased()
        if t.contains("tornado") { return .tornado }
        if t.contains("funnel") { return .funnelCloud }
        if t.contains("wall cloud") || t.contains("rotation") { return .wallCloud }
        if t.contains("hail") { return .hail }
        if t.contains("damage") { return .windDamage }
        if t.contains("wind") { return .windGust }
        if t.contains("flash flood") { return .flashFlood }
        if t.contains("flood") { return .flood }
        if ["snow", "ice", "freezing", "blizzard", "sleet", "whiteout", "winter"].contains(where: t.contains) { return .snow }
        if t.contains("rain") { return .heavyRain }
        return .other
    }

    public static func parseSpotterNetwork(_ text: String) -> [StormReport] {
        var out: [StormReport] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("icon:") else { continue }
            let body = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let q1 = body.firstIndex(of: "\"") else { continue }
            let nums = body[..<q1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard nums.count >= 2, let lat = Double(nums[0]), let lon = Double(nums[1]) else { continue }
            var label = String(body[body.index(after: q1)...])
            if label.hasSuffix("\"") { label.removeLast() }
            let lines = label.components(separatedBy: "\\n").map { $0.trimmingCharacters(in: .whitespaces) }
            var fields: [String: String] = [:]
            var typeLine: String?
            var bare: [String] = []     // lines without a name, like "60 mph [Measured]"
            for l in lines {
                if let c = l.range(of: ":") {
                    let k = l[..<c.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
                    let v = l[c.upperBound...].trimmingCharacters(in: .whitespaces)
                    fields[k] = v
                } else if typeLine == nil, !l.isEmpty {
                    typeLine = l
                } else if !l.isEmpty {
                    bare.append(l)
                }
            }
            guard let type = typeLine, let timeStr = fields["time"], let time = WxDate.spaced(timeStr) else { continue }
            let cat = spotterNetworkCategory(type)
            var mag: Double?
            var unit: String?
            if let size = fields["size"] ?? fields["hail size"], let v = firstNumber(size) { mag = v; unit = "Inch" }
            if let w = fields["wind"] ?? fields["wind speed"] ?? fields["speed"] ?? fields["gust"], let v = firstNumber(w) { mag = v; unit = "MPH" }
            var measured: Bool?
            for l in bare {
                let low = l.lowercased()
                guard let v = firstNumber(low) else { continue }
                if mag == nil {
                    if low.contains("mph") { mag = v; unit = "MPH" }
                    else if low.contains("inch") || low.contains("\"") { mag = v; unit = "Inch" }
                }
                if low.contains("[measured]") { measured = true } else if low.contains("[estimated]") { measured = false }
            }
            let notes = fields["notes"] ?? fields["comments"]
            if mag == nil, let n = notes {
                // Only a number with its unit counts: "2 miles west of town" isn't 2 inch hail.
                if cat == .hail, let v = number(in: n, before: ["inch", "in.", "in ", "\""]), v < 8 { mag = v; unit = "Inch" }
                if cat == .windGust, let v = number(in: n, before: ["mph", "miles per hour"]), v >= 30 { mag = v; unit = "MPH" }
            }
            out.append(StormReport(
                id: "SN|\(lat),\(lon)|\(timeStr)|\(type)", source: .spotterNetwork, category: cat, typeText: type.lowercased(),
                magnitude: (mag ?? 0) > 0 ? mag : nil, unit: unit, measured: measured, reporter: fields["reported by"],
                remark: notes?.isEmpty == true || notes?.lowercased() == "none" ? nil : notes,
                point: GeoPoint(lat: lat, lon: lon), eventTime: time, releasedTime: nil))
        }
        return out
    }

    /// The first number followed right away by one of `units` ("wind gusts of 60 MPH" → 60).
    static func number(in s: String, before units: [String]) -> Double? {
        var rest = Substring(s.lowercased() + " ")
        while let start = rest.firstIndex(where: \.isNumber) {
            // Include a leading point: ".75 inch".
            var from = start
            if start > rest.startIndex, rest[rest.index(before: start)] == "." { from = rest.index(before: start) }
            let end = rest[start...].firstIndex { !($0.isNumber || $0 == ".") } ?? rest.endIndex
            let after = rest[end...].drop { $0 == " " || $0 == "-" }
            if units.contains(where: { after.hasPrefix($0) }), let v = Double(rest[from..<end]) { return v }
            rest = rest[end...]
        }
        return nil
    }

    static func firstNumber(_ s: String) -> Double? {
        var current = ""
        for ch in s {
            if ch.isNumber || (ch == "." && !current.contains(".")) { current.append(ch) }
            else if !current.isEmpty { break }
        }
        if current == "." { return nil }
        return Double(current)
    }

    // MARK: mPING (https://mping.ou.edu/mping/api/v2/reports, needs an API token)

    struct MPingPage: Decodable {
        var results: [MPingReport]?
        var next: String?
    }
    struct MPingReport: Decodable {
        var id: Int?
        var obtime: String?
        var category: String?
        var description: String?
        var geom: GeoJSONGeometry?
    }

    public static func mpingCategory(_ category: String, _ description: String) -> ReportCategory {
        let c = category.lowercased(), d = description.lowercased()
        if c.contains("winter") { return .snow }                 // "Winter Weather Impacts": closed roads, damage from ice
        if c.contains("visibility") { return d.contains("snow") ? .snow : .other }
        if c.contains("tornado") { return d.contains("funnel") ? .funnelCloud : .tornado }
        if c.contains("hail") { return .hail }
        if c.contains("wind") { return .windDamage }
        if c.contains("flood") { return d.contains("flash") ? .flashFlood : .flood }
        if c.contains("rain") || c.contains("snow") {
            return ["snow", "ice", "sleet", "freezing", "graupel"].contains(where: d.contains) ? .snow : .heavyRain
        }
        return .other
    }

    /// "Rain/Snow" is mPING's name for every kind of precipitation, so only what fell is said ("snow and/or graupel").
    static func mpingTypeText(_ category: String, _ description: String) -> String {
        let c = category.lowercased(), d = description.lowercased()
        if d.isEmpty { return c }
        return c.contains("rain") && c.contains("snow") ? d : "\(c), \(d)"
    }

    public static func parseMPing(_ data: Data) throws -> [StormReport] {
        let page = try JSONDecoder().decode(MPingPage.self, from: data)
        return (page.results ?? []).compactMap { r in
            guard let cat = r.category, let t = WxDate.iso(r.obtime), let p = r.geom?.point else { return nil }
            guard cat.lowercased() != "test" else { return nil }
            let desc = r.description ?? ""
            let category = mpingCategory(cat, desc)
            var mag: Double?
            var unit: String?
            if category == .hail, let open = desc.firstIndex(of: "("), let v = firstNumber(String(desc[open...])) { mag = v; unit = "Inch" }
            return StormReport(
                id: "MP|\(r.id.map(String.init) ?? "\(t)|\(p.lat),\(p.lon)")", source: .mping, category: category,
                typeText: mpingTypeText(cat, desc),
                magnitude: mag, unit: unit, reporter: "mPING user", point: p, eventTime: t, releasedTime: nil)
        }
    }
}

// MARK: - Report wording

public struct ReportPhraser {
    public var settings: ReportSettings
    public var phrasing: PhraseOptions

    public init(settings: ReportSettings, phrasing: PhraseOptions) {
        self.settings = settings
        self.phrasing = phrasing
    }

    static let reporterWords: [String: String] = [
        "trained spotter": "a trained spotter", "public": "the public", "nws employee": "an N W S employee",
        "emergency mngr": "emergency management", "emergency manager": "emergency management", "law enforcement": "law enforcement",
        "storm chaser": "a storm chaser", "broadcast media": "broadcast media", "mesonet": "a mesonet station",
        "asos": "an A S O S station", "awos": "an A W O S station", "asos/awos": "an airport weather station",
        "official nws obse": "an official N W S observer", "official nws obs": "an official N W S observer",
        "911 call center": "a 9 1 1 call center", "social media": "social media", "amateur radio": "amateur radio",
        "fire dept/rescue": "fire and rescue", "co-op observer": "a co-op observer", "cocorahs": "a CoCoRaHS observer",
        "other federal": "a federal agency", "nws storm survey": "an N W S storm survey", "buoy": "a buoy",
        "mping user": "an M ping user", "dept of highways": "the highway department",
    ]

    public func reporterPhrase(_ r: StormReport) -> String? {
        guard let rep = r.reporter, !rep.isEmpty else { return nil }
        if r.source == .spotterNetwork { return "spotter \(rep)" }
        return Self.reporterWords[rep.lowercased()] ?? rep.lowercased()
    }

    func whatPhrase(_ r: StormReport) -> String {
        switch r.category {
        case .hail:
            if let m = r.magnitude { return Spoken.hail(m, style: phrasing.hailStyle) }
            return "hail"
        case .windGust:
            if let w = r.windMph {
                let mph = Int(w.rounded())
                return r.isSustainedWind ? "sustained winds of \(mph) miles per hour" : "a \(mph) mile per hour wind gust"
            }
            return r.isSustainedWind ? "high sustained winds" : "a damaging wind gust"
        case .tornado:
            return r.typeText.contains("waterspout") ? "a waterspout" : "a tornado"
        case .funnelCloud: return "a funnel cloud"
        case .wallCloud: return r.typeText.contains("rotat") ? "a rotating wall cloud" : "a wall cloud"
        case .heavyRain, .snow:
            if let m = r.magnitude {
                if r.isVisibility { return "\(r.typeText) with visibility \(Self.spokenMiles(m))" }
                if r.isTrace { return "a trace of \(r.typeText)" }
                return "\(Self.spokenAmount(m)) of \(r.typeText)"
            }
            return r.typeText
        case .windDamage:
            return r.typeText.contains("damage") ? r.typeText : "wind damage"
        default:
            return r.typeText
        }
    }

    /// "29 inches", "1 and a half inches", "quarter inch".
    static func spokenAmount(_ inches: Double) -> String {
        let s = Spoken.inches(inches)
        return inches > 1 && s.hasSuffix(" inch") ? s + "es" : s
    }

    /// "a quarter mile", "half a mile", "0.1 miles", "3 miles".
    static func spokenMiles(_ m: Double) -> String {
        switch m {
        case 0.25: return "a quarter mile"
        case 0.5: return "half a mile"
        case 0.75: return "three quarters of a mile"
        case 1: return "1 mile"
        default: return "\(StormReport.number(m)) miles"
        }
    }

    public func title(_ r: StormReport, from ref: GeoPoint?) -> String {
        var t = r.shortTitle
        if let ref = ref {
            let d = Geo.distanceMiles(ref, r.point)
            t += " · \(Int(d.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: ref, to: r.point)))"
        }
        return t
    }

    /// "Spotter Network report. At 6:05, a trained spotter reported golf ball size hail 3 miles southwest of Moore, 7 miles to your north."
    public func compose(_ r: StormReport, from ref: GeoPoint?, now: Date, timeZone: TimeZone = .current) -> String {
        var s: [String] = []
        let ago = Spoken.minutesBetween(r.eventTime, now)
        let clock = Spoken.clock(r.eventTime, use24Hour: phrasing.use24Hour, sayAMPM: phrasing.sayAMPM, timeZone: timeZone)
        let delayed = (r.delayMinutes ?? 0) >= settings.delayedNoteMinutes

        if settings.saySource {
            s.append((delayed ? "Delayed " : "") + r.source.spoken)
        } else if delayed {
            s.append("Delayed report")
        }

        var time = ""
        if delayed { time = "At \(clock), \(Spoken.duration(minutes: max(ago, 0))) ago, " }
        else if ago >= 5 { time = "At \(clock), " }

        var verb = "reported"
        if r.category == .windGust, let m = r.measured { verb = m ? "measured" : "estimated" }
        let what = whatPhrase(r)
        var place = ""
        if let p = r.place, !p.isEmpty {
            let spokenPlace = Spoken.lsrPlace(p)
            place = spokenPlace.contains(" of ") ? " \(spokenPlace)" : " near \(spokenPlace)"
        }
        var rel = ""
        if let ref = ref {
            let d = Geo.distanceMiles(ref, r.point)
            rel = d < 1 ? ", at your location" : ", \(Spoken.distance(d)) to your \(Compass.name(for: Geo.bearing(from: ref, to: r.point), style: phrasing.compass))"
        }
        let core: String
        if settings.sayReporter, let who = reporterPhrase(r) {
            core = "\(who) \(verb) \(what)\(place)\(rel)"
        } else {
            core = "\(what) \(what.hasPrefix("sustained winds") || what.hasPrefix("high sustained winds") ? "were" : "was") \(verb)\(place)\(rel)"
        }
        s.append(time.isEmpty ? Spoken.capitalizeFirst(core) : time + core)
        if settings.sayRemarks, let rem = r.remark, !rem.isEmpty { s.append("Remarks: " + Spoken.normalizeForSpeech(TimeText.normalize(rem))) }
        return Spoken.joinSentences(s)
    }
}
