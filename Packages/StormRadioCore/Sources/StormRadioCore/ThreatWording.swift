import Foundation

/// How threats are worded.
public enum ThreatStyle: String, Codable, CaseIterable, Sendable {
    /// "Radar indicated tornado and quarter size hail. Confirmed tornado, reported by the public."
    case traditional
    /// "A tornado was indicated by radar, and quarter size hail was indicated by radar."
    case sentences
    /// "Tornado: radar indicated. Hail: quarter size, radar indicated."
    case tags

    public var label: String {
        switch self {
        case .traditional: return "Traditional (\"radar indicated tornado\")"
        case .sentences: return "Full sentences (\"a tornado was indicated by radar\")"
        case .tags: return "Tags (\"tornado: radar indicated\")"
        }
    }
}

/// How a particularly dangerous situation is said.
public enum PDSStyle: String, Codable, CaseIterable, Sendable {
    /// "A P D S tornado warning was issued..."
    case abbreviated
    /// "This is a particularly dangerous situation. A tornado warning was issued..."
    case spelledOut

    public var label: String { self == .abbreviated ? "\"P D S tornado warning\"" : "\"This is a particularly dangerous situation\"" }
}

/// NWS time stamps ("946 PM CDT") made speakable ("9:46 PM").
public enum TimeText {
    static let timeRe = try! NSRegularExpression(pattern: "\\b(\\d{1,2})(\\d{2}) ?([AaPp][Mm])\\b")
    static let zoneRe = try! NSRegularExpression(pattern: "(\\d{1,2}:\\d{2} [AP]M) (?:[ECMP][SD]T|AK[SD]T|H[SD]T|A[SD]T|ChST|SST|UTC)\\b")

    public static func normalize(_ s: String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in timeRe.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let h = Int(ns.substring(with: m.range(at: 1))) ?? 99
            let mm = Int(ns.substring(with: m.range(at: 2))) ?? 99
            guard (1...12).contains(h), (0...59).contains(mm) else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += "\(h):\(String(format: "%02d", mm)) \(ns.substring(with: m.range(at: 3)).uppercased())"
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return zoneRe.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1")
    }
}

/// What the SOURCE line of a warning says, in a form we can speak naturally.
public struct SourceInfo: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case radar            // "Radar indicated." / "Radar indicated rotation."
        case radarConfirmed   // "Radar confirmed tornado." (debris signature)
        case radarAndGauges   // "Radar and automated gauges."
        case reporter         // "Trained weather spotters reported baseball size hail near Duke."
        case sentence         // anything else, spoken as written
    }

    public var kind: Kind
    /// Who reported it, ready to speak: "trained weather spotters", "the public", "an N W S employee".
    public var who: String?
    /// The verb used: "reported", "confirmed", "measured"...
    public var verb: String?
    /// What came after the verb: "baseball size hail near Duke".
    public var detail: String?
    /// The whole line, made speakable.
    public var spoken: String

    static let whoTable: [String: String] = [
        "public": "the public", "the public": "the public", "nws employee": "an N W S employee", "nws employees": "N W S employees",
        "nws storm survey": "an N W S storm survey", "nws meteorologist": "an N W S meteorologist",
        "trained spotter": "a trained spotter", "spotter": "a spotter", "storm chaser": "a storm chaser",
        "emergency manager": "emergency management", "media": "the media", "fire department": "the fire department",
        "department of highways": "the highway department", "dept of highways": "the highway department",
        "911 call center": "a 9 1 1 call center", "mesonet": "a mesonet station", "asos": "an airport weather station",
        "awos": "an airport weather station", "river gauge": "a river gauge", "river gage": "a river gauge",
        "stream gauge": "a stream gauge", "co-op observer": "a co-op observer", "official nws observer": "an official N W S observer",
        "official nws obs": "an official N W S observer", "local officials": "local officials", "park ranger": "a park ranger",
        "utility company": "the utility company", "coast guard": "the coast guard",
    ]

    static let verbs = ["reported", "confirmed", "observed", "measured", "estimated", "indicated", "recorded", "showed", "detected", "noted"]

    /// Speakable "who": "Trained weather spotters" -> "trained weather spotters", "NWS employee" -> "an N W S employee".
    public static func speakableWho(_ raw: String) -> String {
        let lower = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if let w = whoTable[lower] { return w }
        return lower.replacingOccurrences(of: "nws", with: "N W S")
    }

    public static func parse(_ raw: String?) -> SourceInfo? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        while text.hasSuffix(".") { text.removeLast() }
        text = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).joined(separator: " ")
        let lower = text.lowercased()
        let spoken = Spoken.normalizeForSpeech(TimeText.normalize(text))
            .replacingOccurrences(of: "NWS", with: "N W S")
        if lower.hasPrefix("radar indicated") || lower == "radar" || lower == "doppler radar" {
            return SourceInfo(kind: .radar, spoken: spoken)
        }
        if lower.contains("radar confirmed") {
            return SourceInfo(kind: .radarConfirmed, spoken: spoken)
        }
        if lower.hasPrefix("radar and") && (lower.contains("gauge") || lower.contains("gage")) {
            return SourceInfo(kind: .radarAndGauges, spoken: spoken)
        }
        let words = text.split(separator: " ").map(String.init)
        if let vi = words.firstIndex(where: { verbs.contains($0.lowercased()) }), vi > 0, vi <= 5 {
            let subject = words[..<vi].joined(separator: " ")
            let simpleSubject = !subject.contains(where: { $0.isNumber }) && !subject.contains(",") && !subject.contains(".")
                && !subject.lowercased().hasPrefix("at ")
            if simpleSubject {
                let detail = words[(vi + 1)...].joined(separator: " ")
                return SourceInfo(kind: .reporter, who: speakableWho(subject), verb: words[vi].lowercased(),
                                  detail: detail.isEmpty ? nil : Spoken.normalizeForSpeech(TimeText.normalize(detail)), spoken: spoken)
            }
        }
        if words.count <= 5, !text.contains(where: { $0.isNumber }) {
            return SourceInfo(kind: .reporter, who: speakableWho(text), spoken: spoken)
        }
        return SourceInfo(kind: .sentence, spoken: spoken)
    }
}

extension WeatherAlert {
    /// Parsed SOURCE line.
    public var source: SourceInfo? { SourceInfo.parse(sourceText) }

    /// "Between 3 and 5 inches of rain have fallen" (flash flood warnings).
    public var rainfallSentence: String? {
        let flat = WeatherAlert.unwrap(description)
        guard let re = try? NSRegularExpression(pattern: "((?:Between|Up to|Around|About|Over|Estimated|Radar estimates)(?:[^.]|\\.(?=\\d)){0,60}?inch(?:es)? of rain (?:have|has) fallen(?: over the past \\d+ hours?)?)", options: [.caseInsensitive]),
              let m = re.firstMatch(in: flat, range: NSRange(flat.startIndex..., in: flat)),
              let r = Range(m.range(at: 1), in: flat) else { return nil }
        return String(flat[r])
    }

    /// The area named in "TORNADO EMERGENCY FOR ..." / "FLASH FLOOD EMERGENCY FOR ...", made speakable.
    public var emergencyArea: String? {
        let text = (nwsHeadline ?? "") + "\n" + description
        guard let re = try? NSRegularExpression(pattern: "(?:TORNADO|FLASH FLOOD) EMERGENCY FOR ([^.!\\n]{3,80})", options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        var area = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if area == area.uppercased() { area = area.lowercased().split(separator: " ").map { $0.capitalized }.joined(separator: " ") }
        return area
    }
}

extension AlertPhraser {
    func hailPhrase(_ h: Double) -> String { Spoken.hail(h, style: options.hailStyle) }

    /// True when the source detail already describes these threat words (so we can read it as written).
    func detailCovers(_ detail: String, _ kinds: [String]) -> Bool {
        let d = detail.lowercased()
        return kinds.allSatisfy { k in
            switch k {
            case "hail": return d.contains("hail")
            case "wind": return d.contains("wind") || d.contains("gust") || d.contains("damage") || d.contains("trees")
            default: return d.contains(k)
            }
        }
    }

    /// Threats as separate spoken sentences, in the chosen style.
    public func threatSentences(_ a: WeatherAlert) -> [String] {
        switch options.threatStyle {
        case .traditional: return traditionalThreats(a)
        case .sentences: return sentenceThreats(a)
        case .tags: return tagThreats(a)
        }
    }

    func traditionalThreats(_ a: WeatherAlert) -> [String] {
        let src = a.source
        let who = src?.kind == .reporter ? src?.who : nil
        var out: [String] = []
        guard options.sayThreatBasis else {
            var items: [String] = []
            if a.tornadoDetection != .unknown { items.append("tornado") }
            if let w = a.maxWindMPH { items.append("\(Spoken.windAdjective(w)) wind gusts") }
            if let h = a.maxHailInches { items.append(hailPhrase(h)) }
            if a.flashFloodDetection != .unknown { items.append("flash flooding") }
            return items.isEmpty ? [] : ["Threats: \(Spoken.list(items))"]
        }
        let tornadoWarned = a.tornadoDetection == .radarIndicated || a.tornadoDetection == .observed || a.tornadoDetection == .radarConfirmed

        // Hail/wind with no detection tag (tornado warnings list hail without one; SPS has none at all).
        var untagged: [String] = []
        if let w = a.maxWindMPH, a.windBasis != .radarIndicated && a.windBasis != .observed {
            untagged.append(tornadoWarned ? "\(Spoken.windAdjective(w)) wind gusts" : "wind gusts up to \(w) miles per hour")
        }
        if let h = a.maxHailInches, a.hailBasis != .radarIndicated && a.hailBasis != .observed { untagged.append(hailPhrase(h)) }
        let with = tornadoWarned && !untagged.isEmpty ? " with \(Spoken.list(untagged))" : ""

        // 1. The tornado: "Radar indicated tornado with golf ball size hail." / "Confirmed tornado, reported by the public."
        switch a.tornadoDetection {
        case .radarIndicated:
            out.append("Radar indicated tornado\(with)")
        case .observed, .radarConfirmed:
            if a.tornadoDetection == .radarConfirmed || src?.kind == .radarConfirmed {
                out.append("Radar confirmed tornado\(with)")
            } else if let w = who {
                out.append("Confirmed tornado\(with), reported by \(w)")
            } else {
                out.append("Confirmed tornado\(with)")
            }
        default: break
        }

        // 2. Observed wind / hail: read the report as written when it says what was seen.
        var observedKinds: [String] = []
        var observed: [String] = []
        if let w = a.maxWindMPH, a.windBasis == .observed { observed.append("\(Spoken.windAdjective(w)) wind gusts"); observedKinds.append("wind") }
        if let h = a.maxHailInches, a.hailBasis == .observed { observed.append(hailPhrase(h)); observedKinds.append("hail") }
        if !observed.isEmpty {
            if let s = src, s.kind == .reporter, let w = s.who, let verb = s.verb, let d = s.detail, detailCovers(d, observedKinds) {
                out.append(Spoken.capitalizeFirst("\(w) \(verb) \(d)"))
            } else if let w = who {
                out.append("Observed \(Spoken.list(observed)), reported by \(w)")
            } else {
                out.append("Observed \(Spoken.list(observed))")
            }
        }

        // 3. Radar indicated wind / hail: "Radar indicated 60 mile per hour wind gusts and quarter size hail."
        var radar: [String] = []
        if let w = a.maxWindMPH, a.windBasis == .radarIndicated { radar.append("\(Spoken.windAdjective(w)) wind gusts") }
        if let h = a.maxHailInches, a.hailBasis == .radarIndicated { radar.append(hailPhrase(h)) }
        if !radar.isEmpty { out.append("Radar indicated \(Spoken.list(radar))") }

        // 4. Untagged hazards when there's no tornado to attach them to: "Wind gusts up to 50 miles per hour and pea size hail."
        if !tornadoWarned && !untagged.isEmpty { out.append(Spoken.capitalizeFirst(Spoken.list(untagged))) }

        // 5. Tornado possible (severe thunderstorm warnings).
        if a.tornadoDetection == .possible { out.append("Tornado possible") }

        // 6. Flash flooding and rain totals.
        switch a.flashFloodDetection {
        case .radarIndicated: out.append("Radar indicated flash flooding")
        case .radarAndGauge: out.append("Radar and gauges indicate flash flooding")
        case .observed:
            if let w = who { out.append("Flash flooding is occurring, reported by \(w)") } else { out.append("Flash flooding is occurring") }
        case .possible: out.append("Flash flooding is possible")
        default: break
        }
        if a.event.contains("Flash Flood"), let rain = a.rainfallSentence { out.append(rain) }

        switch a.waterspoutDetection {
        case .observed: out.append("Observed waterspout")
        case .possible: out.append("Waterspouts possible")
        default: break
        }
        return out
    }

    func sentenceThreats(_ a: WeatherAlert) -> [String] {
        let who = a.source.flatMap { $0.kind == .reporter ? $0.who : nil }
        func verb(_ b: ThreatBasis, plural: Bool) -> String {
            guard options.sayThreatBasis else { return plural ? "are possible" : "is possible" }
            switch b {
            case .radarIndicated: return plural ? "were indicated by radar" : "was indicated by radar"
            case .radarAndGauge: return plural ? "were indicated by radar and gauges" : "was indicated by radar and gauges"
            case .observed: return (plural ? "were observed" : "was observed") + (who.map { ", reported by \($0)" } ?? "")
            case .radarConfirmed: return plural ? "were confirmed by radar" : "was confirmed by radar"
            case .possible: return plural ? "are possible" : "is possible"
            case .unknown: return plural ? "are possible" : "is possible"
            }
        }
        var out: [String] = []
        switch a.tornadoDetection {
        case .radarIndicated: out.append("A tornado was indicated by radar")
        case .observed: out.append("A tornado was observed" + (who.map { ", reported by \($0)" } ?? ""))
        case .radarConfirmed: out.append("A tornado was confirmed by radar")
        case .possible: out.append("A tornado is possible")
        default: break
        }
        var items: [(text: String, basis: ThreatBasis, plural: Bool)] = []
        if let w = a.maxWindMPH { items.append(("\(Spoken.windAdjective(w)) wind gusts", a.windBasis, true)) }
        if let h = a.maxHailInches { items.append((hailPhrase(h), a.hailBasis, false)) }
        if items.count == 2 && items[0].basis == items[1].basis {
            out.append(Spoken.capitalizeFirst("\(items[0].text) and \(items[1].text) \(verb(items[0].basis, plural: true))"))
        } else {
            for i in items { out.append(Spoken.capitalizeFirst("\(i.text) \(verb(i.basis, plural: i.plural))")) }
        }
        switch a.flashFloodDetection {
        case .unknown: break
        default: out.append(Spoken.capitalizeFirst("flash flooding \(verb(a.flashFloodDetection, plural: false))"))
        }
        if a.event.contains("Flash Flood"), let rain = a.rainfallSentence { out.append(rain) }
        if a.waterspoutDetection == .observed { out.append("A waterspout was observed") }
        if a.waterspoutDetection == .possible { out.append("Waterspouts are possible") }
        return out
    }

    func tagThreats(_ a: WeatherAlert) -> [String] {
        func basis(_ b: ThreatBasis) -> String {
            switch b {
            case .unknown: return ""
            case .radarAndGauge: return ", radar and gauge indicated"
            default: return ", " + b.rawValue.lowercased()
            }
        }
        var out: [String] = []
        if a.tornadoDetection != .unknown { out.append("Tornado: \(a.tornadoDetection.rawValue.lowercased())") }
        if let h = a.maxHailInches { out.append("Hail: \(hailPhrase(h).replacingOccurrences(of: " hail", with: ""))\(basis(a.hailBasis))") }
        if let w = a.maxWindMPH { out.append("Wind: \(w) miles per hour\(basis(a.windBasis))") }
        if a.flashFloodDetection != .unknown { out.append("Flash flooding: \(a.flashFloodDetection == .radarAndGauge ? "radar and gauge indicated" : a.flashFloodDetection.rawValue.lowercased())") }
        if a.waterspoutDetection != .unknown { out.append("Waterspout: \(a.waterspoutDetection.rawValue.lowercased())") }
        if a.event.contains("Flash Flood"), let rain = a.rainfallSentence { out.append(rain) }
        return out
    }

    /// Whether the threats wording already said who reported it.
    func threatsNamedReporter(_ a: WeatherAlert) -> Bool {
        guard let s = a.source, s.kind == .reporter else { return false }
        return a.tornadoDetection == .observed || a.hailBasis == .observed || a.windBasis == .observed || a.flashFloodDetection == .observed
    }

    /// "At 6:19 PM, a confirmed tornado was located over Kings Point, moving northeast at 15 miles per hour."
    public func situationFragment(_ a: WeatherAlert) -> String? {
        guard var p = a.situationParagraph else { return nil }
        if p.hasPrefix("* ") { p.removeFirst(2) }
        p = Spoken.firstSentence(TimeText.normalize(p))
        p = Spoken.normalizeForSpeech(p)
        // "At 2:23 PM, A severe thunderstorm..." -> "At 2:23 PM, a severe thunderstorm..."
        if let r = p.range(of: "^At [0-9:]+ [AP]M, A ", options: .regularExpression) {
            p.replaceSubrange(r, with: p[r].dropLast(2) + "a ")
        }
        return p
    }
}
