import Foundation

/// An NWS damage survey (Public Information Statement written from the Damage Assessment Toolkit):
/// one entry per tornado or downburst with its rating, winds, path and start/end points.
public struct DamageSurvey: Hashable, Sendable {
    public struct Event: Hashable, Sendable {
        /// "Barnsdall / Bartlesville Tornado"
        public var name: String
        /// "EF4", "EF-U", "EF0"
        public var rating: String?
        /// "165 to 175 mph"
        public var peakWind: String?
        /// "39.1 miles"
        public var pathLength: String?
        /// "450 yards"
        public var pathWidth: String?
        public var fatalities: String?
        public var injuries: String?
        public var startDate: String?
        public var startTime: String?
        /// "4 NE Osage / Osage County / OK"
        public var startLocation: String?
        public var startPoint: GeoPoint?
        public var endTime: String?
        public var endLocation: String?
        public var endPoint: GeoPoint?
        public var summary: String?

        /// "Barnsdall / Bartlesville Tornado"
        public var displayName: String { name.capitalizedName }

        /// "Tornado" or "Downburst"... from the name.
        public var kind: String {
            let l = name.lowercased()
            if l.contains("tornado") { return "tornado" }
            if l.contains("downburst") || l.contains("microburst") || l.contains("straight") { return "downburst" }
            return "event"
        }
    }

    /// "NWS Damage Survey for 5/6-7/2024 Tornado Event - Update 1"
    public var title: String
    public var events: [Event]

    /// "Barnsdall / Bartlesville tornado: EF4" lines, the highest rating first.
    public var ratings: [String] { events.compactMap { $0.rating } }

    public var shortSummary: String {
        let n = events.count
        let tornadoes = events.filter { $0.kind == "tornado" }.count
        var head = n == 1 ? events[0].name.capitalizedName : (tornadoes == n ? "\(n) tornadoes" : "\(n) events")
        if n == 1, let r = events[0].rating { head += ", \(r)" }
        else if !ratings.isEmpty { head += ": " + ratings.joined(separator: ", ") }
        return head
    }

    // MARK: Parsing

    public static func parse(_ text: String) -> DamageSurvey? {
        let lines = text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        guard text.range(of: "Rating:", options: .caseInsensitive) != nil else { return nil }
        var title = ""
        var events: [Event] = []
        var current: Event?
        var inSummary = false
        var summary: [String] = []

        func finishSummary() {
            if inSummary, !summary.isEmpty { current?.summary = WeatherAlert.unwrap(summary.joined(separator: "\n")) }
            inSummary = false
            summary = []
        }
        func finishEvent() {
            finishSummary()
            if let e = current, e.rating != nil || e.peakWind != nil || e.startLocation != nil { events.append(e) }
            current = nil
        }

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("..."), line.hasSuffix("..."), line.count > 6, title.isEmpty,
               line.lowercased().contains("survey") || line.lowercased().contains("damage") {
                title = String(line.dropFirst(3).dropLast(3)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line == "&&" || line == "$$" { finishEvent(); continue }
            // ".BARNSDALL / BARTLESVILLE TORNADO..." starts an event.
            if line.hasPrefix("."), !line.hasPrefix(".."), line.hasSuffix("..."), line.count > 5 {
                finishEvent()
                current = Event(name: String(line.dropFirst().dropLast(3)).trimmingCharacters(in: .whitespaces))
                continue
            }
            guard current != nil else { continue }
            if inSummary {
                if line.isEmpty { finishSummary() } else { summary.append(line) }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].lowercased().trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "rating": current?.rating = value.isEmpty ? nil : value
            case "estimated peak wind": current?.peakWind = value
            case let k where k.hasPrefix("path length"): current?.pathLength = value
            case let k where k.hasPrefix("path width"): current?.pathWidth = value
            case "fatalities": current?.fatalities = value
            case "injuries": current?.injuries = value
            case "start date": current?.startDate = value
            case "start time": current?.startTime = value
            case "start location": current?.startLocation = value
            case "start lat/lon": current?.startPoint = point(value)
            case "end time": current?.endTime = value
            case "end location": current?.endLocation = value
            case "end lat/lon": current?.endPoint = point(value)
            case "survey summary":
                inSummary = true
                if !value.isEmpty { summary.append(value) }
            default: break
            }
        }
        finishEvent()
        guard !events.isEmpty else { return nil }
        if title.isEmpty { title = "NWS Damage Survey" }
        return DamageSurvey(title: title, events: events)
    }

    /// "36.3304 / -96.3559"
    static func point(_ s: String) -> GeoPoint? {
        let parts = s.split(separator: "/").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, let lat = parts[0], let lon = parts[1], abs(lat) <= 90, abs(lon) <= 180, lat != 0 else { return nil }
        return GeoPoint(lat: lat, lon: lon)
    }

    // MARK: Speech

    /// "EF4" -> "E F 4", "EF-U" -> "E F unknown".
    static func spokenRating(_ r: String) -> String {
        let u = r.uppercased().replacingOccurrences(of: "-", with: "")
        if u.hasPrefix("EF") {
            let rest = u.dropFirst(2)
            if rest == "U" || rest == "UNKNOWN" { return "E F unknown" }
            return "E F \(rest)"
        }
        return r
    }

    /// "4 NE Osage / Osage County / OK" -> "4 northeast of Osage, Osage County".
    static func spokenPlace(_ s: String) -> String {
        let parts = s.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first else { return s }
        var place = Spoken.lsrPlace(first)
        if parts.count > 1, !parts[1].isEmpty { place += ", \(parts[1])" }
        return place
    }

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// "NWS Damage Survey for 5/6-7/2024 Tornado Event - Update 1" -> "the May 6 and 7 tornado event, update 1"
    static func spokenTitle(_ title: String) -> String? {
        guard let r = title.range(of: " for ", options: .caseInsensitive) else { return nil }
        var t = String(title[r.upperBound...])
        if let re = try? NSRegularExpression(pattern: #"(\d{1,2})/(\d{1,2})(?:-(\d{1,2}))?/\d{2,4}"#),
           let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let mr = Range(m.range(at: 1), in: t), let dr = Range(m.range(at: 2), in: t), let all = Range(m.range, in: t),
           let month = Int(t[mr]), (1...12).contains(month) {
            var date = "\(months[month - 1]) \(t[dr])"
            if let d2 = Range(m.range(at: 3), in: t) { date += " and \(t[d2])" }
            t.replaceSubrange(all, with: date)
        }
        t = t.replacingOccurrences(of: " - ", with: ", ")
        let words = t.split(separator: " ").map { w -> String in months.contains(String(w)) ? String(w) : w.lowercased() }
        return "the " + words.joined(separator: " ")
    }

    public func spoken(officeName: String) -> String {
        var head = "Damage survey from the National Weather Service in \(officeName)"
        if let t = Self.spokenTitle(title) { head += ", for \(t)" }
        var parts = [head + "."]
        for e in events.prefix(8) {
            var s = e.name.capitalizedName.replacingOccurrences(of: " / ", with: " and ")
            if let r = e.rating { s += ", rated \(Self.spokenRating(r))" }
            if let w = e.peakWind, !w.isEmpty { s += ", peak winds \(Spoken.normalizeForSpeech(w))" }
            if let l = e.pathLength, !l.isEmpty, !l.uppercased().hasPrefix("TBD") { s += ", path length \(l)" }
            if let f = e.fatalities, let n = Int(f), n > 0 { s += ", \(Spoken.plural(n, "fatality").replacingOccurrences(of: "fatalitys", with: "fatalities"))" }
            if let a = e.startLocation, let b = e.endLocation {
                s += ". From \(Self.spokenPlace(a)) to \(Self.spokenPlace(b))"
            }
            parts.append(s + ".")
        }
        if events.count > 8 { parts.append("And \(events.count - 8) more.") }
        return Spoken.joinSentences(parts)
    }
}

extension String {
    /// "BARNSDALL / BARTLESVILLE TORNADO" -> "Barnsdall / Bartlesville Tornado"
    var capitalizedName: String {
        let letters = filter(\.isLetter)
        guard !letters.isEmpty, letters.allSatisfy(\.isUppercase) else { return self }
        return lowercased().split(separator: " ", omittingEmptySubsequences: false).map { w in
            w.prefix(1).uppercased() + w.dropFirst()
        }.joined(separator: " ")
    }
}
