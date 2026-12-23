import SwiftUI
import Combine
import UIKit
import CoreLocation
import StormRadioCore
import ChaseKit
import MapCore
import HazardsCore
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

    /// Goes up when warnings, storms or reports arrive, each on its own: an open card is worked out again right away.
    @Published private(set) var news = 0

    private var warnings: [WeatherAlert]?
    private var warningsAsOf: Date?
    private var reports: [StormReport]?
    private var reportsAsOf: Date?
    private var failures = 0
    private var lastTry = Date.distantPast
    private var lastReportsTry = Date.distantPast
    private var refreshTask: Task<Void, Never>?

    /// The network is only borrowed: when Map tools lets it go to load the next one, it's gone here too, so two aren't in
    /// memory at once.
    private struct Roads { weak var network: RoadNetwork?; var conditions: RoadConditions; var at: GeoPoint; var time: Date; var marks: [HazardMark] }
    private var roads: Roads?
    private var watch = CoreWatch()
    /// Storm cards you opened, by number.
    private var opened: [String: Date] = [:]
    private var lastMoved: Date?
    private var lastDataWords = Date.distantPast
    private var watching = false
    /// Checking the storms around you now, and something new came in meanwhile.
    private var looking = false, lookAgain = false
    /// This device's positions of the last 5 minutes.
    private var fixes: [PositionFix] = []
    /// When waiting for a position last failed.
    private var noPosition = Date.distantPast
    /// Messages that wait for the radio or were cut off, by announcement.
    private var talks: [String: Talk] = [:]
    private var lost = CoreLostPosition()
    /// Storm numbers whose end was said.
    private var saidGone: Set<String> = []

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
        model.speech.willStart = { [weak self] a in
            guard let self else { return a }
            return self.starting(a)
        }
        model.location.$location.compactMap { $0 }
            .sink { [weak self] l in self?.take(l) }
            .store(in: &cancellables)
        services.$chase.map { $0.module(CoreCheckSettings.self) }.removeDuplicates().dropFirst()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.drawCores() }
            .store(in: &cancellables)
        // Turned off: at once, also in the middle of a sentence.
        services.$chase.map { $0.module(CoreCheckSettings.self).speak }.removeDuplicates().dropFirst().filter { !$0 }
            .sink { [weak self] _ in
                self?.talks = [:]
                self?.model.speech.stopGivingWay()
            }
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
            let urls = try await Task.detached(priority: .userInitiated) { () -> [(url: URL, newest: Bool)] in
                let files = CoreFeed.files(inListing: try await fetcher.get(CoreFeed.listingURL, headers: Self.headers))
                guard !files.isEmpty else { throw CoreFeed.ReadError.notStorms }
                return CoreFeed.wanted(files, have: have).map { (url: $0, newest: $0 == files[files.count - 1].url) }
            }.value
            for (u, isNewest) in urls {
                let got = await Task.detached(priority: .userInitiated) { () -> Swift.Result<(scan: CoreScan, data: Data), Error> in
                    do {
                        let d = try await fetcher.get(u, headers: Self.headers)
                        return .success((try CoreFeed.parse(d), d))
                    } catch { return .failure(error) }
                }.value
                switch got {
                case .success(let n):
                    // The newest file comes first and is used right away; the older ones add the trend.
                    let newest = scan.map { $0.time < n.scan.time } ?? true
                    take([n.scan])
                    guard newest else { continue }
                    _ = try? services?.offline.save(n.data, module: CoreCheckInfo.moduleID, name: "storms.json",
                                                    meta: OfflineMeta(title: "Storm cores", source: "NOAA ProbSevere", downloadedAt: Date()))
                case .failure(let e):
                    if isNewest { throw e }
                }
            }
            failures = 0
            problem = nil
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
        changed()
    }

    /// Something new: open cards and the watch look again without waiting for the other downloads.
    private func changed() {
        news += 1
        if watching { Task { await look() } }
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
        changed()
    }

    private func loadReports() async {
        guard Date().timeIntervalSince(lastReportsTry) >= 170 else { return }
        lastReportsTry = Date()
        let fetcher = fetcher
        guard let r = try? await WeatherClient(fetcher: fetcher).localStormReports(hours: 1) else { return }
        reports = r
        reportsAsOf = Date()
        changed()
    }

    /// Downloads work. One failed try with a connection isn't "no signal" yet; two in a row are.
    private var online: Bool { model.network.connected && failures < 2 }

    // MARK: The check

    struct Result {
        var situation: CoreSituation
        /// Miles from you to its edge now, and the direction from you to its middle. Nil without your position.
        var miles: Double?
        var bearing: Double?
        var checkedAt: Date
        /// When your position was measured, and why it couldn't be used.
        var positionTime: Date?
        var positionProblem: String?
    }

    private func take(_ l: CLLocation) {
        guard let f = PositionFix(point: GeoPoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude), time: l.timestamp, accuracyMeters: l.horizontalAccuracy,
                                  speedMPH: l.speed >= 0 ? l.speed * 2.23694 : nil), fixes.last.map({ f.time > $0.time }) ?? true else { return }
        fixes.append(f)
        fixes.removeAll { f.time.timeIntervalSince($0.time) > 300 }
    }

    /// Unknown speed is never "parked".
    var motion: CoreMotion { CoreMotion.state(fixes, now: Date()) }

    /// For the sample log: you're moving, or you were a few minutes ago and your speed isn't known now.
    var mayBeMoving: Bool {
        switch motion {
        case .parked: return false
        case .moving: return true
        case .unknown: return lastMoved.map { Date().timeIntervalSince($0) < 600 } ?? false
        }
    }

    /// Whether your position can be used now. Stricter than the ways out and the list of places to stop: no more than 60
    /// seconds old while you move, or 90 when it was measured standing still.
    private var position: CorePosition { CorePosition.of(MapToolsCenter.shared.fix, now: Date()) }

    /// Your position if it's new enough to use, without asking for one.
    var goodPoint: GeoPoint? { position == .good ? MapToolsCenter.shared.fix?.point : nil }

    /// Your position now, asked for again when it's old. Nil when there's none good enough.
    @discardableResult
    func here() async -> GeoPoint? {
        // Waiting for one takes 8 seconds: not for every storm in a row when there's none to be had.
        if position == .good || Date().timeIntervalSince(noPosition) > 40 {
            if position != .good { HazardsCenter.shared.refreshPosition(force: true) }
            _ = await MapToolsCenter.shared.freshPosition()
            // Standing still, that one is happy with an older position than this.
            for _ in 0..<10 where position != .good { try? await Task.sleep(nanoseconds: 400_000_000) }
            if position != .good { noPosition = Date() }
        }
        return goodPoint
    }

    /// The way you're going: the GPS course, or worked out from your last positions when the device gives no course.
    private var heading: Double? {
        if let h = MapToolsCenter.shared.heading { return h }
        guard let last = fixes.last, last.age(now: Date()) <= PositionFix.freshFor, motion != .parked else { return nil }
        // Well past what the accuracy could make up.
        for f in fixes.dropLast().reversed() where last.time.timeIntervalSince(f.time) <= 120 {
            if Geo.distanceMiles(f.point, last.point) * 1609.344 > max(100, 3 * max(f.accuracyMeters, last.accuracyMeters)) { return Geo.bearing(from: f.point, to: last.point) }
        }
        return nil
    }

    private func near(_ storm: CoreStorm, _ you: GeoPoint?) -> [CoreStorm] {
        (scan?.storms ?? []).filter { o in
            o.id != storm.id && (Geo.distanceMiles(o.center, storm.center) <= 60 || you.map { Geo.distanceMiles(o.center, $0) <= 60 } ?? false)
        }
    }

    /// `heading`: the way you'd drive, when you're parked and picked one.
    func check(_ storm: CoreStorm, heading picked: Double?) async -> Result {
        // The roads can take seconds to load: the position is read again after that.
        var loaded: (network: RoadNetwork, conditions: RoadConditions)?
        if let p = await here(), Geo.distanceMiles(p, storm.center) <= 80 { loaded = await loadRoads(near: p) }
        let now = Date(), bad = position.problem, you = goodPoint
        let way = heading ?? (motion == .parked ? picked : nil), others = near(storm, you)
        var drive: CoreDrive?, why: String?
        if let you, let way {
            if Geo.distanceMiles(you, storm.center) > 80 { why = "It's too far away to check the road." } else if let r = loaded {
                let got = await Task.detached(priority: .userInitiated) {
                    Swift.Result { try CoreDrive.check(from: you, heading: way, storm: storm, others: others, network: r.network, conditions: r.conditions, now: now) }
                }.value
                switch got {
                case .success(let d): drive = d
                case .failure(let e): why = e.localizedDescription
                }
            } else { why = MapToolsCenter.shared.loading || MapToolsCenter.shared.store.network != nil ? "The roads are still loading." : CoreDrive.Failure.noRoads.localizedDescription }
        } else { why = you == nil ? bad : "The way you're heading isn't known." }
        let h = history
        let trends = await Task.detached(priority: .userInitiated) { Dictionary(others.compactMap { o in h.trend(o).map { (o.id, $0) } }, uniquingKeysWith: { a, _ in a }) }.value
        // The app's own reports (spotters too) on top: more reports can only raise the risk.
        var s = CoreSituation(storm: storm, trend: h.trend(storm), others: others, trends: trends, now: now, online: online, warnings: warnings, warningsAsOf: warningsAsOf,
                              reports: reports.map { $0 + model.reports }, reportsAsOf: reportsAsOf, drive: drive, driveProblem: why)
        s.gone = scan.map { !$0.storms.contains { $0.id == storm.id } } ?? true
        return Result(situation: s, miles: you.map { storm.miles(to: $0, at: now) }, bearing: you.map { Geo.bearing(from: $0, to: storm.moved(to: now).center) }, checkedAt: now,
                      positionTime: MapToolsCenter.shared.fix?.time, positionProblem: bad)
    }

    /// The roads around you and what's known about them, at most 2 minutes old and with your newest marks. Waits while
    /// others are loading; nil = there are none, and the check says the way through wasn't checked.
    private func loadRoads(near you: GeoPoint) async -> (network: RoadNetwork, conditions: RoadConditions)? {
        let tools = MapToolsCenter.shared
        for _ in 0..<3 {
            await tools.loadRoads(near: you)
            let marks = HazardsCenter.shared.marks.all
            weak var before: RoadNetwork?
            do {
                guard let net = tools.store.network else {
                    roads = nil
                    if tools.loading { continue }
                    return nil
                }
                if let r = roads, r.network === net, r.marks == marks, Geo.distanceMiles(r.at, you) < 15, Date().timeIntervalSince(r.time) < 120 { return (net, r.conditions) }
                before = net
            }
            let now = Date(), rules = tools.store.settings.rules
            let known = await tools.hazards(near: you, now: now)
            // Other roads came in meanwhile: start over with those.
            guard let net = tools.store.network, net === before else { continue }
            let c = await Task.detached(priority: .userInitiated) { RoadConditions(network: net, rules: rules, hazards: known, now: now) }.value
            guard tools.store.network === net else { continue }
            roads = Roads(network: net, conditions: c, at: you, time: now, marks: marks)
            return (net, c)
        }
        return nil
    }

    // MARK: Watching the storms around you

    func open(_ storm: CoreStorm) {
        for id in history.ids(storm) { opened[id] = Date() }
    }

    /// An open card's storm left the radar data and no other one clearly took its place: said once.
    func sayGone(_ storm: CoreStorm, miles: Double?) {
        guard settings.speak, !saidGone.contains(storm.id) else { return }
        saidGone.insert(storm.id)
        sayFixed("Core check: storm gone", CoreWatch.gone, "It may have merged with another storm, split, or died. Pick a storm again under Chase, Core check.", storm.center)
    }

    /// A message without numbers in it.
    private func sayFixed(_ title: String, _ text: String, _ detail: String, _ point: GeoPoint?) {
        let a = Announcement(date: Date(), category: .stormTrack, title: title, spokenText: text, detailText: detail, mode: .speak, priority: 5, canInterrupt: false,
                             kind: Announcement.coreCheckKind, point: point)
        talks = talks.filter { Date().timeIntervalSince($0.value.talk.first) < 2 * CoreTalk.lasts }
        talks[a.id] = Talk(talk: CoreTalk(now: Date(), fixed: true, stops: model.speech.stops), message: a)
        model.deliverFromModule([a])
    }

    /// Every minute. Downloads only while you're out: you moved in the last 3 hours or have a card open, or the Map is
    /// on screen with storm cores on.
    func watchNearby() async {
        guard !watching, let services else { return }
        watching = true
        defer { watching = false }
        let now = Date()
        // A position without a speed counts as moving; no position at all isn't a drive.
        // Measured standing still doesn't count, however old: a parked iPad would download all night.
        if motion == .moving || motion == .unknown && fixes.last.map({ $0.age(now: now) < 300 && ($0.speedMPH ?? 60) >= 3 }) ?? false { lastMoved = now }
        opened = opened.filter { now.timeIntervalSince($0.value) < 3600 }
        // Only decides whether to download: an old position is fine here.
        let near = MapToolsCenter.shared.fix.map { y in (scan?.storms ?? []).contains { $0.miles(to: y.point, at: now) <= 40 } } ?? false
        if out {
            if near || now.timeIntervalSince(lastTry) >= 600 { await refresh() }
        } else if model.selectedTab == .map, UIApplication.shared.applicationState == .active,
                  services.chase.module(MapSettings.self).isVisible(CoreCheckInfo.layer(CoreCheckInfo.cores), profile: model.settings.activeProfileID),
                  now.timeIntervalSince(lastTry) >= (model.savingData ? 600 : 240) { await refresh() }
        // Old cores change color, then leave the map.
        drawCores()
        await look()
    }

    /// You moved in the last 3 hours or have a card open.
    private var out: Bool { !opened.isEmpty || lastMoved.map { Date().timeIntervalSince($0) < 3 * 3600 } ?? false }

    /// Checks the storms around you and speaks up. Once more when something new came in meanwhile.
    private func look() async {
        guard !looking else { lookAgain = true; return }
        looking = true
        defer { looking = false }
        repeat {
            lookAgain = false
            await lookOnce()
        } while lookAgain
    }

    private func lookOnce() async {
        guard out, model.location.running, let scan else { return }
        _ = await here()
        // An old position still counts for "near": a danger isn't dropped because the GPS is. It gives no directions then.
        let last = MapToolsCenter.shared.fix, start = Date()
        let around = last.map { f in scan.storms.contains { $0.miles(to: f.point, at: start) <= 60 } } ?? true
        if lost.say(age: last?.age(now: start), storms: around), settings.speak {
            sayFixed("Core check: not watching", CoreWatch.stopped, "It starts again by itself when this device has a new position. Opening the app can help.", last?.point)
        }
        guard let fix = last, fix.age(now: start) <= CoreLostPosition.after else { return }
        let reach = self.reach(fix)
        var list: [(storm: CoreStorm, miles: Double)] = []
        for s in scan.storms where s.age(now: start) <= 3600 {
            let m = s.miles(to: fix.point, at: start) - reach
            // 30 miles: a storm and a truck coming at each other cover up to 23 in 10 minutes.
            if m <= 30 { list.append((storm: s, miles: m)) }
        }
        list.sort { $0.miles < $1.miles }
        for (storm, _) in list.prefix(8) {
            let stops = model.speech.stops, r = await check(storm, heading: nil), now = Date()
            let v = CoreVerdict.check(r.situation, limits: settings.limits), ids = history.ids(storm)
            let place = self.place(r, storm, fix)
            let new = watch.update(ids: ids, verdict: v, place: place, opened: ids.contains { opened[$0] != nil }, now: now)
            guard !new.isEmpty, settings.speak else { continue }
            if !v.reasons.contains(where: { $0.level == .stayOut && $0.kind != .data }) {
                // The same missing data for every storm around: once is enough.
                guard Date().timeIntervalSince(lastDataWords) > 1800 else { continue }
                lastDataWords = Date()
            }
            await say(v, new: new, storm: storm, place: place, fix: fix, stops: stops)
            // One at a time: the next storm gets its turn a minute later.
            return
        }
    }

    /// How far off an old or inaccurate position may be, in miles.
    private func reach(_ fix: PositionFix) -> Double {
        position == .good ? 0 : fix.age(now: Date()) / 3600 * 80 + min(5, fix.accuracyMeters / 1609.344)
    }

    private func place(_ r: Result, _ storm: CoreStorm, _ fix: PositionFix) -> CoreWatch.Place {
        let miles = r.miles ?? storm.miles(to: fix.point, at: Date())
        return CoreWatch.Place(milesFromCore: r.positionProblem == nil ? miles : max(0.1, miles - reach(fix)), drive: r.situation.drive)
    }

    // MARK: Saying it

    /// A message that waits or starts over.
    private struct Talk {
        var talk: CoreTalk
        var message: Announcement
        /// The storm it's about, and what was new.
        var storm: CoreStorm?
        var ids: [String] = [], new: [String] = []
    }

    private func say(_ v: CoreVerdict, new: [String], storm: CoreStorm, place: CoreWatch.Place, fix: PositionFix, stops: Int) async {
        let text = await words(v, new: new, storm: storm, place: place, last: fix.point, short: false), now = Date()
        let talk = CoreTalk(now: now, stops: stops), ids = history.ids(storm)
        // Stopped meanwhile: not now. It was never heard, so it's still new the next time the watch looks. (Snoozed, it only
        // goes to the feed.)
        guard talk.isWanted(stops: model.speech.stops, on: settings.speak, snoozed: false) else {
            watch.notSaid(ids: ids, reasons: new, from: now)
            return
        }
        // Everything else goes before this one and stops it (`Announcement.givesWay`); then `starting` is asked again.
        let a = Announcement(date: now, category: .stormTrack, title: "Core check: stay out", spokenText: text,
                             detailText: v.reasons.map { "\($0.level.title): \($0.text)" }.joined(separator: "\n") + "\n\n" + CoreVerdict.always,
                             mode: .toneThenSpeak, tone: .tripleBeep, priority: 7, canInterrupt: false, kind: Announcement.coreCheckKind, point: storm.center)
        talks = talks.filter { now.timeIntervalSince($0.value.talk.first) < 2 * CoreTalk.lasts }
        talks[a.id] = Talk(talk: talk, message: a, storm: storm, ids: ids, new: new)
        model.deliverFromModule([a])
    }

    /// The words for now, with the distance and the way out from where you are now.
    private func words(_ v: CoreVerdict, new: [String], storm: CoreStorm, place: CoreWatch.Place, last: GeoPoint, short: Bool) async -> String {
        let tools = MapToolsCenter.shared
        var esc: EscapeCheck?
        if position == .good, !short {
            let tracked = storm.tracked
            _ = await Deadline.within(seconds: 4) { await tools.refreshStorms() }
            // From where you are now, not from before the downloads. Once more if you've passed its start meanwhile.
            for _ in 0..<2 {
                guard let p = goodPoint else { esc = nil; break }
                esc = await Deadline.within(seconds: 10) { await tools.escape(from: p, storm: tracked) }
                if Geo.distanceMiles(p, tools.fix?.point ?? p) <= 0.3 { break }
                esc = nil
            }
        }
        let now = Date(), you = tools.fix?.point ?? last
        return CoreWatch.spoken(v, new: new, place: place, miles: storm.miles(to: you, at: now), bearing: Geo.bearing(from: you, to: storm.moved(to: now).center),
                                escape: esc, position: position, short: short)
    }

    /// The radio is about to start one of these. Nil = not now: old numbers are never said, they're worked out again first.
    private func starting(_ a: Announcement) -> Announcement? {
        guard var t = talks[a.id] else { return a }
        guard wanted(t.talk) else { talks[a.id] = nil; return nil }
        let step = t.talk.start(Date())
        talks[a.id] = t
        switch step {
        case .say: return a
        case .refresh:
            Task { await again(a.id) }
            return nil
        case .giveUp:
            // The watch looks again: still dangerous, it's a new message.
            drop(a.id, until: t.talk.first.addingTimeInterval(CoreTalk.lasts))
            return nil
        }
    }

    private func wanted(_ t: CoreTalk) -> Bool { t.isWanted(stops: model.speech.stops, on: settings.speak, snoozed: model.isSnoozed) }

    /// Not said to the end: what was new in it counts as new again.
    private func drop(_ id: String, until: Date) {
        guard let t = talks.removeValue(forKey: id) else { return }
        watch.notSaid(ids: t.ids, reasons: t.new, from: until)
    }

    /// Works a waiting message out again from the newest data and your position now, and puts it back in line.
    private func again(_ id: String) async {
        guard let t = talks[id], let old = t.storm else { return }
        guard wanted(t.talk) else { talks[id] = nil; return }
        guard let storm = history.follow(old.id) else { return drop(id, until: Date()) }
        let r = await check(storm, heading: nil)
        guard wanted(t.talk) else { talks[id] = nil; return }
        let v = CoreVerdict.check(r.situation, limits: settings.limits)
        let still = t.new.filter { n in v.reasons.contains { $0.id == n && $0.level == .stayOut } }
        guard !still.isEmpty, !r.situation.gone, let fix = MapToolsCenter.shared.fix, fix.age(now: Date()) <= CoreLostPosition.after else { return drop(id, until: Date()) }
        let place = self.place(r, storm, fix)
        guard place != .far else { return drop(id, until: Date()) }
        let text = await words(v, new: still, storm: storm, place: place, last: fix.point, short: t.talk.short)
        // Stop always wins: nothing between here and the voice waits.
        guard var n = talks[id] else { return }
        guard wanted(n.talk) else { talks[id] = nil; return }
        n.talk.refreshed(Date())
        n.message.spokenText = text
        n.storm = storm
        n.ids = history.ids(storm)
        talks[id] = n
        // Only the voice: it's in the feed already.
        model.speech.enqueue(n.message)
    }
}
