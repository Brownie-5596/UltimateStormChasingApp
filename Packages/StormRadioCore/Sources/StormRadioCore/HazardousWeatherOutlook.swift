import Foundation

/// NWS Hazardous Weather Outlook (HWO): the local office's "what to watch for today and this week",
/// including whether storm spotters may be activated.
public struct HazardousWeatherOutlook: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var office: String
    public var issued: Date
    public var rawText: String
    /// One per area the office writes separately (each has its own zone list).
    public var segments: [Segment]

    public struct Segment: Codable, Hashable, Sendable {
        /// Zone and county codes this part covers ("OKZ049", "ARZ001"...).
        public var ugc: [String]
        /// "This Hazardous Weather Outlook is for central Illinois..."
        public var forArea: String?
        /// "Tonight", "This Afternoon and Tonight".
        public var dayOnePeriod: String?
        public var dayOne: [String]
        /// "Monday through Saturday".
        public var laterPeriod: String?
        public var later: [String]
        /// "Spotter activation is not anticipated tonight."
        public var spotter: String?

        /// True when the office says spotters may be needed (not "not expected"/"not anticipated").
        public var spotterActivation: Bool { HazardousWeatherOutlook.spotterActivationExpected(spotter) }
    }

    public var link: URL? {
        URL(string: "https://forecast.weather.gov/product.php?site=\(office)&issuedby=\(office)&product=HWO&format=txt&version=1&glossary=0")
    }

    /// The part covering any of these zone/county codes (your NWS zone and county), else the first part.
    public func segment(for codes: Set<String>) -> Segment? {
        segments.first { !Set($0.ugc).isDisjoint(with: codes) } ?? segments.first
    }

    // MARK: Parsing

    public static func parse(_ text: String, office: String, id: String, issued: Date) -> HazardousWeatherOutlook {
        let body = text.replacingOccurrences(of: "\r", with: "")
        var segments: [Segment] = []
        for chunk in body.components(separatedBy: "$$") {
            if let s = parseSegment(chunk) { segments.append(s) }
        }
        return HazardousWeatherOutlook(id: id, office: office, issued: issued, rawText: text, segments: segments)
    }

    static func isUGCLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasSuffix("-"), t.count >= 4 else { return false }
        return t.allSatisfy { $0.isUppercase || $0.isNumber || $0 == "-" || $0 == ">" }
    }

    static func parseSegment(_ chunk: String) -> Segment? {
        let lines = chunk.components(separatedBy: "\n")
        var ugcLines: [String] = []
        var i = 0
        while i < lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if ugcLines.isEmpty {
                if t.count >= 6, t.prefix(2).allSatisfy(\.isUppercase), "CZ".contains(Array(t)[2]), Array(t)[3].isNumber, isUGCLine(t) {
                    ugcLines.append(t)
                }
            } else if isUGCLine(t) {
                ugcLines.append(t)
            } else {
                break
            }
            i += 1
        }
        // Sections: ".DAY ONE...Tonight." / ".DAYS TWO THROUGH SEVEN...Monday through Saturday." / ".SPOTTER INFORMATION STATEMENT..."
        var sections: [(name: String, period: String, lines: [String])] = []
        var intro: [String] = []
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t == "&&" { break }
            if t.hasPrefix("."), !t.hasPrefix("..."), let dots = t.range(of: "...") {
                let name = String(t[t.index(after: t.startIndex)..<dots.lowerBound]).uppercased().trimmingCharacters(in: .whitespaces)
                var period = String(t[dots.upperBound...]).trimmingCharacters(in: .whitespaces)
                while period.hasSuffix(".") { period.removeLast() }
                sections.append((name, period, []))
            } else if sections.isEmpty {
                intro.append(line)
            } else {
                sections[sections.count - 1].lines.append(line)
            }
        }
        guard !sections.isEmpty else { return nil }

        var seg = Segment(ugc: NWSTextProduct.expandUGC(ugcLines), forArea: nil, dayOnePeriod: nil, dayOne: [], laterPeriod: nil, later: [], spotter: nil)
        seg.forArea = ProductText.paragraphs(intro.joined(separator: "\n")).first { $0.lowercased().contains("outlook is for") }
        for s in sections {
            var text = s.lines.joined(separator: "\n")
            // Some offices put the spotter statement inside day one ("SPOTTER AND EMERGENCY MANAGEMENT ACTION STATEMENT...").
            if let r = text.range(of: #"SPOTTER[A-Z ]*STATEMENT\.\.\."#, options: [.regularExpression, .caseInsensitive]) {
                let after = String(text[r.upperBound...])
                let statement = ProductText.paragraphs(after).first
                if seg.spotter == nil { seg.spotter = statement }
                text = String(text[..<r.lowerBound])
            }
            let paras = cleanParagraphs(text)
            if s.name.hasPrefix("DAY ONE") {
                seg.dayOnePeriod = s.period.isEmpty ? nil : s.period
                seg.dayOne = paras
            } else if s.name.hasPrefix("DAYS TWO") || s.name.hasPrefix("DAY TWO") {
                seg.laterPeriod = s.period.isEmpty ? nil : s.period
                seg.later = paras
            } else if s.name.contains("SPOTTER") {
                seg.spotter = paras.first ?? seg.spotter
            }
        }
        return seg
    }

    /// "RISK...", "MONDAY through WEDNESDAY..." at the start of a line.
    static func isLabelLine(_ t: String) -> Bool {
        t.range(of: #"^[A-Z]{2,}[A-Za-z ]*\.\.\."#, options: .regularExpression) != nil
    }

    static func isShoutedLine(_ t: String) -> Bool {
        let letters = t.filter(\.isLetter)
        return letters.count >= 3 && t.count < 60 && letters.allSatisfy(\.isUppercase) && !t.hasSuffix("...")
    }

    static func cleanParagraphs(_ text: String) -> [String] {
        // Each "LABEL...value" line and each shouted heading ("POOR VISIBILITY.") is its own paragraph.
        var lines: [String] = []
        var afterHeading = false
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if isLabelLine(t) || isShoutedLine(t) || afterHeading { lines.append("") }
            afterHeading = isShoutedLine(t)
            lines.append(line)
        }
        return ProductText.paragraphs(lines.joined(separator: "\n")).filter { p in
            let l = p.lowercased()
            let bare = l.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            return !l.contains("weather.gov/") && !l.contains("http") && !l.contains("graphical version")
                && bare != "discussion" && bare != "extended discussion"
        }
    }

    /// "MONDAY through WEDNESDAY" -> "Monday through Wednesday".
    static func calm(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false).map { w -> String in
            let letters = w.filter(\.isLetter)
            guard letters.count >= 2, letters.allSatisfy(\.isUppercase) else { return String(w) }
            return w.prefix(1) + w.dropFirst().lowercased()
        }.joined(separator: " ")
    }

    /// Reads a spotter statement: "Spotter activation is not anticipated" -> false, "may be needed this afternoon" -> true.
    public static func spotterActivationExpected(_ statement: String?) -> Bool {
        guard let s = statement?.lowercased(), !s.isEmpty else { return false }
        let negative = ["not expected", "not anticipated", "not requested", "not be needed", "not needed", "not likely",
                        "unlikely", "no spotter", "not be required", "not required", "not currently"]
        if negative.contains(where: { s.contains($0) }) { return false }
        return s.contains("activation") || s.contains("spotters")
    }

    // MARK: Speech

    /// "Poor visibility. Risk, limited." — the outlook's "LABEL...value" style read naturally.
    static func speakable(_ p: String) -> String {
        var s = p
        for label in ["EXTENDED DISCUSSION...", "DISCUSSION..."] where s.hasPrefix(label) { s = String(s.dropFirst(label.count)) }
        s = s.trimmingCharacters(in: .whitespaces)
        // Shouted headings ("POOR VISIBILITY.") read better in normal case.
        let letters = s.filter(\.isLetter)
        if !letters.isEmpty, letters.allSatisfy(\.isUppercase) {
            s = s.lowercased().prefix(1).uppercased() + s.lowercased().dropFirst()
        } else if isLabelLine(s), let r = s.range(of: "...") {
            // "RISK...Limited." -> "Risk, Limited."
            s = calm(String(s[..<r.lowerBound])) + ", " + s[r.upperBound...]
        }
        s = s.replacingOccurrences(of: "...", with: ", ")
        return Spoken.normalizeForSpeech(s.trimmingCharacters(in: .whitespaces))
    }

    /// Everything for your area, for the "Read" button.
    public func spoken(for codes: Set<String>, officeName: String) -> String {
        guard let seg = segment(for: codes) else {
            return "The hazardous weather outlook from the National Weather Service in \(officeName) has no details."
        }
        var parts = ["Hazardous weather outlook from the National Weather Service in \(officeName)."]
        parts.append("Day one\(seg.dayOnePeriod.map { ", \($0.lowercased())" } ?? "").")
        parts += seg.dayOne.map(Self.speakable)
        if let sp = seg.spotter { parts.append(Self.speakable(sp)) }
        if !seg.later.isEmpty {
            parts.append("Days two through seven\(seg.laterPeriod.map { ", \(Self.calm($0))" } ?? "").")
            parts += seg.later.map(Self.speakable)
        }
        return Spoken.joinSentences(parts)
    }

    /// Short version said when a new outlook comes out: today's hazards and the spotter statement.
    public func summary(for codes: Set<String>, officeName: String) -> String {
        guard let seg = segment(for: codes) else { return "New hazardous weather outlook from the National Weather Service in \(officeName)." }
        var parts = ["New hazardous weather outlook from the National Weather Service in \(officeName)."]
        // Today's hazards, a few short paragraphs at most.
        var picked: [String] = []
        for p in seg.dayOne.map(Self.speakable) {
            if !picked.isEmpty && picked.joined().count + p.count > 240 { break }
            picked.append(p)
        }
        let today = picked.joined(separator: " ")
        if !today.isEmpty {
            parts.append("\(seg.dayOnePeriod.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() } ?? "Today"): \(today)")
        }
        if let sp = seg.spotter { parts.append(Self.speakable(sp)) }
        return Spoken.joinSentences(parts)
    }
}
