import SwiftUI
import StormRadioCore
import ChaseKit
import LocalCore

/// How one source did on the last check (shown in Feed › Local › Sources).
struct LocalSourceStatus: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var updated: Date?
    var count: Int
    var error: String?
    /// The engine feed came from the saved copy (no signal).
    var fromCache = false
}

/// Feed › Local's state: every report seen recently, merged into groups. One instance, kept for the whole app run so
/// switching tabs never loses anything. Polled by the module's background job (while monitoring) and by the feed
/// screen while it's open.
@MainActor
final class LocalStore: ObservableObject {
    static let shared = LocalStore()

    /// Reports from the last 24 hours, by id.
    @Published private(set) var reports: [String: LocalReport] = [:]
    /// Every report merged into groups (not filtered; the view filters with the current settings).
    @Published private(set) var clusters: [LocalCluster] = []
    @Published private(set) var status: [String: LocalSourceStatus] = [:]
    @Published private(set) var loading = false
    @Published private(set) var lastRefresh: Date?

    let history = LocalHistory(directory: Storage.support.appendingPathComponent("LocalReports", isDirectory: true))
    /// Groups whose closure a state's 511 has listed since the app started, and which state, so "no longer listed" can be told from
    /// "never was".
    private(set) var listed511: [String: String] = [:]
    private var spoken: Set<String> = []
    private var lastFetch: [String: Date] = [:]
    private var mergeSettings: LocalMergeSettings?
    private var keywords: UrgencyKeywords?
    static let keepHours: Double = 24

    // MARK: Startup

    /// Loads the last day from history so the feed isn't empty after a relaunch (and isn't read aloud again).
    func loadRecentHistory() {
        let now = Date()
        let recent = history.reports(from: now.addingTimeInterval(-Self.keepHours * 3600), to: now)
        for r in recent { reports[r.id] = r }
        spoken.formUnion(recent.map(\.id))
        remerge(settings: ChaseServices.shared.chase.module(LocalSettings.self))
    }

    // MARK: Refresh

    /// Checks every source that's due. `force` checks all of them now (pull to refresh).
    func refresh(services: ChaseServices, model: AppModel, force: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let settings = services.chase.module(LocalSettings.self)
        let src = settings.sources
        let now = Date()
        let you = model.youPoint
        let saving = model.savingData
        var incoming: [LocalReport] = []

        func due(_ key: String, every seconds: Double) -> Bool {
            if force { return true }
            let every = saving ? max(seconds * 2, 120) : seconds
            return now.timeIntervalSince(lastFetch[key] ?? .distantPast) >= every
        }

        // 1. The background engine (spec 05).
        if src.engine {
            if due("engine", every: Double(max(30, services.chase.remoteFeeds.pollSeconds))) {
                lastFetch["engine"] = now
                do {
                    let result = try await services.remoteFeeds.fetch("local-reports", as: LocalReport.self)
                    incoming += result.feed.items
                    EngineConnection.shared.record(result, at: Date())
                    setStatus("Background engine", count: result.feed.items.count, error: result.error, fromCache: result.fromCache,
                              updated: result.fetchedAt)
                } catch {
                    let message = (error as? RemoteFeedError) == .notConfigured
                        ? "Not set up yet (Settings › Chasing › Background engine)." : error.localizedDescription
                    setStatus("Background engine", count: 0, error: message)
                    EngineConnection.shared.recordFailure(message)
                }
            }
        } else {
            status["Background engine"] = nil
        }
        if src.showSamples { incoming += LocalSamples.feed(now: now).items }

        // 2. Storm reports the radio already downloads (NWS LSRs, SpotterNetwork, mPING).
        if src.stormReports {
            let list = model.reports.map { LocalReport($0, fetchedAt: now) }
            incoming += list
            setStatus("NWS & spotter reports (from the radio)", count: list.count,
                      error: model.monitoring ? nil : "Updates while the radio is monitoring.")
        }

        // 3. Free sources the app reads itself, in parallel.
        var jobs: [FetchJob] = []
        let geocoder = LocalGeocoder()
        if src.iembot {
            for office in nearbyOffices(model: model, you: you) where due("iembot-\(office)", every: 120) {
                if let url = LocalSources.iembotURL(office: office) {
                    jobs.append(FetchJob(key: "iembot-\(office)", name: "NWS \(NWSOffices.office(office)?.city ?? office) (IEMBot)",
                                         url: url, kind: .iembot))
                }
            }
        }
        for acct in src.bluesky where acct.states.isEmpty || acct.states.contains(model.yourCounty?.state ?? "") {
            if due("bsky-\(acct.handle)", every: 90), let url = LocalSources.blueskyAuthorFeedURL(handle: acct.handle) {
                jobs.append(FetchJob(key: "bsky-\(acct.handle)", name: acct.displayName, url: url, kind: .bluesky(name: acct.name)))
            }
        }
        for q in src.blueskySearches where !q.trimmingCharacters(in: .whitespaces).isEmpty {
            if due("bsearch-\(q)", every: 120),
               let url = LocalSources.blueskySearchURL(query: q, since: now.addingTimeInterval(-6 * 3600)) {
                jobs.append(FetchJob(key: "bsearch-\(q)", name: "Bluesky search: \(q)", url: url, kind: .bluesky(name: nil)))
            }
        }
        for feed in src.rss where feed.states.isEmpty || feed.states.contains(model.yourCounty?.state ?? "") {
            if due("rss-\(feed.id)", every: 180), let url = URL(string: feed.url) {
                jobs.append(FetchJob(key: "rss-\(feed.id)", name: feed.name, url: url, kind: .rss))
            }
        }
        for j in jobs { lastFetch[j.key] = now }
        let results = await Self.fetchAll(jobs, geocoder: geocoder, near: you)
        for r in results {
            incoming += r.reports
            setStatus(r.name, count: r.reports.count, error: r.error)
        }

        ingest(incoming, settings: settings, now: now)
        lastRefresh = now
        speakNew(settings: settings, model: model, now: now)
    }

    /// Adds reports, forgets old ones, saves history and merges again.
    func ingest(_ incoming: [LocalReport], settings: LocalSettings, now: Date = Date()) {
        var newOnes: [LocalReport] = []
        var changed = false
        for var r in incoming {
            if r.fetchedAt == nil { r.fetchedAt = now }
            // Work out the county once here, so filtering stays quick.
            if r.place?.countyFIPS == nil, let c = r.place?.resolvedCounty { r.place?.countyFIPS = c.fips }
            if let v = EngineConnection.shared.votes[r.id] { r.verdict = v }
            if let old = reports[r.id] {
                r.fetchedAt = old.fetchedAt ?? r.fetchedAt
                if old != r { reports[r.id] = r; changed = true }
            } else {
                reports[r.id] = r
                newOnes.append(r)
            }
        }
        let cutoff = now.addingTimeInterval(-Self.keepHours * 3600)
        reports = reports.filter { $0.value.postedAt >= cutoff }
        // Example items aren't kept in the history.
        history.append(newOnes.filter { !$0.id.hasPrefix("sample-") })
        EngineConnection.shared.keepVotes(for: Set(reports.keys))
        remerge(settings: settings, force: changed || !newOnes.isEmpty)
    }

    /// Shows your true / false answers right away.
    func applyVotes(_ ids: [String]) {
        for id in ids where reports[id] != nil { reports[id]?.verdict = EngineConnection.shared.votes[id] }
        remerge(settings: ChaseServices.shared.chase.module(LocalSettings.self))
    }

    /// Remembers which closures 511 lists right now.
    func note511(_ roads: Official511) {
        let ids = Set(clusters.map(\.id))
        listed511 = listed511.filter { ids.contains($0.key) }
        for c in clusters {
            if case .listed(let o)? = roads.match(c), !o.noTravel { listed511[c.id] = o.state }
        }
    }

    /// Merges again (when reports or the merge / keyword settings changed).
    func remerge(settings: LocalSettings, force: Bool = true) {
        guard force || mergeSettings != settings.merge || keywords != settings.keywords else { return }
        mergeSettings = settings.merge
        keywords = settings.keywords
        clusters = settings.merger.merge(Array(reports.values))
    }

    private func setStatus(_ name: String, count: Int, error: String?, fromCache: Bool = false, updated: Date = Date()) {
        status[name] = LocalSourceStatus(name: name, updated: updated, count: count, error: error, fromCache: fromCache)
    }

    /// The NWS offices around you (your county's offices plus the ones the radio's office feed follows).
    private func nearbyOffices(model: AppModel, you: GeoPoint?) -> [String] {
        var list: [String] = model.yourCounty?.offices ?? []
        for o in model.feedOffices where !list.contains(NWSOffices.shortID(o)) { list.append(NWSOffices.shortID(o)) }
        if list.isEmpty, let you {
            list = CountyDirectory.within(miles: 60, of: you).flatMap { $0.county.offices }.reduce(into: []) { acc, o in
                if !acc.contains(o) { acc.append(o) }
            }
        }
        return Array(list.prefix(4))
    }

    // MARK: Filtering

    func context(model: AppModel) -> LocalFilterContext {
        var warned = Set<String>()
        for info in model.activeAlerts where info.inRange && info.alert.event.localizedCaseInsensitiveContains("warning") {
            for c in CountyDirectory.counties(for: info.alert) { warned.insert(c.fips) }
        }
        return LocalFilterContext(you: model.youPoint, yourCountyFIPS: model.yourCounty?.fips,
                                  warnedCountyFIPS: warned, now: Date())
    }

    func visible(settings: LocalSettings, model: AppModel) -> [LocalCluster] {
        let ctx = context(model: model)
        let shown = settings.filter.apply(clusters, context: ctx)
        return LocalRanking.sorted(shown, now: ctx.now, newestFirst: settings.newestFirst)
    }

    /// How many groups the filters hide right now.
    func hiddenCount(settings: LocalSettings, model: AppModel) -> Int {
        clusters.count - settings.filter.apply(clusters, context: context(model: model)).count
    }

    // MARK: Speech

    /// Reads new high-urgency items through the radio. Its own tone and priority (below warnings), never interrupts,
    /// and nothing is read while the radio is snoozed.
    private func speakNew(settings: LocalSettings, model: AppModel, now: Date) {
        let policy = LocalSpeechPolicy(settings: settings.speech)
        let you = model.youPoint
        let candidates = visible(settings: settings, model: model).filter {
            policy.shouldSpeak($0, alreadySpoken: spoken, you: you, now: now)
        }
        // A warning is being read or waiting: say nothing, and look again at the next check.
        if settings.speech.enabled, !candidates.isEmpty,
           LocalSpeechPolicy.mustWait(current: model.speech.current, queue: model.speech.queue) { return }
        // Everything seen counts as handled, so turning speech on later doesn't read a backlog.
        spoken.formUnion(clusters.map(\.id))
        guard settings.speech.enabled, !model.isSnoozed else { return }
        for c in candidates.prefix(2) {
            let a = Announcement(
                id: "local-\(c.id)", date: now, category: .report, title: policy.title(c), spokenText: policy.spokenText(c, you: you),
                detailText: c.primary.text, mode: settings.speech.tone == "none" ? .speak : .toneThenSpeak,
                tone: ToneID(rawValue: settings.speech.tone), priority: min(7, max(1, settings.speech.priority)),
                canInterrupt: false, notify: false, link: c.primary.link, kind: LocalSpeechPolicy.speechKind, point: c.point)
            model.speech.enqueue(a)
        }
    }

    // MARK: Network

    enum FetchKind: Sendable {
        case iembot
        case bluesky(name: String?)
        case rss
    }

    struct FetchJob: Sendable {
        var key: String
        var name: String
        var url: URL
        var kind: FetchKind
    }

    struct FetchResult: Sendable {
        var name: String
        var reports: [LocalReport]
        var error: String?
    }

    nonisolated static func fetchAll(_ jobs: [FetchJob], geocoder: LocalGeocoder, near: GeoPoint?) async -> [FetchResult] {
        await withTaskGroup(of: FetchResult.self) { group in
            for job in jobs {
                group.addTask { await fetch(job, geocoder: geocoder, near: near) }
            }
            var out: [FetchResult] = []
            for await r in group { out.append(r) }
            return out
        }
    }

    nonisolated static func fetch(_ job: FetchJob, geocoder: LocalGeocoder, near: GeoPoint?) async -> FetchResult {
        var req = URLRequest(url: job.url, timeoutInterval: 20)
        req.setValue("UltimateChase/1.0 (personal storm chasing app)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return FetchResult(name: job.name, reports: [], error: "Didn't load (HTTP \(http.statusCode)).")
            }
            let now = Date()
            switch job.kind {
            case .iembot:
                let items = LocalSources.parseRSS(data)
                return FetchResult(name: job.name, reports: LocalSources.reports(
                    fromRSS: items, sourceName: job.name.replacingOccurrences(of: " (IEMBot)", with: ""), kind: .nwsText,
                    iembot: true, fetchedAt: now, geocoder: geocoder, near: near))
            case .bluesky(let name):
                let list = try LocalSources.parseBluesky(data, sourceName: name?.isEmpty == false ? name : nil, fetchedAt: now,
                                                         geocoder: geocoder, near: near)
                return FetchResult(name: job.name, reports: list)
            case .rss:
                let items = LocalSources.parseRSS(data)
                return FetchResult(name: job.name, reports: LocalSources.reports(
                    fromRSS: items, sourceName: job.name, fetchedAt: now, geocoder: geocoder, near: near))
            }
        } catch {
            return FetchResult(name: job.name, reports: [], error: error.localizedDescription)
        }
    }
}
