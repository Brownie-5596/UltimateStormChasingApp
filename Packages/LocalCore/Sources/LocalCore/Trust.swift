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

/// Where a repost really comes from.
public struct LocalOrigin: Codable, Hashable, Sendable {
    public var source: String?
    public var url: String?
    public var trust: LocalTrust?
    public var postedAt: Date?

    public init(source: String? = nil, url: String? = nil, trust: LocalTrust? = nil, postedAt: Date? = nil) {
        self.source = source
        self.url = url
        self.trust = trust
        self.postedAt = postedAt
    }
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

    public init(status: Status, route: String? = nil, routeKey: String? = nil, alsoRoutes: [String]? = nil, from: String? = nil,
                to: String? = nil) {
        self.status = status
        self.route = route
        self.routeKey = routeKey
        self.alsoRoutes = alsoRoutes
        self.from = from
        self.to = to
    }

    /// "US 81: Closed, Grafton to Hoople".
    public var line: String {
        var s = "\(route ?? "Road"): \(status.label)"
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

    /// Who it really comes from (the first post's source, for a repost).
    var saidBy: String { origin?.source ?? source }

    /// An old post, photo or story going around again.
    var isOld: Bool { old == true }
}

public extension LocalCluster {
    /// The reports that count: old posts only when there's nothing else.
    private var current: [LocalReport] {
        let now = reports.filter { !$0.isOld }
        return now.isEmpty ? reports : now
    }

    /// The best label among its reports. Old posts don't lend theirs.
    var trust: LocalTrust { current.map { max($0.trustLevel, $0.origin?.trust ?? .unconfirmed) }.max() ?? .unconfirmed }

    /// Everything here is an old post going around again.
    var isOld: Bool { !reports.isEmpty && reports.allSatisfy(\.isOld) }
    var oldWhy: String? { isOld ? reports.lazy.compactMap(\.oldWhy).first : nil }

    /// How many separate sources say it. Reposts and one agency's several accounts count once.
    var independentSources: Int {
        let counted = current.compactMap(\.independentSources).max()
        if let counted, current.allSatisfy({ $0.independentSources != nil }) { return max(1, counted) }
        return max(counted ?? 1, Set(current.map { $0.saidBy.lowercased() }).count)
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
        let first = current.min { ($0.origin?.postedAt ?? $0.postedAt) < ($1.origin?.postedAt ?? $1.postedAt) }
        return first?.saidBy ?? primary.source
    }

    /// The newest road report in the group (so a reopening replaces the closure). The road's name comes from any of them.
    var road: LocalRoad? {
        let withRoad = current.filter { $0.road != nil }.sorted { $0.postedAt < $1.postedAt }
        guard var r = withRoad.last?.road else { return nil }
        if r.routeKey == nil, let named = withRoad.last(where: { $0.road?.routeKey != nil })?.road {
            r.route = named.route
            r.routeKey = named.routeKey
        }
        if r.from == nil, let ends = withRoad.last(where: { $0.road?.from != nil })?.road { r.from = ends.from; r.to = ends.to }
        return r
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
        let all = reports.compactMap(\.verdict)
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
        case .all: return "Everything"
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
