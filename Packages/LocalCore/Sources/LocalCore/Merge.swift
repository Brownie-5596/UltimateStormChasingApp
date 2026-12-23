import Foundation
import StormRadioCore

/// Several reports of the same thing (same place, same time, similar words), shown as one item with every source.
public struct LocalCluster: Identifiable, Hashable, Sendable {
    /// Stable id: the id of the first report in the group.
    public var id: String
    /// Every report, oldest first.
    public var reports: [LocalReport]
    public var urgency: UrgencyResult

    public init(id: String, reports: [LocalReport], urgency: UrgencyResult) {
        self.id = id
        self.reports = reports
        self.urgency = urgency
    }

    /// The report to show: the post whose road status counts (`roadReport`); otherwise an official one if any, else the one with the most to
    /// say. Old posts only when there's nothing else.
    public var primary: LocalReport {
        let now = reports.filter { !$0.isOld }
        let list = now.isEmpty ? reports : now
        if let road = roadReport { return road }
        return list.filter({ $0.trustLevel == .official }).min(by: { !$0.isTimeUnknown && $1.isTimeUnknown })
            ?? list.filter({ $0.trustLevel == .known }).max(by: { $0.text.count < $1.text.count })
            ?? list.max(by: { $0.text.count < $1.text.count })
            ?? reports[0]
    }

    /// First time anyone reported it.
    public var firstAt: Date { dated.map(\.postedAt).min() ?? Date.distantPast }
    /// Last time anyone reported it.
    public var lastAt: Date { dated.map(\.postedAt).max() ?? Date.distantPast }
    /// Posts with a readable time (all of them when none has one: then it's when they were found).
    private var dated: [LocalReport] {
        let known = reports.filter { !$0.isTimeUnknown }
        return known.isEmpty ? reports : known
    }

    /// Source names, in the order they reported.
    public var sources: [String] {
        var out: [String] = []
        for r in reports.sorted(by: { $0.postedAt < $1.postedAt }) where !out.contains(r.source) { out.append(r.source) }
        return out
    }

    /// Where it is, from the closure's own posts when others say it reopened.
    private var placed: [LocalReport] {
        let own = disagreeing.isEmpty ? [] : supporting
        return own.contains { $0.place != nil } ? own : reports
    }

    /// The best-known place: the most exact one.
    public var place: LocalPlace? {
        let ranked: [LocalPlacePrecision] = [.exact, .town, .county, .area, .state, .unknown]
        return placed.compactMap(\.place).min { a, b in
            (ranked.firstIndex(of: a.precision ?? .unknown) ?? 5, a.point == nil ? 1 : 0)
                < (ranked.firstIndex(of: b.precision ?? .unknown) ?? 5, b.point == nil ? 1 : 0)
        }
    }

    public var point: GeoPoint? { place?.point ?? placed.lazy.compactMap(\.point).first }
    public var hasPhoto: Bool { reports.contains(where: \.hasPhoto) }
    public var hasVideo: Bool { reports.contains(where: \.hasVideo) }
}

/// Merge settings (editable in Settings › Local reports).
public struct LocalMergeSettings: Codable, Hashable, Sendable {
    /// Same county, or at most this far apart (km).
    public var maxKilometers: Double
    /// At most this many minutes apart.
    public var maxMinutes: Double
    /// Shared words, 0…1.
    public var minSimilarity: Double

    public init(maxKilometers: Double = 8, maxMinutes: Double = 30, minSimilarity: Double = 0.5) {
        self.maxKilometers = maxKilometers
        self.maxMinutes = maxMinutes
        self.minSimilarity = minSimilarity
    }

    public static let defaults = LocalMergeSettings()
}

/// Groups duplicate reports: same place (same county or within 8 km) + within 30 minutes + similar words (≥ 0.5),
/// or the same link, or the same engine group. Posts about different roads never (`LocalReport.mayJoin`).
public struct LocalMerger: Sendable {
    public var settings: LocalMergeSettings
    public var ranker: UrgencyRanker

    public init(settings: LocalMergeSettings = .defaults, ranker: UrgencyRanker = UrgencyRanker()) {
        self.settings = settings
        self.ranker = ranker
    }

    private struct Prepared {
        var report: LocalReport
        var tokens: Set<String>
        var fips: String?
        var point: GeoPoint?
        var event: String?
    }

    /// Words that name the kind of event; two reports naming different kinds aren't merged.
    static let eventWords: [String: String] = [
        "tornado": "tornado", "funnel": "funnel", "hail": "hail", "flood": "flood", "rollover": "crash", "crash": "crash",
        "ditch": "crash", "jackknif": "crash", "fire": "fire", "tree": "wind", "wind": "wind", "line": "wind",
        "snow": "winter", "blizzard": "winter", "whiteout": "winter", "ice": "winter",
    ]

    static func event(_ tokens: Set<String>, category: ReportCategory?) -> String? {
        if let c = category {
            switch c {
            case .tornado: return "tornado"
            case .funnelCloud, .wallCloud: return "funnel"
            case .hail: return "hail"
            case .windGust, .windDamage: return "wind"
            case .flood, .flashFlood, .heavyRain: return "flood"
            case .snow: return "winter"
            case .other: break
            }
        }
        // The first event word in a fixed order, so the answer doesn't depend on set order.
        for key in ["tornado", "funnel", "hail", "flood", "rollover", "crash", "ditch", "jackknif", "fire", "tree", "wind",
                    "line", "snow", "blizzard", "whiteout", "ice"] where tokens.contains(key) {
            return eventWords[key]
        }
        return nil
    }

    /// Merges reports into groups, most urgent and newest first.
    public func merge(_ reports: [LocalReport]) -> [LocalCluster] {
        // Exact duplicates (same id) first.
        var seen = Set<String>()
        let unique = reports.filter { seen.insert($0.id).inserted }.sorted { $0.postedAt < $1.postedAt }
        let prepared = unique.map { r -> Prepared in
            let tokens = Set(LocalText.contentTokens(r.text))
            return Prepared(report: r, tokens: tokens, fips: r.place?.countyFIPS, point: (r.place?.precision?.isRough ?? false) ? nil : r.point,
                            event: Self.event(tokens, category: r.category))
        }
        var groups: [[Prepared]] = []
        for p in prepared {
            if let i = groups.firstIndex(where: { g in
                // Never a second closure into the same group, whatever else matches: it would disappear behind the first.
                g.allSatisfy { p.report.mayJoin($0.report) } && g.contains { same(p, $0) }
            }) {
                groups[i].append(p)
            } else {
                groups.append([p])
            }
        }
        var out: [LocalCluster] = []
        for g in groups {
            let rs: [LocalReport] = g.map(\.report)
            var best = UrgencyResult(level: .low, matched: [])
            var matched: [String] = []
            for (i, r) in rs.enumerated() {
                let u = ranker.rank(r)
                if i == 0 || u.level > best.level { best = u }
                for k in u.matched where !matched.contains(k) { matched.append(k) }
            }
            out.append(LocalCluster(id: rs[0].id, reports: rs, urgency: UrgencyResult(level: best.level, matched: matched)))
        }
        return LocalRanking.reopeningsBelow(out.sorted { (a: LocalCluster, b: LocalCluster) -> Bool in
            a.urgency.level != b.urgency.level ? a.urgency.level > b.urgency.level : a.lastAt > b.lastAt
        })
    }

    /// Storm reports all link to one general page (the NWS report map, SpotterNetwork, mPING), so the same link
    /// doesn't mean the same report.
    static let sharedLinkKinds: Set<LocalSourceKind> = [.nwsLSR, .spotterNetwork, .mping]

    private func same(_ a: Prepared, _ b: Prepared) -> Bool {
        if let ua = a.report.url, !ua.isEmpty, ua == b.report.url, !Self.sharedLinkKinds.contains(a.report.sourceKind) { return true }
        if let ca = a.report.clusterId, !ca.isEmpty, ca == b.report.clusterId { return true }
        guard abs(a.report.postedAt.timeIntervalSince(b.report.postedAt)) <= settings.maxMinutes * 60 else { return false }
        if let ea = a.event, let eb = b.event, ea != eb { return false }
        let sim = LocalText.similarity(a.tokens, b.tokens)
        // Same kind of event (e.g. an NWS tornado report and a post about the tornado) counts as similar words.
        let similar = sim >= settings.minSimilarity || (a.event != nil && a.event == b.event && sim >= settings.minSimilarity / 2)
        switch (a.point, b.point) {
        case let (pa?, pb?):
            let km = Geo.distanceMiles(pa, pb) * Geo.kmPerMile
            if km <= settings.maxKilometers { return similar }
            // Both placed but far apart: only the same county with very similar words.
            if let fa = a.fips, fa == b.fips { return sim >= max(settings.minSimilarity, 0.7) }
            return false
        default:
            if let fa = a.fips, let fb = b.fips { return fa == fb && similar }
            // A report with no place merges only when the words are nearly the same.
            return sim >= max(0.75, settings.minSimilarity)
        }
    }
}

/// Feed order.
public enum LocalRanking {
    /// How long a report keeps its urgency rank before newer reports pass it (an urgent report from three hours ago
    /// shouldn't sit above a notable one from five minutes ago).
    public static let urgencyWindow: TimeInterval = 90 * 60

    /// Most urgent first (among items from the last 90 minutes), then newest first.
    public static func feedOrder(_ a: LocalCluster, _ b: LocalCluster, now: Date) -> Bool {
        // Old posts going around again never sit on top.
        if a.isOld != b.isOld { return b.isOld }
        // No readable time: it could be from any day, so it never counts as urgent now.
        let ra = !a.isTimeUnknown && now.timeIntervalSince(a.lastAt) <= urgencyWindow ? a.urgency.level.rawValue : 0
        let rb = !b.isTimeUnknown && now.timeIntervalSince(b.lastAt) <= urgencyWindow ? b.urgency.level.rawValue : 0
        if ra != rb { return ra > rb }
        return a.lastAt > b.lastAt
    }

    /// Sorts clusters for the feed at `now`.
    public static func sorted(_ clusters: [LocalCluster], now: Date, newestFirst: Bool = false) -> [LocalCluster] {
        reopeningsBelow(clusters.sorted { newestFirst ? $0.lastAt > $1.lastAt : feedOrder($0, $1, now: now) })
    }

    /// An item that only says a road reopened goes below every closure of that road ("Highway 2" may be US 2, and a post
    /// without a road's name may be about any).
    static func reopeningsBelow(_ list: [LocalCluster]) -> [LocalCluster] {
        guard list.contains(where: \.isOnlyReopening) else { return list }
        func about(_ o: LocalCluster, _ c: LocalCluster) -> Bool {
            guard c.isLiveClosure else { return false }
            guard let a = o.road?.routeKey, let b = c.road?.routeKey else { return true }
            return Official511.sameRoute(a, b)
        }
        var out: [LocalCluster] = [], waiting: [LocalCluster] = []
        for (i, c) in list.enumerated() {
            let rest = list[(i + 1)...]
            if c.isOnlyReopening, rest.contains(where: { about(c, $0) }) { waiting.append(c); continue }
            out.append(c)
            guard c.isLiveClosure else { continue }
            out += waiting.filter { w in !rest.contains { about(w, $0) } }
            waiting.removeAll { w in !rest.contains { about(w, $0) } }
        }
        return out + waiting
    }

    /// The first `limit` items, but every closure that's shown as closed stays in, whatever the limit, and at least half
    /// of the places are for the rest (people trapped matter more than the tenth closed road).
    public static func top(_ list: [LocalCluster], _ limit: Int) -> [LocalCluster] {
        var room = max(limit / 2, limit - list.filter(\.isLiveClosure).count)
        return list.filter { c in
            if c.isLiveClosure { return true }
            room -= 1
            return room >= 0
        }
    }
}
