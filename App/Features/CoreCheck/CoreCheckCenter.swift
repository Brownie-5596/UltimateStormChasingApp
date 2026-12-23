import SwiftUI
import Combine
import UIKit
import CoreLocation
import StormRadioCore
import ChaseKit
import MapCore
import MapToolsCore
import CoreCheckCore

/// Downloads what the core check needs, runs it, and speaks up when a storm you're near turns to "Stay out".
@MainActor
final class CoreCheckCenter: ObservableObject {
    static let shared = CoreCheckCenter()

    let store = CoreStore()
    @Published private(set) var scan: CoreScan?
    @Published private(set) var history = CoreHistory()
    /// Why the last storm download failed.
    @Published private(set) var problem: String?
    @Published private(set) var refreshing = false

    private var warnings: [WeatherAlert]?
    private var warningsAsOf: Date?
    private var reports: [StormReport]?
    private var reportsAsOf: Date?
    private var failures = 0
    private var lastTry = Date.distantPast
    private var lastReportsTry = Date.distantPast
    private var refreshTask: Task<Void, Never>?

    private var roads: (network: RoadNetwork, conditions: RoadConditions, at: GeoPoint, time: Date)?
    private var watch = CoreWatch()
    /// Storm cards you opened, by number.
    private var opened: [String: Date] = [:]
    private var lastMoved: Date?
    private var lastDataWords = Date.distantPast
    private var watching = false

    private var services: ChaseServices?
    private var cancellables = Set<AnyCancellable>()
    private let fetcher = URLSessionFetcher(timeout: 20)
    nonisolated static let headers: [String: String] = ["User-Agent": "UltimateChase/1.0 (personal storm chasing app)"]
    nonisolated static let warningsURL = URL(string: "https://api.weather.gov/alerts/active?status=actual&event=Tornado%20Warning,Severe%20Thunderstorm%20Warning,Flash%20Flood%20Warning")!

    private var model: AppModel { AppModel.shared }
    var settings: CoreCheckSettings { (services ?? ChaseServices.shared).chase.module(CoreCheckSettings.self) }

    func start(services: ChaseServices) {
        guard self.services == nil else { return }
        self.services = services
        MapLayerCenter.shared.register(StormCoresLayer(store: store))
        MapLayerCenter.shared.register(EchoTopsLayer())
        MapLayerCenter.shared.registerRoute(prefix: CoreCheckInfo.moduleID) { id in AnyView(CoreCheckCardView(stormID: id)) }
        // The last download, so there's something (with its age) without a signal.
        if let c = services.offline.cached(module: CoreCheckInfo.moduleID, name: "storms.json"), let s = try? CoreFeed.parse(c.data) { take([s]) }
        services.$chase.map { $0.module(CoreCheckSettings.self) }.removeDuplicates().dropFirst()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.drawCores() }
            .store(in: &cancellables)
    }

    // MARK: Downloads

    /// Gets the newest storms, warnings and reports. Not more often than every 45 seconds.
    func refresh() async {
        if let t = refreshTask { return await t.value }
        guard Date().timeIntervalSince(lastTry) >= 45 else { return }
        lastTry = Date()
        let t = Task { @MainActor in
            refreshing = true
            async let a: Void = loadStorms()
            async let b: Void = loadWarnings()
            async let c: Void = loadReports()
            _ = await (a, b, c)
            refreshing = false
            refreshTask = nil
        }
        refreshTask = t
        await t.value
    }

    private func loadStorms() async {
        let fetcher = fetcher, have = history.scans.map(\.time)
        do {
            let new = try await Task.detached(priority: .userInitiated) { () -> [(scan: CoreScan, data: Data)] in
                let files = CoreFeed.files(inListing: try await fetcher.get(CoreFeed.listingURL, headers: Self.headers))
                guard !files.isEmpty else { throw CoreFeed.ReadError.notStorms }
                var out: [(scan: CoreScan, data: Data)] = []
                for (i, u) in CoreFeed.wanted(files, have: have).enumerated() {
                    do {
                        let d = try await fetcher.get(u, headers: Self.headers)
                        out.append((try CoreFeed.parse(d), d))
                    } catch {
                        // Older scans only add the trend. The newest one matters.
                        if i == 0, !have.contains(files[files.count - 1].time) { throw error }
                    }
                }
                return out
            }.value
            failures = 0
            problem = nil
            take(new.map(\.scan))
            if let n = new.max(by: { $0.scan.time < $1.scan.time }), n.scan.time == scan?.time {
                _ = try? services?.offline.save(n.data, module: CoreCheckInfo.moduleID, name: "storms.json",
                                                meta: OfflineMeta(title: "Storm cores", source: "NOAA ProbSevere", downloadedAt: Date()))
            }
        } catch {
            failures += 1
            problem = error.localizedDescription
        }
        drawCores()
    }

    private func take(_ scans: [CoreScan]) {
        var h = history
        scans.forEach { h.add($0) }
        history = h
        scan = h.latest
        store.scan = h.latest
        drawCores()
    }

    private func drawCores() {
        MapLayerCenter.shared.setGeoJSON(StormCoresLayer.geoJSON(scan, near: model.youPoint, limits: settings.limits, now: Date()), source: StormCoresLayer.source)
    }

    private func loadWarnings() async {
        let fetcher = fetcher
        let got = await Task.detached(priority: .userInitiated) { () -> [WeatherAlert]? in
            if let d = try? await fetcher.get(Self.warningsURL, headers: Self.headers), let a = try? NWSAlertParser.parseCollection(d) { return a }
            // The Iowa Environmental Mesonet has them too.
            return try? await WeatherClient(fetcher: fetcher).backupWarnings()
        }.value
        guard let got else { return }
        warnings = got
        warningsAsOf = Date()
    }

    private func loadReports() async {
        guard Date().timeIntervalSince(lastReportsTry) >= 170 else { return }
        lastReportsTry = Date()
        let fetcher = fetcher
        guard let r = try? await WeatherClient(fetcher: fetcher).localStormReports(hours: 1) else { return }
        reports = r
        reportsAsOf = Date()
    }

    /// Downloads work. One failed try with a connection isn't "no signal" yet; two in a row are.
    private var online: Bool { model.network.connected && failures < 2 }

    // MARK: The check

    struct Result {
        var situation: CoreSituation
        /// The storm isn't in the newest radar data any more.
        var gone: Bool
        /// Miles from you to its edge now, and the direction from you to its middle. Nil without your position.
        var miles: Double?
        var bearing: Double?
        var checkedAt: Date
    }

    var moving: Bool {
        guard let l = model.location.location, abs(l.timestamp.timeIntervalSinceNow) < 60 else { return false }
        return l.speed > 2
    }

    /// `heading`: the way you'd drive, when you're parked and picked one.
    func check(_ storm: CoreStorm, heading picked: Double?) async -> Result {
        let now = Date(), you = model.livePoint
        let heading = MapToolsCenter.shared.heading ?? (moving ? nil : picked)
        var drive: CoreDrive?, why: String?
        if let you, let heading {
            if Geo.distanceMiles(you, storm.center) > 80 { why = "It's too far away to check the road." } else {
                await loadRoads(near: you)
                if let r = roads {
                    let got = await Task.detached(priority: .userInitiated) {
                        Swift.Result { try CoreDrive.check(from: you, heading: heading, storm: storm, network: r.network, conditions: r.conditions, now: now) }
                    }.value
                    switch got {
                    case .success(let d): drive = d
                    case .failure(let e): why = e.localizedDescription
                    }
                } else { why = CoreDrive.Failure.noRoads.localizedDescription }
            }
        } else { why = you == nil ? "Your position isn't known." : "The way you're heading isn't known." }
        let near = (scan?.storms ?? []).filter { o in
            o.id != storm.id && (Geo.distanceMiles(o.center, storm.center) <= 60 || you.map { Geo.distanceMiles(o.center, $0) <= 40 } ?? false)
        }
        // The app's own reports (spotters too) on top: more reports can only raise the risk.
        let s = CoreSituation(storm: storm, trend: history.trend(storm), others: near, now: now, online: online, warnings: warnings, warningsAsOf: warningsAsOf,
                              reports: reports.map { $0 + model.reports }, reportsAsOf: reportsAsOf, drive: drive, driveProblem: why)
        return Result(situation: s, gone: scan.map { !$0.storms.contains { $0.id == storm.id } } ?? true,
                      miles: you.map { storm.miles(to: $0, at: now) }, bearing: you.map { Geo.bearing(from: $0, to: storm.moved(to: now).center) }, checkedAt: now)
    }

    /// The roads around you and what's known about them, at most 2 minutes old.
    private func loadRoads(near you: GeoPoint) async {
        let tools = MapToolsCenter.shared
        await tools.loadRoads(near: you)
        guard let net = tools.store.network else { roads = nil; return }
        if let r = roads, r.network === net, Geo.distanceMiles(r.at, you) < 15, Date().timeIntervalSince(r.time) < 120 { return }
        let now = Date(), rules = tools.store.settings.rules
        var h = RoadHazards.unknown
        for source in tools.hazardSources {
            var slow = RoadHazards()
            for k in RoadHazards.Kind.allCases { slow.checks[k] = .notChecked(why: "it took too long") }
            h = h.merged(with: await Self.within(seconds: 5) { await source.roadHazards(near: you, miles: 90, now: now) } ?? slow)
        }
        let known = h
        let c = await Task.detached(priority: .userInitiated) { RoadConditions(network: net, rules: rules, hazards: known, now: now) }.value
        roads = (net, c, you, now)
    }

    /// The answer, or nil when it takes longer. Doesn't wait for a source that never finishes.
    private nonisolated static func within<T: Sendable>(seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
        let (stream, out) = AsyncStream<T?>.makeStream()
        let a = Task { out.yield(await work()) }
        let b = Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); out.yield(nil) }
        defer { a.cancel(); b.cancel() }
        for await v in stream { return v }
        return nil
    }

    // MARK: Watching the storms around you

    func open(_ storm: CoreStorm) {
        for id in history.ids(storm) { opened[id] = Date() }
    }

    /// Every minute. Downloads only while you're out: you moved in the last 3 hours or have a card open, or the Map is
    /// on screen with storm cores on.
    func watchNearby() async {
        guard !watching, let services else { return }
        watching = true
        defer { watching = false }
        let now = Date()
        if moving { lastMoved = now }
        opened = opened.filter { now.timeIntervalSince($0.value) < 3600 }
        let out = !opened.isEmpty || lastMoved.map { now.timeIntervalSince($0) < 3 * 3600 } ?? false
        let you = model.livePoint
        let near = you.map { y in (scan?.storms ?? []).contains { $0.miles(to: y, at: now) <= 40 } } ?? false
        if out {
            if near || now.timeIntervalSince(lastTry) >= 600 { await refresh() }
        } else if model.selectedTab == .map, UIApplication.shared.applicationState == .active,
                  services.chase.module(MapSettings.self).isVisible(CoreCheckInfo.layer(CoreCheckInfo.cores), profile: model.settings.activeProfileID),
                  now.timeIntervalSince(lastTry) >= (model.savingData ? 600 : 240) { await refresh() }
        // Old cores change color, then leave the map.
        drawCores()
        // Only from a live position: with location updates off, the last one can be miles away.
        guard out, model.location.running, let you, let scan else { return }

        var list: [(storm: CoreStorm, miles: Double)] = []
        for s in scan.storms {
            let m = s.miles(to: you, at: now)
            if m <= 15 { list.append((storm: s, miles: m)) }
        }
        list.sort { $0.miles < $1.miles }
        for (storm, miles) in list.prefix(4) {
            let r = await check(storm, heading: nil)
            let v = CoreVerdict.check(r.situation, limits: settings.limits), ids = history.ids(storm)
            let place = CoreWatch.Place(milesFromCore: miles, drive: r.situation.drive)
            guard watch.update(ids: ids, verdict: v, place: place, opened: ids.contains { opened[$0] != nil }, now: Date()), settings.speak else { continue }
            if !v.reasons.contains(where: { $0.level == .stayOut && $0.kind != .data }) {
                // The same missing data for every storm around: once is enough.
                guard Date().timeIntervalSince(lastDataWords) > 1800 else { continue }
                lastDataWords = Date()
            }
            let tracked = storm.tracked
            let esc = await Self.within(seconds: 12) { await MapToolsCenter.shared.escape(from: you, storm: tracked) }
            let text = CoreWatch.spoken(v, place: place, miles: miles, bearing: r.bearing ?? 0, escape: esc)
            model.deliverFromModule([Announcement(date: Date(), category: .stormTrack, title: "Core check: stay out", spokenText: text,
                                                  detailText: v.reasons.map { "\($0.level.title): \($0.text)" }.joined(separator: "\n") + "\n\n" + CoreVerdict.always,
                                                  mode: .toneThenSpeak, tone: .tripleBeep, priority: 8, canInterrupt: false, kind: "Core check", point: storm.center)])
            // One at a time: the next storm gets its turn a minute later.
            return
        }
    }
}
