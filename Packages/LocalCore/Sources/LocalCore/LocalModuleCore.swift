import Foundation
import ChaseKit
import StormRadioCore

/// Module manifest (registered by `App/Features/Local/LocalModule.swift`).
public enum LocalInfo {
    public static let moduleID = "local"
    public static let feedSection = "feed.local"
    public static let settingsPage = "local.settings"
    public static let mapLayer = "local.reports"
    public static let pollJob = "local.poll"
    public static let historyJob = "local.history-prune"
    public static let positionJob = "local.engine-position"

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Local reports",
        sections: [ModuleSection(id: feedSection, tab: .feed, title: "Local", systemImage: "megaphone", order: 0)],
        settingsPages: [SettingsPage(id: settingsPage, title: "Local reports & who to call", systemImage: "megaphone", order: 40)],
        mapLayers: [MapLayerInfo(id: mapLayer, title: "Local reports", group: .weather, systemImage: "megaphone",
                                 defaultVisible: true, order: 40)],
        jobs: [
            // Small JSON downloads; Data Saver doubles the interval. Urgent items still arrive within a few minutes.
            BackgroundJob(id: pollJob, title: "Check local report sources", everySeconds: 90, dataUse: .light),
            BackgroundJob(id: historyJob, title: "Tidy old local report history", everySeconds: 6 * 3600, dataUse: .none,
                          onlyWhileMonitoring: false),
            // Under 1 KB each, and only while a chase is open.
            BackgroundJob(id: positionJob, title: "Tell your PC roughly where you are", everySeconds: 300, dataUse: .none,
                          onlyWhileMonitoring: false),
        ])
}

// MARK: - Settings

/// Which sources Feed › Local reads.
public struct LocalSourceSettings: Codable, Hashable, Sendable {
    /// The background engine's `local-reports` feed (spec 05; address in Settings › Chasing › Background engine).
    public var engine: Bool
    /// NWS storm reports, SpotterNetwork and mPING reports the radio already downloads.
    public var stormReports: Bool
    /// IEMBot: storm reports, special weather statements and damage surveys from the NWS offices around you.
    public var iembot: Bool
    public var bluesky: [BlueskyAccount]
    /// Bluesky searches ("tornado Grand Forks"). Only the newest 25 posts per search (paging needs a login).
    public var blueskySearches: [String]
    public var rss: [RSSSource]
    /// Show example engine items (to see how the feed works before the engine is running).
    public var showSamples: Bool

    public init(engine: Bool = true, stormReports: Bool = true, iembot: Bool = true, bluesky: [BlueskyAccount] = [],
                blueskySearches: [String] = [], rss: [RSSSource] = [], showSamples: Bool = false) {
        self.engine = engine
        self.stormReports = stormReports
        self.iembot = iembot
        self.bluesky = bluesky
        self.blueskySearches = blueskySearches
        self.rss = rss
        self.showSamples = showSamples
    }
}

/// Reading high-urgency items aloud through the radio.
public struct LocalSpeechSettings: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// Read items at least this urgent.
    public var minUrgency: LocalUrgency
    /// Only items within this many miles (0 = any distance; items with no place are read only when this is 0).
    public var maxMiles: Double
    /// Tone before the words (Storm Radio tone id).
    public var tone: String
    /// Queue priority (1–10). Tornado warnings use 8 and up; local reports stay below and never interrupt.
    public var priority: Int
    /// Don't read items older than this many minutes.
    public var maxAgeMinutes: Double

    public init(enabled: Bool = false, minUrgency: LocalUrgency = .critical, maxMiles: Double = 40, tone: String = "chimeUp",
                priority: Int = 6, maxAgeMinutes: Double = 20) {
        self.enabled = enabled
        self.minUrgency = minUrgency
        self.maxMiles = maxMiles
        self.tone = tone
        self.priority = priority
        self.maxAgeMinutes = maxAgeMinutes
    }
}

/// Everything Feed › Local stores, in `chase-settings.json` under `modules.local`.
public struct LocalSettings: ModuleSettings {
    public static let moduleID = LocalInfo.moduleID
    public static let defaults = LocalSettings()

    public var keywords: UrgencyKeywords
    public var mutes: LocalMuteRules
    public var scope: LocalCountyScope
    public var radiusMiles: Double
    public var maxAgeHours: Double
    public var hideUnplaced: Bool
    /// Plain newest-first order instead of urgency ranking.
    public var newestFirst: Bool
    public var merge: LocalMergeSettings
    public var sources: LocalSourceSettings
    public var speech: LocalSpeechSettings
    public var whoToCall: WhoToCallOverrides
    public var reporter: ReporterInfo
    /// Delete history days older than this (0 = keep everything).
    public var keepHistoryDays: Int

    public init(keywords: UrgencyKeywords = .defaults, mutes: LocalMuteRules = LocalMuteRules(), scope: LocalCountyScope = .withinMiles,
                radiusMiles: Double = 120, maxAgeHours: Double = 12, hideUnplaced: Bool = false, newestFirst: Bool = false,
                merge: LocalMergeSettings = .defaults, sources: LocalSourceSettings = LocalSourceSettings(),
                speech: LocalSpeechSettings = LocalSpeechSettings(), whoToCall: WhoToCallOverrides = WhoToCallOverrides(),
                reporter: ReporterInfo = ReporterInfo(hashtags: ["#ndwx"]), keepHistoryDays: Int = 0) {
        self.keywords = keywords
        self.mutes = mutes
        self.scope = scope
        self.radiusMiles = radiusMiles
        self.maxAgeHours = maxAgeHours
        self.hideUnplaced = hideUnplaced
        self.newestFirst = newestFirst
        self.merge = merge
        self.sources = sources
        self.speech = speech
        self.whoToCall = whoToCall
        self.reporter = reporter
        self.keepHistoryDays = keepHistoryDays
    }

    public var filter: LocalFilter {
        LocalFilter(mutes: mutes, scope: scope, radiusMiles: radiusMiles, maxAgeHours: maxAgeHours, hideUnplaced: hideUnplaced)
    }

    public var merger: LocalMerger { LocalMerger(settings: merge, ranker: UrgencyRanker(keywords: keywords)) }
}

// MARK: - Speech

/// Decides which items the radio reads and what it says.
public struct LocalSpeechPolicy: Sendable {
    public var settings: LocalSpeechSettings

    public init(settings: LocalSpeechSettings) { self.settings = settings }

    public func shouldSpeak(_ c: LocalCluster, alreadySpoken: Set<String>, you: GeoPoint?, now: Date) -> Bool {
        guard settings.enabled, !c.isOld, !c.isTimeUnknown, !c.isOnlyReopening, c.verdict != "false", c.urgency.level >= settings.minUrgency, !alreadySpoken.contains(c.speechKey) else { return false }
        guard now.timeIntervalSince(c.shownAt) <= settings.maxAgeMinutes * 60 else { return false }
        if settings.maxMiles > 0 {
            guard let you, let p = c.point else { return false }
            return Geo.distanceMiles(you, p) <= settings.maxMiles
        }
        return true
    }

    /// "Local report from Omaha Scanner, 12 miles southwest, near Bennington: people trapped in a rollover on
    /// Highway 36." Plain words for speech (no links, handles or emoji).
    public func spokenText(_ c: LocalCluster, you: GeoPoint?, now: Date = Date()) -> String {
        let r = c.primary
        // Only when you tap Read aloud: `shouldSpeak` never says yes to these.
        if c.isOnlyReopening, let line = c.reopenLine(nil, now: now) {
            return LocalText.speakable(line.replacingOccurrences(of: "Check 511", with: "Check 5 1 1")) + "."
        }
        var s = c.independentSources > 1 && c.disagreeing.isEmpty && c.sources.count > 1 ? "Local report from \(c.sources.count) sources" : "Local report from \(LocalText.speakable(r.source))"
        if c.trust == .unconfirmed { s = c.independentSources > 1 ? s : "Not confirmed. " + s }
        let rough = c.place?.precision?.isRough == true
        if !rough, let you, let p = c.point {
            let d = Geo.distanceMiles(you, p)
            s += d < 1 ? ", at your location" : ", \(Spoken.distance(d)) \(Compass.name(for: Geo.bearing(from: you, to: p)))"
        }
        if let name = c.place?.name, !name.isEmpty {
            // Rough: only the area the source covers, so no distance and no claim that it's there.
            if rough { s += ", exact place not given" } else { s += name.lowercased().hasPrefix("near ") ? ", \(name)" : ", near \(name)" }
        }
        if c.isTimeUnknown { s += ", time unknown" }
        var body = LocalText.speakable(r.text)
        if body.count > 280 { body = Spoken.firstSentence(body) }
        return s + ": " + body
    }

    /// What the radio says about the weather itself, blowing snow and close lightning included. A local report never makes one of these wait.
    public static let weatherService: Set<AnnouncementCategory> = [.warning, .update, .location, .path, .watch, .md, .stormTrack, .blowingSnow, .lightning]

    /// The core check uses the storm category, but it gives way to everything: a local report doesn't wait for it or stop for it.
    private static func isWeatherService(_ a: Announcement) -> Bool { weatherService.contains(a.category) && !a.givesWay }

    /// Is one of them being read or waiting? Then a local report isn't put in the queue at all.
    public static func mustWait(current: Announcement?, queue: [Announcement]) -> Bool {
        ([current].compactMap { $0 } + queue).contains(where: isWeatherService)
    }

    /// A local report is being read and something from the weather service is waiting: cut the local report off.
    public static func mustYield(current: Announcement?, queue: [Announcement]) -> Bool {
        guard let c = current, c.category == .localReport || c.kind == speechKind else { return false }
        return queue.contains(where: isWeatherService)
    }

    /// How the radio recognizes these (Radio additions gives them their own settings).
    public static let speechKind = "Local report"

    /// Short title for the radio's feed ("Urgent local report: Omaha Scanner").
    public func title(_ c: LocalCluster) -> String {
        "\(c.urgency.level.label) local report: \(c.primary.source)"
    }
}

// MARK: - Map layer data

/// GeoJSON for the "Local reports" map layer (spec 01's map engine reads it; until then the app draws its own map).
public enum LocalMapLayer {
    /// A FeatureCollection with one point per group that has a place. Properties: id, title, text, source, sources,
    /// urgency (0–3), urgencyLabel, firstAt, lastAt (ISO 8601), hasPhoto, hasVideo, url, count.
    public static func geoJSON(_ clusters: [LocalCluster]) -> Data {
        let iso = ISO8601DateFormatter()
        let features: [[String: Any]] = clusters.compactMap { c in
            guard let p = c.point else { return nil }
            let r = c.primary
            var props: [String: Any] = [
                "id": c.id, "title": c.place?.label ?? r.source, "text": r.text, "source": r.source,
                "sources": c.sources, "urgency": c.urgency.level.rawValue, "urgencyLabel": c.urgency.level.label,
                "firstAt": iso.string(from: c.firstAt), "lastAt": iso.string(from: c.lastAt),
                "hasPhoto": c.hasPhoto, "hasVideo": c.hasVideo, "count": c.reports.count,
            ]
            if let u = r.url { props["url"] = u }
            return ["type": "Feature", "geometry": ["type": "Point", "coordinates": [p.lon, p.lat]], "properties": props]
        }
        let obj: [String: Any] = ["type": "FeatureCollection", "features": features]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
    }
}

// MARK: - Sample engine feed

/// Example items in the engine's `local-reports` format, shown when "Show example items" is on (before spec 05's
/// engine runs). Placed around Grand Forks and Omaha, timed relative to `now`.
public enum LocalSamples {
    public static func feed(now: Date = Date()) -> RemoteFeed<LocalReport> {
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        var items = [
            LocalReport(id: "sample-1", source: "Example: Grand Forks County Sheriff", sourceKind: .facebook, postedAt: ago(4),
                        text: "EXAMPLE: Semi rolled over on I-29 near mile marker 138, driver trapped. Emergency crews en route. Avoid the area.",
                        hasPhoto: true,
                        place: LocalPlace(name: "I-29 MM 138", county: "Grand Forks", countyFIPS: "38035", state: "ND",
                                          lat: 47.86, lon: -97.13, precision: .exact)),
            LocalReport(id: "sample-2", source: "Example: Valley News Live", sourceKind: .x, postedAt: ago(6),
                        text: "EXAMPLE: Reports of a rollover with someone trapped on I-29 south of Grand Forks.",
                        place: LocalPlace(name: "Grand Forks", county: "Grand Forks", countyFIPS: "38035", state: "ND",
                                          lat: 47.90, lon: -97.07, precision: .town)),
            LocalReport(id: "sample-3", source: "Example: Nodak Electric", sourceKind: .rss, postedAt: ago(25),
                        text: "EXAMPLE: Outages near Larimore after strong winds. Crews are working to restore power.",
                        place: LocalPlace(name: "Larimore", county: "Grand Forks", countyFIPS: "38035", state: "ND",
                                          lat: 47.909, lon: -97.627, precision: .town)),
            LocalReport(id: "sample-4", source: "Example: Omaha Scanner", sourceKind: .x, postedAt: ago(12),
                        text: "EXAMPLE: Trees down blocking Blondo St at 120th. OPPD notified of lines down.", hasVideo: true,
                        place: LocalPlace(name: "Omaha", county: "Douglas", countyFIPS: "31055", state: "NE",
                                          lat: 41.27, lon: -96.10, precision: .town)),
            LocalReport(id: "sample-5", source: "Example: NWS Omaha", sourceKind: .nwsText, postedAt: ago(40),
                        text: "EXAMPLE: Special Weather Statement: strong thunderstorm with pea to dime size hail near Blair.",
                        place: LocalPlace(name: "Blair", county: "Washington", countyFIPS: "31177", state: "NE",
                                          lat: 41.54, lon: -96.13, precision: .town)),
        ]
        items[0].trust = .official
        items[1].trust = .known
        items[2].trust = .official
        items[3].trust = .known
        items[3].road = LocalRoad(status: .blocked, route: "Blondo St")
        items[3].damage = LocalDamage(kinds: ["trees", "lines"])
        return RemoteFeed(feed: "local-reports", generated: now, items: items)
    }
}
