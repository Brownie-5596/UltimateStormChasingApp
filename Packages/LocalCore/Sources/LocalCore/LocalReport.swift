import Foundation
import StormRadioCore

/// Where a local report came from. Unknown values (a newer engine) decode as `.other`.
public enum LocalSourceKind: String, Codable, CaseIterable, Hashable, Sendable {
    case engine, x, facebook, bluesky, rss, email, scanner
    case nwsLSR = "nws-lsr"
    case nwsText = "nws-text"
    case spotterNetwork = "spotter-network"
    case mping
    case other

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LocalSourceKind(rawValue: raw) ?? .other
    }

    public var label: String {
        switch self {
        case .engine: return "Engine"
        case .x: return "X"
        case .facebook: return "Facebook"
        case .bluesky: return "Bluesky"
        case .rss: return "RSS"
        case .email: return "Email alert"
        case .scanner: return "Scanner"
        case .nwsLSR: return "NWS storm report"
        case .nwsText: return "NWS statement"
        case .spotterNetwork: return "SpotterNetwork"
        case .mping: return "mPING"
        case .other: return "Other"
        }
    }

    /// SF Symbol for the source.
    public var systemImage: String {
        switch self {
        case .engine: return "server.rack"
        case .x: return "xmark"
        case .facebook: return "person.2"
        case .bluesky: return "cloud"
        case .rss: return "dot.radiowaves.up.forward"
        case .email: return "envelope"
        case .scanner: return "antenna.radiowaves.left.and.right"
        case .nwsLSR, .nwsText: return "building.columns"
        case .spotterNetwork: return "binoculars"
        case .mping: return "iphone"
        case .other: return "questionmark.circle"
        }
    }

    /// Official sources (NWS, trained-spotter networks) rank first when several sources report the same thing.
    public var isOfficial: Bool { self == .nwsLSR || self == .nwsText || self == .spotterNetwork }
}

/// How exact a report's location is.
public enum LocalPlacePrecision: String, Codable, CaseIterable, Hashable, Sendable {
    /// A GPS point or an "N mi DIR of Town" location.
    case exact
    /// A town's center.
    case town
    /// A county's center.
    case county
    /// Only the source's home area is known (the engine's `area`): rough, not a real pin.
    case area
    case state
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        // The engine calls "N mi DIR of Town" places `offset`.
        self = raw == "offset" ? .exact : (LocalPlacePrecision(rawValue: raw) ?? .unknown)
    }

    /// Too rough to merge reports by distance or to draw as an exact pin.
    public var isRough: Bool { self == .area || self == .state }
}

/// Where a report is. Every field is optional: sources know different things.
public struct LocalPlace: Codable, Hashable, Sendable {
    /// "3 mi SW of Larimore" or "Larimore".
    public var name: String?
    /// County name without "County" ("Grand Forks").
    public var county: String?
    /// Five-digit county FIPS ("38035").
    public var countyFIPS: String?
    /// Two-letter state ("ND").
    public var state: String?
    public var lat: Double?
    public var lon: Double?
    public var precision: LocalPlacePrecision?

    public init(name: String? = nil, county: String? = nil, countyFIPS: String? = nil, state: String? = nil,
                lat: Double? = nil, lon: Double? = nil, precision: LocalPlacePrecision? = nil) {
        self.name = name
        self.county = county
        self.countyFIPS = countyFIPS
        self.state = state
        self.lat = lat
        self.lon = lon
        self.precision = precision
    }

    public var point: GeoPoint? {
        guard let lat, let lon, lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return GeoPoint(lat: lat, lon: lon)
    }

    /// The county: the stated FIPS, or the closest county to the point.
    public var resolvedCounty: County? {
        if let f = countyFIPS, let c = CountyDirectory.county(fips: f) { return c }
        if let county, let state, let c = CountyDirectory.search("\(county) \(state)", limit: 1).first,
           CountyDirectory.matchKey(c.name) == CountyDirectory.matchKey(county) {
            return c
        }
        return point.flatMap(CountyDirectory.nearest(to:))
    }

    /// "3 mi SW of Larimore, Grand Forks Co., ND" (whatever parts are known). The engine's names already end in the
    /// state ("Fremont, NE") or name the county ("Cass County, ND"), so those parts aren't repeated.
    public var label: String {
        var parts: [String] = []
        var n = (name ?? "").trimmingCharacters(in: .whitespaces)
        if let s = state, !s.isEmpty, n.hasSuffix(", \(s)") { n = String(n.dropLast(s.count + 2)) }
        if !n.isEmpty { parts.append(n) }
        if let c = county, !c.isEmpty, !n.localizedCaseInsensitiveContains("county") {
            parts.append("\(CountyDirectory.shortName(c)) Co.")
        }
        if let s = state, !s.isEmpty { parts.append(s) }
        return parts.joined(separator: ", ")
    }
}

/// One local report: a post, an email alert, an NWS storm report… The same shape the background engine publishes in
/// its `local-reports` feed (see `Packages/LocalCore/LOCAL_REPORTS_FEED.md`). Decoding is lenient: only `id` and
/// `text` are required; unknown fields are ignored.
public struct LocalReport: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    /// Display name of the source ("Omaha Scanner", "Grand Forks County Sheriff", "NWS Grand Forks").
    public var source: String
    public var sourceKind: LocalSourceKind
    /// When the source posted it (or the event time for NWS reports).
    public var postedAt: Date
    /// When we (or the engine) first saw it.
    public var fetchedAt: Date?
    public var text: String
    /// Link to the original post.
    public var url: String?
    public var hasPhoto: Bool
    public var hasVideo: Bool
    public var place: LocalPlace?
    /// Urgency the engine worked out (0–3). The app ranks again with the owner's own keyword lists.
    public var urgency: Int?
    public var keywordsMatched: [String]?
    /// The engine's duplicate group, if it merged reports itself.
    public var clusterId: String?
    /// NWS storm report type, when it is one: an LSR type text ("TORNADO", "HAIL", "TSTM WND DMG") or a Storm Radio
    /// report category ("tornado", "windDamage"). See `LocalReport.category`.
    public var lsrType: String?
    /// Hail size (inches) or wind (mph) for NWS / spotter reports.
    public var magnitude: Double?

    // What the engine worked out (spec 26, `engine/FEED_FORMAT.md`); all optional. See Trust.swift.
    public var trust: LocalTrust?
    /// How many separate sources say it.
    public var independentSources: Int?
    /// "sheriff", "roads", "scanner"… when the source is on a list.
    public var sourceType: String?
    /// The first post, when this is a repost.
    public var origin: LocalOrigin?
    public var repostedBy: String?
    /// An old post, photo or story going around again, and why the engine thinks so.
    public var old: Bool?
    public var oldWhy: String?
    public var road: LocalRoad?
    public var damage: LocalDamage?
    public var trackRecord: LocalTrackRecord?
    /// "true" / "false" (your answer) or "backed" (another source said the same).
    public var verdict: String?
    /// A rescue, a search or a closed area: keep out of the way.
    public var stayClear: Bool?
    /// The site only gave a rough time (Facebook).
    public var timeApproximate: Bool?
    /// No readable time: `postedAt` is only when it was found. Shown as "time unknown", never spoken.
    public var timeUnknown: Bool?

    public init(id: String, source: String, sourceKind: LocalSourceKind, postedAt: Date, fetchedAt: Date? = nil, text: String,
                url: String? = nil, hasPhoto: Bool = false, hasVideo: Bool = false, place: LocalPlace? = nil, urgency: Int? = nil,
                keywordsMatched: [String]? = nil, clusterId: String? = nil, lsrType: String? = nil, magnitude: Double? = nil) {
        self.id = id
        self.source = source
        self.sourceKind = sourceKind
        self.postedAt = postedAt
        self.fetchedAt = fetchedAt
        self.text = text
        self.url = url
        self.hasPhoto = hasPhoto
        self.hasVideo = hasVideo
        self.place = place
        self.urgency = urgency
        self.keywordsMatched = keywordsMatched
        self.clusterId = clusterId
        self.lsrType = lsrType
        self.magnitude = magnitude
    }

    enum CodingKeys: String, CodingKey {
        case id, source, sourceKind, postedAt, fetchedAt, text, url, hasPhoto, hasVideo, place, urgency, keywordsMatched,
             clusterId, lsrType, magnitude, trust, independentSources, sourceType, origin, repostedBy, old, oldWhy, road, damage,
             trackRecord, verdict, stayClear, timeApproximate, timeUnknown
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? "Unknown source"
        sourceKind = (try? c.decodeIfPresent(LocalSourceKind.self, forKey: .sourceKind)) ?? .other
        let fetched = try? c.decodeIfPresent(Date.self, forKey: .fetchedAt)
        fetchedAt = fetched
        let posted = try? c.decodeIfPresent(Date.self, forKey: .postedAt)
        postedAt = posted ?? fetched ?? Date()
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        hasPhoto = (try? c.decodeIfPresent(Bool.self, forKey: .hasPhoto)) ?? false
        hasVideo = (try? c.decodeIfPresent(Bool.self, forKey: .hasVideo)) ?? false
        place = try? c.decodeIfPresent(LocalPlace.self, forKey: .place)
        urgency = try? c.decodeIfPresent(Int.self, forKey: .urgency)
        keywordsMatched = try? c.decodeIfPresent([String].self, forKey: .keywordsMatched)
        clusterId = try? c.decodeIfPresent(String.self, forKey: .clusterId)
        lsrType = try? c.decodeIfPresent(String.self, forKey: .lsrType)
        magnitude = try? c.decodeIfPresent(Double.self, forKey: .magnitude)
        trust = try? c.decodeIfPresent(LocalTrust.self, forKey: .trust)
        independentSources = try? c.decodeIfPresent(Int.self, forKey: .independentSources)
        sourceType = try? c.decodeIfPresent(String.self, forKey: .sourceType)
        origin = try? c.decodeIfPresent(LocalOrigin.self, forKey: .origin)
        repostedBy = try? c.decodeIfPresent(String.self, forKey: .repostedBy)
        old = try? c.decodeIfPresent(Bool.self, forKey: .old)
        oldWhy = try? c.decodeIfPresent(String.self, forKey: .oldWhy)
        road = try? c.decodeIfPresent(LocalRoad.self, forKey: .road)
        damage = try? c.decodeIfPresent(LocalDamage.self, forKey: .damage)
        trackRecord = try? c.decodeIfPresent(LocalTrackRecord.self, forKey: .trackRecord)
        verdict = try? c.decodeIfPresent(String.self, forKey: .verdict)
        stayClear = try? c.decodeIfPresent(Bool.self, forKey: .stayClear)
        timeApproximate = try? c.decodeIfPresent(Bool.self, forKey: .timeApproximate)
        timeUnknown = posted == nil ? true : (try? c.decodeIfPresent(Bool.self, forKey: .timeUnknown))
    }

    public var point: GeoPoint? { place?.point }

    /// The storm report category, for NWS / spotter reports.
    public var category: ReportCategory? {
        guard let t = lsrType, !t.isEmpty else { return nil }
        return ReportCategory(rawValue: t) ?? ReportParsers.lsrCategory(t)
    }

    /// A web link to the original, if it is a real http(s) address.
    public var link: URL? { Self.webLink(url) }

    static func webLink(_ s: String?) -> URL? {
        guard let s, let u = URL(string: s), u.scheme == "https" || u.scheme == "http" else { return nil }
        return u
    }
}

// MARK: - From Storm Radio's reports

public extension LocalReport {
    /// An NWS storm report, SpotterNetwork or mPING report from StormRadioCore (the radio already fetches these).
    init(_ r: StormReport, fetchedAt: Date? = nil) {
        let kind: LocalSourceKind
        let source: String
        switch r.source {
        case .nwsLSR:
            kind = .nwsLSR
            source = r.office.map { "NWS \(NWSOffices.office($0)?.city ?? NWSOffices.shortID($0))" } ?? "NWS storm report"
        case .spotterNetwork:
            kind = .spotterNetwork
            source = r.reporter.map { "SpotterNetwork: \($0)" } ?? "SpotterNetwork"
        case .mping:
            kind = .mping
            source = "mPING"
        }
        var text = Spoken.capitalizeFirst(r.typeText)
        if let m = r.magnitude {
            if r.category == .hail {
                text += String(format: " %.2f in", m)
            } else if let amount = r.amountText, r.windMph != nil || r.unit?.isEmpty == false {
                // Decimals kept: "Snow 0.3 in", "Freezing rain 0.25 in".
                text += r.isVisibility ? ", \(amount)" : " \(amount)"
            }
        }
        if let rep = r.reporter, r.source == .nwsLSR, !rep.isEmpty { text += " (\(Spoken.sentenceCase(rep)))" }
        if let remark = r.remark?.trimmingCharacters(in: .whitespacesAndNewlines), !remark.isEmpty { text += ". \(remark)" }
        let fips = r.state.flatMap { st in r.county.flatMap { CountyDirectory.search("\($0) \(st)", limit: 1).first?.fips } }
        self.init(
            id: "sr|" + r.id, source: source, sourceKind: kind, postedAt: r.eventTime, fetchedAt: fetchedAt ?? r.releasedTime,
            text: text, url: r.webLink?.absoluteString,
            place: LocalPlace(name: r.place.map(Spoken.lsrPlace), county: r.county, countyFIPS: fips, state: r.state,
                              lat: r.point.lat, lon: r.point.lon, precision: .exact),
            lsrType: r.category.rawValue,
            magnitude: r.magnitude)
    }
}
