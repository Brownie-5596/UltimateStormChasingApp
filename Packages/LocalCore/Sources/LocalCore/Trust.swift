import Foundation
import StormRadioCore

/// How much to trust a source. The engine works it out from its source lists (`engine/sources`); reports the app reads
/// itself get it from where they came from.
public enum LocalTrust: String, Codable, CaseIterable, Comparable, Hashable, Sendable {
    /// Anyone's post. Not wrong, just not confirmed.
    case unconfirmed
    /// Known local outlets: TV weather, the paper, a public scanner account.
    case known
    /// The agency itself: N W S, sheriff, emergency management, police, fire, the DOT, the power company.
    case official

    private var rank: Int { self == .official ? 2 : self == .known ? 1 : 0 }
    public static func < (a: LocalTrust, b: LocalTrust) -> Bool { a.rank < b.rank }

    public init(from decoder: Decoder) throws {
        self = LocalTrust(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unconfirmed
    }

    public var label: String {
        switch self {
        case .official: return "Official"
        case .known: return "Known source"
        case .unconfirmed: return "Not confirmed"
        }
    }

    public var systemImage: String {
        switch self {
        case .official: return "checkmark.seal.fill"
        case .known: return "checkmark.circle"
        case .unconfirmed: return "questionmark.circle"
        }
    }
}

/// What a post quotes or mentions. It never lends its label: anyone can type "via @agency".
public struct LocalOrigin: Codable, Hashable, Sendable {
    /// "quotes" or "mentions".
    public var kind: String?
    public var source: String?
    public var url: String?
    public var postedAt: Date?

    public init(kind: String? = nil, source: String? = nil, url: String? = nil, postedAt: Date? = nil) {
        self.kind = kind
        self.source = source
        self.url = url
        self.postedAt = postedAt
    }

    /// "Quotes Iowa DOT", "Mentions Iowa DOT".
    public var line: String { (kind == "quotes" ? "Quotes " : "Mentions ") + (source ?? "another post") }

    public var link: URL? { LocalReport.webLink(url) }
}

/// A closed, blocked or reopened road named in a post.
public struct LocalRoad: Codable, Hashable, Sendable {
    public enum Status: String, Codable, Hashable, Sendable {
        case closed, blocked, noTravel, water, lines, reopened, other

        public init(from decoder: Decoder) throws {
            self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }

        public var label: String {
            switch self {
            case .closed: return "Closed"
            case .blocked: return "Blocked"
            case .noTravel: return "No travel advised"
            case .water: return "Water over road"
            case .lines: return "Power lines down"
            case .reopened: return "Reopened"
            case .other: return "Road report"
            }
        }
    }

    public var status: Status
    /// "US 81".
    public var route: String?
    /// "US81", "I29", "ND5", "CR12", or "HWY2" when the post only said "Highway 2".
    public var routeKey: String?
    public var alsoRoutes: [String]?
    public var from: String?
    public var to: String?
    /// Part of it is open again; `from`, `to` are the part that isn't.
    public var partly: Bool?

    public init(status: Status, route: String? = nil, routeKey: String? = nil, alsoRoutes: [String]? = nil, from: String? = nil,
                to: String? = nil, partly: Bool? = nil) {
        self.status = status
        self.route = route
        self.routeKey = routeKey
        self.alsoRoutes = alsoRoutes
        self.from = from
        self.to = to
        self.partly = partly
    }

    /// "US 81: Closed, Grafton to Hoople".
    public var line: String {
        var s = "\(route ?? "Road"): \(status.label)"
        if partly == true, status != .reopened { s += " (partly reopened)" }
        if let from, let to, !from.isEmpty, !to.isEmpty { s += ", \(from) to \(to)" }
        return s
    }
}

/// Damage named in a post.
public struct LocalDamage: Codable, Hashable, Sendable {
    /// buildings, trees, lines, crops, vehicles, injuries, other.
    public var kinds: [String]
    /// "result" (an NWS survey finding) or "planned" (a survey is coming).
    public var survey: String?

    public init(kinds: [String], survey: String? = nil) {
        self.kinds = kinds
        self.survey = survey
    }

    static let names = ["buildings": "buildings", "trees": "trees", "lines": "power lines", "crops": "crops", "vehicles": "vehicles",
                        "injuries": "people hurt", "other": "damage"]

    public var line: String {
        if survey == "result" { return "NWS damage survey" }
        let named = kinds.filter { $0 != "other" }.compactMap { Self.names[$0] }
        let what = named.isEmpty ? "Damage" : "Damage: " + named.joined(separator: ", ")
        return survey == "planned" ? what + " · survey planned" : what
    }
}

/// How often a source's checked reports turned out true. The engine only sends it once enough were checked.
public struct LocalTrackRecord: Codable, Hashable, Sendable {
    public var checked: Int
    public var right: Int

    public init(checked: Int, right: Int) {
        self.checked = checked
        self.right = right
    }

    public var line: String { "\(right) of \(checked) checked reports were right" }
}

public extension LocalReport {
    /// The engine's label, or what the kind of source says when there's none.
    var trustLevel: LocalTrust {
        if let trust { return trust }
        switch sourceKind {
        case .nwsLSR, .nwsText: return .official
        case .spotterNetwork: return .known
        default: return .unconfirmed
        }
    }

    var isTimeUnknown: Bool { timeUnknown == true }

    /// An old post, photo or story going around again.
    var isOld: Bool { old == true }
}

public extension LocalCluster {
    /// The reports that count: old posts only when there's nothing else.
    private var current: [LocalReport] {
        let now = reports.filter { !$0.isOld }
        return now.isEmpty ? reports : now
    }

    private static func isOpen(_ r: LocalReport) -> Bool { r.road?.status == .reopened }

    /// The post whose road status counts. A closure always counts; a reopening only replaces it when it comes from an
    /// equally or more trusted source. A post with no readable time never replaces a dated one. The engine does the
    /// same (events.py `road_word`).
    var roadReport: LocalReport? {
        let list = current.filter { $0.road != nil }.sorted {
            $0.isTimeUnknown != $1.isTimeUnknown ? $0.isTimeUnknown : $0.postedAt < $1.postedAt
        }
        return list.reduce(nil as LocalReport?) { word, r in
            guard let word else { return r }
            return r.trustLevel >= word.trustLevel || (Self.isOpen(word) && !Self.isOpen(r)) ? r : word
        }
    }

    /// Road posts that say the opposite of what's shown.
    var disagreeing: [LocalReport] {
        guard let word = roadReport else { return [] }
        return current.filter { $0.road != nil && Self.isOpen($0) != Self.isOpen(word) }
    }

    /// Posts that don't contradict what's shown.
    var supporting: [LocalReport] {
        let not = Set(disagreeing.map(\.id))
        return current.filter { !not.contains($0.id) }
    }

    /// "Someone not confirmed says it's open": a post that came later than the one shown and didn't count, or a more
    /// trusted one from before the road was reported closed again.
    var roadConflict: String? {
        guard let word = roadReport else { return nil }
        let since = word.isTimeUnknown ? Date.distantPast : word.postedAt
        return disagreeing
            .filter { !$0.isTimeUnknown && ($0.postedAt >= since || !Self.isOpen(word) && $0.trustLevel > word.trustLevel) }
            .max { ($0.trustLevel, $0.postedAt) < ($1.trustLevel, $1.postedAt) }
            .map(Self.says)
    }

    private static func says(_ r: LocalReport) -> String {
        let who = r.trustLevel == .unconfirmed ? "Someone not confirmed" : "\(r.source) (\(r.trustLevel.label.lowercased()))"
        return who + (isOpen(r) ? " says it's open" : " says it's closed")
    }

    /// The label of the post that's shown.
    var trust: LocalTrust { primary.trustLevel }

    /// No post in it has a readable time, so its age can't be told.
    var isTimeUnknown: Bool { primary.isTimeUnknown || current.allSatisfy(\.isTimeUnknown) }

    /// Everything here is an old post going around again.
    var isOld: Bool { !reports.isEmpty && reports.allSatisfy(\.isOld) }
    var oldWhy: String? { isOld ? reports.lazy.compactMap(\.oldWhy).first : nil }

    /// How many separate sources say it. Reposts and one agency's several accounts count once; posts that say the
    /// opposite don't count.
    var independentSources: Int {
        let current = supporting
        let counted = current.compactMap(\.independentSources).max()
        if let counted, current.allSatisfy({ $0.independentSources != nil }) { return max(1, counted) }
        return max(counted ?? 1, Set(current.map { $0.source.lowercased() }).count)
    }

    /// "Official", "Known source · 2 separate sources", "Not confirmed".
    var trustLine: String {
        let n = independentSources
        if n > 1 {
            return trust == .unconfirmed ? "\(n) separate sources, none official" : "\(trust.label) · \(n) separate sources"
        }
        return trust.label
    }

    /// The first report of it.
    var firstSource: String {
        (supporting.filter { !$0.isTimeUnknown }.min { $0.postedAt < $1.postedAt } ?? primary).source
    }

    /// The road status that counts (`roadReport`). The road's name comes from any of them.
    var road: LocalRoad? {
        let withRoad = supporting.filter { $0.road != nil }.sorted { $0.postedAt < $1.postedAt }
        guard var r = roadReport?.road else { return nil }
        if r.routeKey == nil, let named = withRoad.last(where: { $0.road?.routeKey != nil })?.road {
            r.route = named.route
            r.routeKey = named.routeKey
        }
        if r.from == nil, r.partly != true, let ends = withRoad.last(where: { $0.road?.from != nil })?.road { r.from = ends.from; r.to = ends.to }
        return r
    }

    /// `road` in words. An unconfirmed reopening is only ever "someone says".
    var roadLine: String? {
        guard let road else { return nil }
        var s = road.status == .reopened && trust == .unconfirmed
            ? "\(road.route ?? "Road"): Someone says it's open again" : road.line
        if roadReport?.isTimeUnknown == true { s += " (time unknown)" }
        return s
    }

    /// Everything the group says was damaged.
    var damage: LocalDamage? {
        let all = current.compactMap(\.damage)
        guard !all.isEmpty else { return nil }
        var kinds: [String] = []
        for d in all { for k in d.kinds where !kinds.contains(k) { kinds.append(k) } }
        let survey = all.contains { $0.survey == "result" } ? "result" : all.lazy.compactMap(\.survey).first
        return LocalDamage(kinds: kinds, survey: survey)
    }

    /// A rescue, a search or a closed area: keep out of the way.
    var stayClear: Bool { current.contains { $0.stayClear == true } }

    /// "true", "false" (your answer) or "backed" (another source said the same).
    var verdict: String? {
        let all = (isOld ? reports : supporting).compactMap(\.verdict)
        return all.first { $0 == "true" || $0 == "false" } ?? all.first
    }
}

/// Feed › Local's topic filter.
public enum LocalTopic: String, Codable, CaseIterable, Hashable, Sendable {
    case all, important, roads, damage, official

    public init(from decoder: Decoder) throws {
        self = LocalTopic(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .all
    }

    public var label: String {
        switch self {
        case .all: return "All"
        case .important: return "Urgent"
        case .roads: return "Roads"
        case .damage: return "Damage"
        case .official: return "Official only"
        }
    }

    public func matches(_ c: LocalCluster) -> Bool {
        switch self {
        case .all: return true
        case .important: return c.urgency.level >= .notable && !c.isOld
        case .roads: return c.road != nil
        case .damage: return c.damage != nil || c.reports.contains { $0.category == .windDamage }
        case .official: return c.trust == .official
        }
    }
}
