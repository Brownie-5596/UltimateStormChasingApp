import Foundation
import StormRadioCore

/// How urgent a local report is. Higher comes first in the feed.
public enum LocalUrgency: Int, Codable, CaseIterable, Comparable, Hashable, Sendable {
    /// Tests, drills, all-clears.
    case low = 0
    /// Everything else.
    case normal = 1
    /// Trees down, hail, flooding, funnel clouds…
    case notable = 2
    /// People trapped or hurt, collapses, rollovers, lines down, a tornado on the ground.
    case critical = 3

    public static func < (a: LocalUrgency, b: LocalUrgency) -> Bool { a.rawValue < b.rawValue }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(Int.self)
        self = LocalUrgency(rawValue: min(3, max(0, raw))) ?? .normal
    }

    public var label: String {
        switch self {
        case .critical: return "Urgent"
        case .notable: return "Notable"
        case .normal: return "Report"
        case .low: return "Low"
        }
    }
}

/// The editable keyword lists. A keyword can be several words ("power lines down"); it matches when all its words
/// (ignoring little words like "on" and "the", and word endings like "-s", "-ed", "-ing") appear close together in the
/// text, in any order. So "power lines down" also matches "downed power lines".
public struct UrgencyKeywords: Codable, Hashable, Sendable {
    public var critical: [String]
    public var notable: [String]
    public var low: [String]

    public init(critical: [String], notable: [String], low: [String]) {
        self.critical = critical
        self.notable = notable
        self.low = low
    }

    public static let defaults = UrgencyKeywords(
        critical: [
            "trapped", "injuries", "injured", "collapse", "rollover", "rolled over", "power lines down", "lines down",
            "tornado on the ground", "confirmed tornado", "tornado touchdown", "fatality", "killed", "entrapment",
            "pinned", "house destroyed", "swept away", "water rescue", "stranded motorists", "multi vehicle crash",
        ],
        notable: [
            "trees down", "tree down", "hail", "flooding", "flooded", "flash flood", "funnel", "wall cloud", "rotation",
            "roof damage", "damage", "road closed", "road blocked", "power outage", "outage", "vehicle in ditch",
            "in the ditch", "jackknifed", "semi rolled", "whiteout", "blizzard", "no travel", "stranded", "spun out",
        ],
        low: ["test", "drill", "all clear", "cancelled", "canceled", "exercise"])
}

/// What ranking found.
public struct UrgencyResult: Hashable, Sendable {
    public var level: LocalUrgency
    /// The keywords (or report type) that set the level.
    public var matched: [String]

    public init(level: LocalUrgency, matched: [String]) {
        self.level = level
        self.matched = matched
    }
}

/// Ranks local reports by urgency.
public struct UrgencyRanker: Sendable {
    public var keywords: UrgencyKeywords
    private let critical: [(String, [String])]
    private let notable: [(String, [String])]
    private let low: [(String, [String])]

    public init(keywords: UrgencyKeywords = .defaults) {
        self.keywords = keywords
        func prep(_ list: [String]) -> [(String, [String])] {
            list.compactMap { k in
                let t = LocalText.contentTokens(k)
                return t.isEmpty ? nil : (k, t)
            }
        }
        critical = prep(keywords.critical)
        notable = prep(keywords.notable)
        low = prep(keywords.low)
    }

    /// Ranks a text: the highest list with a match wins. A "low" word (test, drill) only lowers a report that matched
    /// nothing more urgent.
    public func rank(text: String) -> UrgencyResult {
        let tokens = LocalText.contentTokens(text)
        func hits(_ list: [(String, [String])]) -> [String] {
            list.filter { LocalText.contains(tokens, phrase: $0.1) }.map(\.0)
        }
        let c = hits(critical)
        if !c.isEmpty { return UrgencyResult(level: .critical, matched: c) }
        let n = hits(notable)
        if !n.isEmpty { return UrgencyResult(level: .notable, matched: n) }
        let l = hits(low)
        if !l.isEmpty { return UrgencyResult(level: .low, matched: l) }
        return UrgencyResult(level: .normal, matched: [])
    }

    /// Ranks a report: its text, and for NWS / spotter reports also the report type (a tornado report is urgent, hail
    /// and wind damage are notable, big hail is urgent).
    public func rank(_ r: LocalReport) -> UrgencyResult {
        var result = rank(text: r.text)
        if let cat = r.category {
            let typeLevel = Self.level(for: cat, magnitude: r.magnitude)
            if typeLevel > result.level {
                result = UrgencyResult(level: typeLevel, matched: [cat.label.lowercased()] + result.matched)
            }
        }
        return result
    }

    /// Urgency of a storm report type.
    public static func level(for category: ReportCategory, magnitude: Double?) -> LocalUrgency {
        switch category {
        case .tornado: return .critical
        case .hail: return (magnitude ?? 0) >= 2 ? .critical : .notable
        case .funnelCloud, .wallCloud, .windDamage, .flashFlood: return .notable
        case .windGust: return (magnitude ?? 0) >= 75 ? .notable : .normal
        case .flood, .heavyRain, .snow, .other: return .normal
        }
    }
}

/// Text helpers shared by ranking, merging and muting.
public enum LocalText {
    /// Little words ignored when matching.
    static let stopWords: Set<String> = [
        "a", "an", "the", "on", "of", "in", "at", "to", "is", "are", "was", "were", "be", "been", "and", "or", "for",
        "with", "near", "by", "from", "this", "that", "it", "its", "has", "have", "had", "there", "rt", "amp", "just",
        "now", "we", "our", "you", "your", "i", "my", "me", "will", "can", "as", "up", "out", "into", "about", "per",
    ]

    /// Lowercased words without accents or punctuation (URLs, @handles and # signs removed).
    public static func words(_ text: String) -> [String] {
        var s = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        s = s.replacingOccurrences(of: "https?://\\S+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "@[a-z0-9_.]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "'", with: "")
        // Common two-word forms written as one ("rolled over" = "rollover").
        s = s.replacingOccurrences(of: "\\broll(ed|s)? over\\b", with: "rollover", options: .regularExpression)
        return s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// A very small stemmer: "downed" → "down", "lines" → "line", "flooding" → "flood", "injuries" → "injury",
    /// "collapsed" and "collapse" → "collaps".
    public static func stem(_ w: String) -> String {
        guard w.count > 3, !w.allSatisfy(\.isNumber) else { return w }
        var s = w
        if s.hasSuffix("ies"), s.count > 4 {
            s = String(s.dropLast(3)) + "y"
        } else if let suffix = ["ing", "ed"].first(where: { s.hasSuffix($0) && s.count > $0.count + 2 }) {
            s = String(s.dropLast(suffix.count))
            // "trapped" → "trapp" → "trap"; "spinning" → "spinn" → "spin" (but "rolled" stays "roll")
            if let last = s.last, s.count > 2, s.dropLast().last == last, !"lsz".contains(last) { s.removeLast() }
        } else if s.count > 4, ["ches", "shes", "sses", "xes"].contains(where: s.hasSuffix) {
            s = String(s.dropLast(2))
        } else if s.hasSuffix("s"), !s.hasSuffix("ss"), !s.hasSuffix("us"), !s.hasSuffix("is") {
            s = String(s.dropLast())
        }
        if s.count > 4, s.hasSuffix("e") { s.removeLast() }
        return s
    }

    /// Stemmed words without stop words.
    public static func contentTokens(_ text: String) -> [String] {
        words(text).filter { !stopWords.contains($0) }.map(stem)
    }

    /// True when every word of `phrase` appears in `tokens` within a window a little wider than the phrase, in any order.
    public static func contains(_ tokens: [String], phrase: [String]) -> Bool {
        guard !phrase.isEmpty, tokens.count >= phrase.count else { return false }
        if phrase.count == 1 { return tokens.contains(phrase[0]) }
        let window = phrase.count + 2
        let needed = Set(phrase)
        for start in tokens.indices where needed.contains(tokens[start]) {
            let end = min(tokens.count, start + window)
            if needed.isSubset(of: Set(tokens[start..<end])) { return true }
        }
        return false
    }

    /// How alike two texts are: shared words over the smaller text's words (0…1). Short texts (under three words)
    /// use shared over all words instead, so "hail" doesn't equal everything that mentions hail.
    public static func similarity(_ a: String, _ b: String) -> Double {
        similarity(Set(contentTokens(a)), Set(contentTokens(b)))
    }

    public static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let shared = Double(a.intersection(b).count)
        let small = min(a.count, b.count)
        if small < 3 { return shared / Double(a.union(b).count) }
        return shared / Double(small)
    }

    /// Text that reads well aloud: no links, @handles, hashtag signs or emoji; spaces tidied.
    public static func speakable(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "https?://\\S+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(^|\\s)@[A-Za-z0-9_.]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "#", with: "")
        s = String(String.UnicodeScalarView(s.unicodeScalars.filter { u in
            !(u.properties.isEmojiPresentation || (u.properties.isEmoji && u.value > 0x2000)) && u.value != 0xFE0F
        }))
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
