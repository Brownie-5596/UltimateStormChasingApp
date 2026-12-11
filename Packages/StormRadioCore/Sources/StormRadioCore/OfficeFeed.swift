import Foundation

/// Groups of NWS text products shown in the "NWS offices" feed.
public enum OfficeProductKind: String, CaseIterable, Codable, Sendable {
    case warnings          // TOR, SVR, FFW... (written automatically from the forecaster's warning)
    case statements        // SVS, FFS, FLS... updates to warnings
    case special           // SPS
    case shortTerm         // NOW
    case publicInfo        // PNS: damage surveys, storm summaries, records, spotter talks
    case stormReports      // LSR
    case outlook           // HWO
    case discussion        // AFD
    case watches           // WCN: counties in a tornado/severe thunderstorm watch
    case otherHazards      // winter, wind, fire weather

    public var label: String {
        switch self {
        case .warnings: return "Warnings (automated)"
        case .statements: return "Warning updates"
        case .special: return "Special weather statements"
        case .shortTerm: return "Short term forecasts"
        case .publicInfo: return "Public info & damage surveys"
        case .stormReports: return "Storm reports"
        case .outlook: return "Hazardous weather outlook"
        case .discussion: return "Forecast discussion"
        case .watches: return "Watch counties"
        case .otherHazards: return "Winter, wind & fire"
        }
    }

    public var codes: [String] {
        switch self {
        case .warnings: return ["TOR", "SVR", "FFW", "EWW", "SMW", "SQW", "DSW"]
        case .statements: return ["SVS", "FFS", "FLS", "FLW", "MWS"]
        case .special: return ["SPS"]
        case .shortTerm: return ["NOW"]
        case .publicInfo: return ["PNS"]
        case .stormReports: return ["LSR"]
        case .outlook: return ["HWO"]
        case .discussion: return ["AFD"]
        case .watches: return ["WCN"]
        case .otherHazards: return ["WSW", "NPW", "RFW", "CFW"]
        }
    }

    public static func kind(for code: String) -> OfficeProductKind? {
        let c = code.uppercased()
        return allCases.first { $0.codes.contains(c) }
    }
}

/// One product from an NWS office, as listed by the API (text loaded separately).
public struct OfficeProduct: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// "TOR", "PNS"...
    public var code: String
    /// "Tornado Warning", "Public Information Statement" (from the API).
    public var name: String
    /// Three-letter office, e.g. "OUN".
    public var office: String
    public var issued: Date
    public var text: String?
    /// Short title once the text is in ("Tornado Warning", "Damage survey: EF2", "Tornado Watch 193 cancelled").
    public var title: String?
    /// One or two sentences summing it up.
    public var summary: String?

    public init(id: String, code: String, name: String, office: String, issued: Date, text: String? = nil) {
        self.id = id
        self.code = code
        self.name = name
        self.office = office
        self.issued = issued
        self.text = text
    }

    public var kind: OfficeProductKind? { OfficeProductKind.kind(for: code) }
    public var officeName: String { NWSOffices.office(office)?.city ?? office }
    public var damageSurvey: DamageSurvey? { code == "PNS" ? text.flatMap(DamageSurvey.parse) : nil }
    /// The office's page for the latest product of this type.
    public var webPage: URL? {
        URL(string: "https://forecast.weather.gov/product.php?site=\(office)&issuedby=\(office)&product=\(code)&format=txt&version=1&glossary=0")
    }

    /// Fills `text`, `title` and `summary`.
    public mutating func setText(_ t: String) {
        text = t
        let s = OfficeFeed.summarize(code: code, text: t)
        title = s.title
        summary = s.summary
    }
}

/// A storm report from an LSR text product.
public struct LSRTextReport: Hashable, Sendable {
    public var time: String       // "0315 AM"
    public var event: String      // "Tstm Wnd Dmg"
    public var magnitude: String  // "E60 MPH", "M1.75 INCH" or ""
    public var place: String      // "2 NW Narcissa"
    public var county: String
    public var state: String
    public var source: String
    public var remarks: String

    /// "Thunderstorm wind damage 1 N Barnes, Franklin County AR (Emergency Mngr)"
    public var line: String {
        var s = OfficeFeed.eventName(event)
        if !magnitude.isEmpty { s += " \(OfficeFeed.magnitudeText(magnitude))" }
        s += " · \(place)"
        if !county.isEmpty { s += ", \(county) County \(state)" }
        if !source.isEmpty { s += " (\(source))" }
        return s
    }
}

public enum OfficeFeed {
    /// Every product code the feed knows about.
    public static var allCodes: [String] { OfficeProductKind.allCases.flatMap(\.codes) }

    // MARK: Summaries

    public static func summarize(code: String, text: String) -> (title: String?, summary: String?) {
        let c = code.uppercased()
        switch OfficeProductKind.kind(for: c) {
        case .warnings?:
            if let a = NWSTextProduct.parse(text).first {
                var parts: [String] = []
                let areas = a.areaNames.prefix(4).joined(separator: ", ")
                if !areas.isEmpty { parts.append(areas + (a.areaNames.count > 4 ? " and more" : "")) }
                if let end = a.endTime { parts.append("until \(clock(end, text: text))") }
                var summary = parts.joined(separator: " ")
                if let sit = a.situationParagraph { summary += summary.isEmpty ? Spoken.firstSentence(sit) : ". " + Spoken.firstSentence(sit) }
                var tags: [String] = []
                if a.isTornadoEmergency { tags.append("Emergency") } else if a.isPDS { tags.append("PDS") }
                if a.tornadoDetection == .observed || a.tornadoDetection == .radarConfirmed { tags.append("Observed") }
                if a.thunderstormDamage >= .considerable { tags.append(a.thunderstormDamage.spoken.capitalized) }
                let title = (tags.isEmpty ? "" : tags.joined(separator: " ") + " ") + a.event
                return (title, summary.isEmpty ? headline(text) : summary)
            }
            return (nil, headline(text))
        case .statements?:
            let alerts = NWSTextProduct.parse(text)
            var title: String?
            if let a = alerts.first, let v = a.primaryVTEC {
                let event = a.event.replacingOccurrences(of: "Severe Weather Statement", with: "Warning")
                switch v.action {
                case .can: title = "\(event) cancelled"
                case .exp: title = "\(event) expiring"
                case .con: title = "\(event) update"
                case .ext, .exa, .exb: title = "\(event) extended"
                default: title = event
                }
            }
            return (title, headline(text) ?? firstParagraph(text))
        case .otherHazards?:
            var title: String?
            if let a = NWSTextProduct.parse(text).first(where: { $0.primaryVTEC != nil }), let v = a.primaryVTEC {
                switch v.action {
                case .can: title = "\(a.event) cancelled"
                case .exp: title = "\(a.event) ending"
                case .new: title = a.event
                case .ext, .exa, .exb: title = "\(a.event) extended"
                default: title = "\(a.event) update"
                }
            }
            return (title, headline(text) ?? firstParagraph(text))
        case .special?, .shortTerm?:
            return (nil, headline(text) ?? firstParagraph(text))
        case .publicInfo?:
            if let survey = DamageSurvey.parse(text) {
                return ("Damage survey: \(survey.shortSummary)", survey.title)
            }
            return (headline(text).map { titleText($0) }, firstParagraph(text, skippingHeadline: true))
        case .stormReports?:
            let reports = lsrReports(text)
            if reports.count == 1 { return (eventName(reports[0].event), reports[0].line + (reports[0].remarks.isEmpty ? "" : ". \(reports[0].remarks)")) }
            if reports.count > 1 {
                let kinds = Array(Set(reports.map { eventName($0.event) })).sorted().prefix(4)
                return ("\(reports.count) storm reports", kinds.joined(separator: ", ") + ". " + reports[0].line)
            }
            return (nil, firstParagraph(text))
        case .outlook?:
            let hwo = HazardousWeatherOutlook.parse(text, office: "", id: "", issued: Date())
            if let seg = hwo.segments.first {
                var picked: [String] = []
                for p in seg.dayOne.map(HazardousWeatherOutlook.speakable) {
                    if !picked.isEmpty && picked.joined().count + p.count > 220 { break }
                    picked.append(p)
                }
                if let sp = seg.spotter { picked.append(HazardousWeatherOutlook.speakable(sp)) }
                return (seg.spotterActivation ? "Outlook: spotters may be needed" : nil, picked.joined(separator: " "))
            }
            return (nil, firstParagraph(text))
        case .discussion?:
            let afd = AreaForecastDiscussion.parse(text, office: "", id: "", issued: Date())
            if let s = afd.sections.first {
                let body = collapseSpaces(s.text.replacingOccurrences(of: "\n", with: " "))
                return (nil, "\(s.name.capitalized): " + String(body.prefix(260)) + (body.count > 260 ? "…" : ""))
            }
            return (nil, firstParagraph(text))
        case .watches?:
            let alerts = NWSTextProduct.parse(text)
            if let v = alerts.first?.primaryVTEC, v.significance == "A" {
                let type = v.phenomena == "TO" ? "Tornado Watch" : (v.phenomena == "SV" ? "Severe Thunderstorm Watch" : "Watch")
                let action: String
                switch v.action {
                case .new: action = "issued"
                case .can: action = "cancelled for some counties"
                case .exp: action = "expiring"
                case .ext, .exa, .exb: action = "extended"
                default: action = "update"
                }
                return ("\(type) \(v.eventNumber) \(action)", firstParagraph(text).map { titleText($0) })
            }
            return (nil, firstParagraph(text).map { titleText($0) })
        case nil:
            return (nil, headline(text) ?? firstParagraph(text))
        }
    }

    /// "9:45 PM" in the product's own time zone when it can tell, else the device's.
    static func clock(_ d: Date, text: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        let zones: [(String, String)] = [("CDT", "America/Chicago"), ("CST", "America/Chicago"), ("EDT", "America/New_York"), ("EST", "America/New_York"),
                                         ("MDT", "America/Denver"), ("MST", "America/Denver"), ("PDT", "America/Los_Angeles"), ("PST", "America/Los_Angeles")]
        if let z = zones.first(where: { text.contains(" \($0.0) ") }) { f.timeZone = TimeZone(identifier: z.1) }
        return f.string(from: d)
    }

    /// Lines of the product after the NWS header block.
    static func bodyLines(_ text: String) -> [String] {
        let lines = text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        if let i = lines.firstIndex(where: { $0.hasPrefix("National Weather Service") || $0.uppercased().hasPrefix("NATIONAL WEATHER SERVICE") }) {
            return Array(lines[(i + 1)...])
        }
        return lines
    }

    /// The "...A strong thunderstorm will impact..." headline (a paragraph that starts with "..."), unwrapped.
    public static func headline(_ text: String) -> String? {
        let body = bodyLines(text).joined(separator: "\n")
        for para in body.components(separatedBy: "\n\n") {
            let p = WeatherAlert.unwrap(para)
            guard p.hasPrefix("..."), !p.hasPrefix("...."), p.count > 6 else { continue }
            var h = p
            while h.hasPrefix(".") { h.removeFirst() }
            while h.hasSuffix(".") { h.removeLast() }
            h = collapseSpaces(h.replacingOccurrences(of: "...", with: ", "))
            guard h.count > 3 else { continue }
            return sentenceIfShouting(h)
        }
        return nil
    }

    /// First real paragraph (skips UGC lines, county lists, VTEC and time lines).
    public static func firstParagraph(_ text: String, skippingHeadline: Bool = false) -> String? {
        let body = bodyLines(text).joined(separator: "\n")
        for para in body.components(separatedBy: "\n\n") {
            let p = WeatherAlert.unwrap(para)
            if p.count < 25 { continue }
            if p.hasPrefix("/") || p.range(of: #"^[A-Z]{2}[CZ]\d{3}"#, options: .regularExpression) != nil { continue }
            if p.range(of: #"^\d{3,4} (AM|PM) [A-Z]{3,4} "#, options: .regularExpression) != nil && p.count < 50 { continue }
            if skippingHeadline && p.hasPrefix("...") { continue }
            if p.hasSuffix("-") { continue }
            var out = p
            if out.hasPrefix(".NOW...") { out = String(out.dropFirst(7)) }
            while out.hasPrefix(".") { out.removeFirst() }
            out = collapseSpaces(out.replacingOccurrences(of: "...", with: ", "))
            if out.count > 320 { out = String(out.prefix(320)) + "…" }
            return sentenceIfShouting(out)
        }
        return nil
    }

    static func collapseSpaces(_ s: String) -> String {
        var t = s
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        return t.replacingOccurrences(of: " ,", with: ",").trimmingCharacters(in: .whitespaces)
    }

    static func sentenceIfShouting(_ s: String) -> String {
        let letters = s.filter(\.isLetter)
        let upper = letters.filter(\.isUppercase).count
        return letters.count > 8 && Double(upper) / Double(letters.count) > 0.8 ? readableCase(s) : s
    }

    static let directionWords: Set<String> = ["north", "south", "east", "west", "northeast", "northwest", "southeast", "southwest",
        "northern", "southern", "eastern", "western", "northeastern", "northwestern", "southeastern", "southwestern",
        "central", "extreme", "far", "east-central", "west-central", "north-central", "south-central"]
    static let upperWords: Set<String> = ["am", "pm", "cdt", "cst", "edt", "est", "mdt", "mst", "pdt", "pst", "akdt", "akst", "hst", "nws", "spc", "noaa"]
    static let countyKeys: Set<String> = Set(CountyDirectory.all.map(\.matchKey))

    /// Sentence case for SHOUTING text that keeps county names, AM/PM and time zones readable:
    /// "...FOR SOUTHWESTERN CRAWFORD...NORTHEASTERN LE FLORE COUNTIES WILL EXPIRE AT 345 AM CDT"
    /// -> "...for southwestern Crawford...northeastern Le Flore counties will expire at 345 AM CDT".
    static func readableCase(_ s: String) -> String {
        var words = Spoken.sentenceCase(s).components(separatedBy: " ")
        func bare(_ w: String) -> String { w.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        func capitalize(_ w: String) -> String {
            guard let i = w.firstIndex(where: \.isLetter) else { return w }
            return w[..<i] + w[i...].prefix(1).uppercased() + w[i...].dropFirst()
        }
        var i = 0
        while i < words.count {
            let b = bare(words[i])
            if upperWords.contains(b) { words[i] = words[i].uppercased() }
            // A county name follows a direction word ("southwestern CRAWFORD", "northeastern LE FLORE").
            if directionWords.contains(b) {
                for len in [3, 2, 1] {
                    let last = i + len
                    guard last < words.count else { continue }
                    let phrase = words[(i + 1)...last].map(bare).joined(separator: " ")
                    if countyKeys.contains(CountyDirectory.matchKey(phrase)) {
                        for j in (i + 1)...last { words[j] = capitalize(words[j]) }
                        break
                    }
                }
            }
            i += 1
        }
        return words.joined(separator: " ")
    }

    /// "NWS DAMAGE SURVEY FOR..." / "Record rainfall" as a title (shortened).
    static func titleText(_ s: String) -> String {
        let t = s.count > 90 ? String(s.prefix(90)) + "…" : s
        return t
    }

    // MARK: Local storm report text

    /// Reports in an LSR text product (fixed columns: time, event, place, lat/lon / date, magnitude, county, state, source).
    public static func lsrReports(_ text: String) -> [LSRTextReport] {
        let lines = text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        var out: [LSRTextReport] = []
        var i = 0
        func col(_ s: String, _ a: Int, _ b: Int?) -> String {
            let chars = Array(s)
            guard a < chars.count else { return "" }
            let end = min(b ?? chars.count, chars.count)
            return String(chars[a..<end]).trimmingCharacters(in: .whitespaces)
        }
        while i < lines.count {
            let l = lines[i]
            if l.range(of: #"^\d{4} [AP]M "#, options: .regularExpression) != nil, i + 1 < lines.count,
               lines[i + 1].range(of: #"^\d\d/\d\d/\d{4}"#, options: .regularExpression) != nil {
                let l2 = lines[i + 1]
                var remarks: [String] = []
                var j = i + 2
                while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).isEmpty { j += 1 }
                while j < lines.count, lines[j].hasPrefix("    "), !lines[j].trimmingCharacters(in: .whitespaces).isEmpty {
                    remarks.append(lines[j].trimmingCharacters(in: .whitespaces))
                    j += 1
                }
                out.append(LSRTextReport(time: col(l, 0, 12), event: col(l, 12, 29), magnitude: col(l2, 12, 29), place: col(l, 29, 53),
                                         county: col(l2, 29, 48), state: col(l2, 48, 53), source: col(l2, 53, nil),
                                         remarks: remarks.joined(separator: " ")))
                i = j
                continue
            }
            i += 1
        }
        return out
    }

    static func eventName(_ e: String) -> String {
        let map = ["Tstm Wnd Dmg": "Thunderstorm wind damage", "Tstm Wnd Gst": "Thunderstorm wind gust", "Non-Tstm Wnd Gst": "Wind gust",
                   "Non-Tstm Wnd Dmg": "Wind damage", "Flash Flood": "Flash flood", "Funnel Cloud": "Funnel cloud", "Heavy Rain": "Heavy rain",
                   "Hail": "Hail", "Tornado": "Tornado", "Flood": "Flood", "Snow": "Snow", "Heavy Snow": "Heavy snow", "Lightning": "Lightning"]
        return map[e] ?? e
    }

    /// "M1.75 INCH" -> "1.75 inch (measured)", "E60 MPH" -> "60 mph (estimated)"
    static func magnitudeText(_ m: String) -> String {
        guard let first = m.first, first == "M" || first == "E" else { return m.lowercased() }
        return m.dropFirst().lowercased() + (first == "M" ? " (measured)" : " (estimated)")
    }
}
