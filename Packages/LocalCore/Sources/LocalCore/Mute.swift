import Foundation
import StormRadioCore

/// Which counties' reports to show.
public enum LocalCountyScope: String, Codable, CaseIterable, Hashable, Sendable {
    /// Everything the sources send.
    case everywhere
    /// Your county and the counties around it (county centers within 40 miles).
    case nearYou
    /// Within a chosen distance of you.
    case withinMiles
    /// Counties under a warning near you (plus your own county).
    case underWarnings

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LocalCountyScope(rawValue: raw) ?? .withinMiles
    }

    public var label: String {
        switch self {
        case .everywhere: return "Everywhere"
        case .nearYou: return "Near you"
        case .withinMiles: return "Within a distance"
        case .underWarnings: return "Under warnings near you"
        }
    }

    /// How far "near you" reaches (county centers).
    public static let nearYouMiles = 40.0
}

/// What the owner muted.
public struct LocalMuteRules: Codable, Hashable, Sendable {
    /// Source names (as shown on items).
    public var sources: [String]
    /// Words or phrases (matched like urgency keywords).
    public var keywords: [String]
    /// County FIPS codes.
    public var counties: [String]
    /// Reports muted one by one (by id), e.g. "hide this".
    public var reportIDs: [String]

    public init(sources: [String] = [], keywords: [String] = [], counties: [String] = [], reportIDs: [String] = []) {
        self.sources = sources
        self.keywords = keywords
        self.counties = counties
        self.reportIDs = reportIDs
    }

    public var isEmpty: Bool { sources.isEmpty && keywords.isEmpty && counties.isEmpty && reportIDs.isEmpty }

    public mutating func toggleSource(_ s: String) { Self.toggle(&sources, s) }
    public mutating func toggleKeyword(_ k: String) { Self.toggle(&keywords, k.trimmingCharacters(in: .whitespaces)) }
    public mutating func toggleCounty(_ fips: String) { Self.toggle(&counties, fips) }

    private static func toggle(_ list: inout [String], _ value: String) {
        guard !value.isEmpty else { return }
        if let i = list.firstIndex(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) {
            list.remove(at: i)
        } else {
            list.append(value)
        }
    }
}

/// Where you are and what's warned, for the county filter.
public struct LocalFilterContext: Sendable {
    public var you: GeoPoint?
    public var yourCountyFIPS: String?
    /// County FIPS codes under an active warning near you (from the radio's alerts).
    public var warnedCountyFIPS: Set<String>
    public var now: Date

    public init(you: GeoPoint? = nil, yourCountyFIPS: String? = nil, warnedCountyFIPS: Set<String> = [], now: Date = Date()) {
        self.you = you
        self.yourCountyFIPS = yourCountyFIPS
        self.warnedCountyFIPS = warnedCountyFIPS
        self.now = now
    }
}

/// Decides which reports show up.
public struct LocalFilter: Sendable {
    public var mutes: LocalMuteRules
    public var scope: LocalCountyScope
    public var radiusMiles: Double
    /// Hide reports older than this many hours (0 = keep all).
    public var maxAgeHours: Double
    /// Hide reports with no known place when a county filter is on.
    public var hideUnplaced: Bool
    private let mutedPhrases: [[String]]

    public init(mutes: LocalMuteRules = LocalMuteRules(), scope: LocalCountyScope = .everywhere, radiusMiles: Double = 100,
                maxAgeHours: Double = 0, hideUnplaced: Bool = false) {
        self.mutes = mutes
        self.scope = scope
        self.radiusMiles = radiusMiles
        self.maxAgeHours = maxAgeHours
        self.hideUnplaced = hideUnplaced
        mutedPhrases = mutes.keywords.map(LocalText.contentTokens).filter { !$0.isEmpty }
    }

    /// Why a report is hidden, or nil when it shows.
    public func hiddenReason(_ r: LocalReport, context ctx: LocalFilterContext) -> String? {
        if let why = mutedReason(r) { return why }
        if maxAgeHours > 0, ctx.now.timeIntervalSince(r.postedAt) > maxAgeHours * 3600 { return "Too old" }
        return scopeReason(r, county: r.place?.resolvedCounty, ctx)
    }

    /// What you muted yourself.
    private func mutedReason(_ r: LocalReport) -> String? {
        if mutes.reportIDs.contains(r.id) { return "Hidden" }
        if mutes.sources.contains(where: { $0.caseInsensitiveCompare(r.source) == .orderedSame }) { return "Muted source" }
        if !mutedPhrases.isEmpty {
            let tokens = LocalText.contentTokens(r.text)
            if mutedPhrases.contains(where: { LocalText.contains(tokens, phrase: $0) }) { return "Muted word" }
        }
        if !mutes.counties.isEmpty, let c = r.place?.resolvedCounty, mutes.counties.contains(c.fips) { return "Muted county" }
        return nil
    }

    public func allows(_ r: LocalReport, context ctx: LocalFilterContext) -> Bool { hiddenReason(r, context: ctx) == nil }

    private func scopeReason(_ r: LocalReport, county: County?, _ ctx: LocalFilterContext) -> String? {
        if scope == .everywhere { return nil }
        let point = r.point ?? county?.point
        guard point != nil || county != nil else { return hideUnplaced ? "No place" : nil }
        switch scope {
        case .everywhere:
            return nil
        case .nearYou:
            if let c = county, c.fips == ctx.yourCountyFIPS { return nil }
            guard let you = ctx.you, let p = point else { return nil }
            let d = county.map { Geo.distanceMiles($0.point, you) } ?? Geo.distanceMiles(p, you)
            return d <= LocalCountyScope.nearYouMiles ? nil : "Not near you"
        case .withinMiles:
            guard let you = ctx.you, let p = point else { return nil }
            return Geo.distanceMiles(p, you) <= radiusMiles ? nil : "Too far"
        case .underWarnings:
            if let c = county, c.fips == ctx.yourCountyFIPS || ctx.warnedCountyFIPS.contains(c.fips) { return nil }
            return "Not under a warning"
        }
    }

    /// Filters groups: a group shows when any of its reports shows (muted reports are removed from it).
    public func apply(_ clusters: [LocalCluster], context ctx: LocalFilterContext) -> [LocalCluster] {
        clusters.compactMap { c in
            var kept = c.reports.filter { allows($0, context: ctx) }
            guard !kept.isEmpty else { return nil }
            // A closure never goes before a post that says the road reopened: only what you muted yourself is left out.
            if kept.contains(where: { $0.road?.status == .reopened }), !kept.contains(where: \.isClosure) {
                kept = c.reports.filter { kept.contains($0) || $0.isClosure && mutedReason($0) == nil }
            }
            var copy = c
            copy.reports = kept
            return copy
        }
    }
}
