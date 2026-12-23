import Foundation
import StormRadioCore

/// Reads the words the state feeds use.
public enum RoadText {
    static func matches(_ pattern: String, _ s: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func removing(_ pattern: String, from s: String) -> String {
        s.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
    }

    /// HTML to plain text.
    public static func plain(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<br\\s*/?>|</p>", with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&nbsp;", " "), ("&bull;", "•"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Is the road itself closed? Ramps, lanes, shoulders and rest areas don't count, nor does "may close".
    public static func saysClosed(_ text: String) -> Bool {
        var s = text.replacingOccurrences(of: "_", with: " ")
        s = removing("\\b(no longer|not|may be|might be|could be|will be|to be) closed\\b", from: s)
        s = removing("\\bramps?( to [^.,;]{1,40})?( is| are)? closed\\b", from: s)
        s = removing("\\b(lanes?|shoulders?)( is| are)? closed\\b", from: s)
        s = removing("\\brest area[^.]*closed\\b", from: s)
        s = removing("\\b(weigh|scale|parking|sidewalk|trail|exit)[^.]{0,20} closed\\b", from: s)
        return matches("\\bclosed\\b|\\bimpassable\\b|\\b(road|roadway|highway)( is)? blocked\\b|\\bblocked\\b.*\\bboth directions\\b", s)
            || matches("^\\s*blocked\\b", s)
    }

    public static func saysNoTravel(_ text: String) -> Bool {
        matches("no[ _]travel|travel (is )?not (advised|recommended)|travel (is )?(strongly )?discouraged|no unnecessary travel", text)
    }

    public static func saysRampClosed(_ text: String) -> Bool { matches("\\bramps?( to [^.,;]{1,40})?( is| are)? closed\\b", text) }

    public static func saysCrash(_ text: String) -> Bool { matches("\\bcrash|\\baccident|\\bcollision|\\boverturned|\\brollover", text) }

    /// Someone may be stranded there.
    public static func saysStuck(_ text: String) -> Bool {
        matches("\\bstalled\\b|\\bdisabled vehicle|\\bslid(e|ing)?[ -]?offs?\\b|\\bslid off\\b|\\bin (the |a )?ditch|\\bditched\\b"
                + "|(vehicles?|cars?|trucks?|semis?|ran|run|went) (is |are )?(off|left) (of )?(the )?(road|roadway|highway|interstate)\\b"
                + "|\\bstranded\\b|\\bjack-?knifed?\\b|\\babandoned vehicle"
                + "|\\b(vehicles?|cars?|trucks?|semis?|drivers?|motorists?|people)\\b[^.]{0,30}\\bstuck\\b"
                + "|\\bstuck\\b[^.]{0,25}\\b(snow|ditch|drifts?|road|highway|vehicles?|cars?|trucks?)\\b", text)
    }

    /// Construction, size limits and other things that aren't hazards for this map.
    static func isRoutine(_ title: String) -> Bool {
        matches("construction|maintenance|roundabout|\\blimit|lane closure|special event|utility|restrict|road ?work|paving|"
                + "oversize|mowing|striping|rest area|traffic detected|width", title)
    }

    public static func saysIce(_ text: String) -> Bool {
        matches("\\b(ice|icy|frost|glaze|slick|slippery)\\b", text.replacingOccurrences(of: "_", with: " "))
    }

    public static func saysLowVisibility(_ text: String) -> Bool {
        matches("blowing snow|reduced[ _]vis|visibility is|poor visibility|low visibility|near zero visibility|whiteout|drifting", text)
    }

    /// Surface condition from the words every feed uses ("Roadway is partially covered with snow").
    public static func condition(_ text: String) -> RoadCondition {
        let s = text.replacingOccurrences(of: "_", with: " ")
        if saysClosed(s) { return .closed }
        if saysNoTravel(s) { return .noTravel }
        let covered = matches("completely covered|snow covered|snow cover\\b|heavy snow|compacted snow|packed snow|snow drifts?|drifting snow", s)
        let ice = saysIce(s)
        if ice { return matches("completely covered with[^.]*snow", s) ? .covered : .ice }
        if matches("partially covered|partly covered|scattered (slush|snow|drifting|packed)|light (snow|slush|compacted)|\\bslush", s) { return .partlyCovered }
        if covered || matches("^snow on roadway|[^a-z]snow on (the )?roadway|^snow$", s) { return .covered }
        if matches("\\bwet\\b|\\bdamp\\b", s) { return .wet }
        if matches("seasonal|normal|\\bdry\\b|\\bgood\\b|generally clear", s) { return .normal }
        return .unknown
    }

    // MARK: Routes

    /// "Interstate 80 eastbound" and "I-80" → "I80"; "US 77" → "US77"; "KS 96", "K-96" → "KS96". Nil for streets and county roads.
    public static func routeKey(_ name: String, state: HazardState) -> String? {
        let pattern = "^\\s*(Interstate|I|U\\.?S\\.?|ND|SD|NE|N|MN|IA|KS|K|L|S)(?: Highway| Hwy)?[ -]*(\\d+)([A-Z])?(?![A-Za-z0-9])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = name as NSString
        guard let m = re.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let type = ns.substring(with: m.range(at: 1)).uppercased().replacingOccurrences(of: ".", with: "")
        let suffix = m.range(at: 3).location == NSNotFound ? "" : ns.substring(with: m.range(at: 3)).uppercased()
        let number = ns.substring(with: m.range(at: 2))
        switch type {
        case "I", "INTERSTATE": return "I" + number + suffix
        case "US": return "US" + number + suffix
        default: return state.rawValue + number + suffix
        }
    }

    /// The road's name from the start of a title: "US 77 in both directions: Road closed." → "US 77".
    public static func route(fromTitle title: String) -> String? {
        guard let colon = title.range(of: ": ") else { return nil }
        let head = String(title[..<colon.lowerBound])
        let s = removing("\\s+(in both directions|(north|south|east|west)bound|[NSEW]B(/[NSEW]B)?)\\s*$", from: head).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }

    /// The one direction a title is about, in degrees (nil = both, or not said).
    public static func direction(_ text: String) -> Double? {
        let head = text.components(separatedBy: ": ").first ?? text
        if matches("both directions|[NSEW]B/[NSEW]B", head) { return nil }
        for (word, short, deg) in [("northbound", "NB", 0.0), ("eastbound", "EB", 90.0), ("southbound", "SB", 180.0), ("westbound", "WB", 270.0)]
        where matches("\\b(\(word)|\(short))\\b", head) { return deg }
        return nil
    }

    /// "I-80" → "Interstate 80", "US 77" → "U S 77", "ND 5" → "N D 5", for the voice.
    public static func spokenRoute(_ route: String) -> String {
        let words = route.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
        return words.enumerated().map { i, w in
            let nextIsNumber = i + 1 < words.count && words[i + 1].first?.isNumber == true
            if nextIsNumber && w == "I" { return "Interstate" }
            if nextIsNumber && w.count <= 2 && w == w.uppercased() { return w.map(String.init).joined(separator: " ") }
            switch w {
            case "St": return "Street"
            case "Ave": return "Avenue"
            case "Rd": return "Road"
            case "Hwy": return "Highway"
            default: return w
            }
        }.joined(separator: " ")
    }

    /// "Between A and B" from the start of a description.
    public static func place(_ plainDescription: String) -> String? {
        guard matches("^(Between|At|Near|From|In|On) ", plainDescription) else { return nil }
        let stop = plainDescription.range(of: "\\. (?=(The |There |Look |Be |Closed|Traffic|A |Vehicle|Roadway|Watch|Expect|Until|Bridge|Exit |Entrance |Ramp|Night|Starting|Lane|<))", options: .regularExpression)
        let s = stop.map { String(plainDescription[..<$0.lowerBound]) } ?? plainDescription
        return s.count <= 220 ? s : String(s.prefix(217)) + "…"
    }
}
