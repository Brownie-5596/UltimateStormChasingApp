import SwiftUI
import UIKit
import CoreLocation
import Combine
import StormRadioCore
import ChaseKit
import MapCore

/// App-wide state: settings, the monitor loop, the feed and the speech queue.
@MainActor
final class AppModel: ObservableObject {
    /// The one instance (shared with Siri / Shortcuts actions).
    static let shared = AppModel()

    @Published var settings: AppSettings {
        didSet { settingsChanged() }
    }
    @Published private(set) var feed: [Announcement] = []
    @Published private(set) var activeAlerts: [ActiveAlertInfo] = []
    @Published private(set) var reports: [StormReport] = []
    @Published private(set) var mds: [MesoscaleDiscussion] = []
    @Published private(set) var watches: [SPCWatch] = []
    @Published private(set) var outlooks: [Int: OutlookSummary] = [:]
    @Published private(set) var afds: [String: AreaForecastDiscussion] = [:]
    @Published private(set) var hwos: [String: HazardousWeatherOutlook] = [:]
    /// Newest products from the NWS offices around you (Feed › NWS offices).
    @Published private(set) var officeProducts: [OfficeProduct] = []
    @Published private(set) var feedOffices: [String] = []
    @Published private(set) var officeFeedLoading = false
    @Published private(set) var officeFeedUpdated: Date?
    /// Chasers you follow (live first) and SpotterNetwork positions.
    @Published private(set) var chaserStates: [ChaserState] = []
    @Published private(set) var spotters: [SpotterPosition] = []
    @Published private(set) var chasersLoading = false
    @Published private(set) var chasersUpdated: Date?
    @Published private(set) var chaserError: String?
    /// Bumped to reload the "latest frame" images.
    @Published var frameRefresh = 0
    /// NOAA Weather Radio coverage (built-in copy, or a newer one downloaded from the NWS).
    @Published private(set) var nwr: NWRCoverage = AppModel.loadNWR()
    private var lastCountyFIPS: String?
    @Published var settingsPresented = false
    @Published private(set) var productsLoading = false
    @Published private(set) var productsUpdated: Date?
    @Published private(set) var sourceStatus: [String: SourceStatus] = [:]
    @Published private(set) var pointInfo: PointInfo?
    @Published private(set) var lastAlertPoll: Date?
    /// Where the radio's alerts come from right now (the NWS, or the backup while it isn't answering).
    @Published private(set) var alertSource: StormMonitor.AlertSource = .nws
    /// Why the last NWS alert download failed (nil when it worked).
    @Published private(set) var alertProblem: AlertDownloadProblem?
    private var alertFailures = 0
    private var alertRetryAt: Date?
    @Published var monitoring = false
    @Published var snoozedUntil: Date?
    @Published var selectedTab: Tab = .radio
    /// The chosen section of each sectioned tab (Dashboard, Chase), by section id.
    @Published var sectionSelection: [AppTab: String] = [:]
    @Published var openAnnouncementID: String?
    /// A new warning to flash at the top of the screen.
    @Published var flash: Announcement?
    /// What's on screen (so feeds nobody is looking at don't use data).
    var officeFeedVisible = false
    var chasersVisible = false
    var mapChasersVisible = false

    typealias Tab = AppTab

    /// Switches to a tab, and to one of its sections (ids from the module registry, e.g. "chase.chasers").
    func open(_ tab: AppTab, section: String? = nil) {
        if let section { sectionSelection[tab] = section }
        selectedTab = tab
    }

    let speech = SpeechCenter()
    let location = LocationService()
    let sounds = SoundLibrary()
    let updates = UpdateChecker()
    let scanner = ScannerService()
    let network = NetworkWatch()
    private let monitor: StormMonitor
    private let chaserMonitor: ChaserMonitor
    private var connection = ConnectionWatch()
    private var loopTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var applyTask: Task<Void, Never>?
    private var lastPoll: [String: Date] = [:]
    private var lastLocationSent: CLLocation?
    private var pendingLocation: CLLocation?
    private var cancellables: Set<AnyCancellable> = []

    init() {
        let s = Storage.loadSettings()
        settings = s
        monitor = StormMonitor(settings: s)
        chaserMonitor = ChaserMonitor(settings: s.general.chasers)
        feed = Storage.loadFeed()
        applyLocalSettings()
        Task { [monitor] in
            await monitor.setBundledOutlines { NWSOutlines.shared.shape(ugc: $0) }
            await monitor.setZoneCache(Storage.loadZones())
        }
        location.onUpdate = { [weak self] loc in self?.locationChanged(loc) }
        NotificationService.shared.onOpen = { [weak self] id in
            self?.openAnnouncementID = id
            self?.selectedTab = .feed
        }
        // Re-publish speech changes so views observing the model refresh.
        speech.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        sounds.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        updates.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        location.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        scanner.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        network.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        // Scanner audio keeps the audio session up; the radio pauses the scanner while it talks.
        scanner.onPlayingChanged = { [weak self] on in self?.speech.holdSession = on }
        speech.onActivityChanged = { [weak self] talking in self?.scanner.speechActivity(talking) }
    }

    var profile: Profile {
        get { settings.activeProfile }
        set { settings.activeProfile = newValue }
    }

    /// A binding to one profile by id (safe even if the profile list changes).
    func binding(for id: String) -> Binding<Profile> {
        Binding(
            get: { self.settings.profiles.first(where: { $0.id == id }) ?? self.settings.activeProfile },
            set: { new in
                if let i = self.settings.profiles.firstIndex(where: { $0.id == id }) { self.settings.profiles[i] = new }
            })
    }

    var activeProfileBinding: Binding<Profile> { binding(for: settings.activeProfileID) }

    // MARK: Settings

    private func settingsChanged() {
        applyLocalSettings()
        saveTask?.cancel()
        saveTask = Task { [settings] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            Storage.save(settings)
        }
        applyTask?.cancel()
        applyTask = Task { [settings, monitor, chaserMonitor] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await monitor.apply(settings: settings)
            await chaserMonitor.apply(settings.general.chasers)
        }
        if monitoring { location.start(precise: profile.location.mode == .gps) }
    }

    private func applyLocalSettings() {
        speech.voice = profile.voice
        speech.pronunciations = settings.general.pronunciations
        speech.interrupts = profile.interrupts
        speech.keepAlive = monitoring && settings.general.keepAliveAudio
        if scanner.settings != settings.general.scanner { scanner.settings = settings.general.scanner }
        UIApplication.shared.isIdleTimerDisabled = monitoring && settings.general.keepScreenOn
    }

    func switchProfile(to id: String) {
        guard id != settings.activeProfileID else { return }
        settings.activeProfileID = id
        if monitoring {
            Task { [monitor, settings] in
                await monitor.apply(settings: settings)
                await monitor.requestStartupSummary()
            }
            lastPoll["alerts"] = nil
        }
    }

    func replaceSettings(_ new: AppSettings) {
        settings = new
        Task { [monitor, new] in await monitor.apply(settings: new) }
    }

    // MARK: Monitoring

    func toggleMonitoring() {
        monitoring ? stopMonitoring() : startMonitoring()
    }

    func startMonitoring() {
        guard !monitoring else { return }
        monitoring = true
        NotificationService.shared.requestPermission()
        location.start(precise: profile.location.mode == .gps)
        applyLocalSettings()
        lastPoll = [:]
        monitorStart = Date()
        connection = ConnectionWatch()
        Task { [monitor] in await monitor.requestStartupSummary() }
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    func stopMonitoring() {
        monitoring = false
        loopTask?.cancel()
        loopTask = nil
        location.stop()
        applyLocalSettings()
        speech.stopAll()
    }

    /// Data Saver is holding back non-alert downloads right now (cellular / Low Data Mode, per your setting).
    var savingData: Bool { settings.general.data.saving(cellular: network.expensive, lowDataMode: network.constrained) }

    private func due(_ key: String, every seconds: Int, now: Date) -> Bool {
        guard let last = lastPoll[key] else { return true }
        return now.timeIntervalSince(last) >= Double(max(10, seconds))
    }

    private var monitorStart = Date()
    private var lastSnapshot = Date.distantPast
    private var lastZoneSave = Date()

    private func tick() async {
        let now = Date()
        let g = settings.general
        var didWork = false
        // In GPS mode give the first fix a few seconds so the startup summary is about where you are.
        if profile.location.mode == .gps, profile.location.fixedPoint == nil, location.location == nil,
           pendingLocation == nil, now.timeIntervalSince(monitorStart) < 15 {
            return
        }
        if let loc = pendingLocation {
            pendingLocation = nil
            let p = GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
            deliver(await monitor.updateLocation(p, now: now))
            didWork = true
        }
        if due("alerts", every: g.alertPollSeconds, now: now) || alertRetryAt.map({ now >= $0 }) == true {
            lastPoll["alerts"] = now
            deliver(await monitor.pollAlerts(now: now))
            lastAlertPoll = Date()
            didWork = true
            // After a server error, try again sooner (5 s, then 15 s), then at the normal interval.
            let problem = await monitor.alertProblem
            alertFailures = problem == nil ? 0 : alertFailures + 1
            let retryProblem = await monitor.alertRetryProblem
            alertRetryAt = AlertRetry.delay(after: retryProblem, failuresInARow: alertFailures).map { Date().addingTimeInterval($0) }
            alertProblem = problem
            alertSource = await monitor.alertSource
            // Silence shouldn't be mistaken for "all clear": say so when alerts stop arriving.
            let lastSuccess = await monitor.status["NWS alerts"]?.lastSuccess
            if let a = connection.check(lastSuccess: lastSuccess, startedAt: monitorStart, now: Date(), minutes: g.connectionWarningMinutes,
                                        problem: problem, onBackup: alertSource == .backup) {
                deliver([a])
            }
        }
        if due("sun", every: 60, now: now) {
            lastPoll["sun"] = now
            if let a = await monitor.sunsetReminder(now: now) { deliver([a]) }
        }
        // Driving into a new county: optional heads-up with the local NOAA Weather Radio station.
        if profile.location.mode == .gps, let c = yourCounty, c.fips != lastCountyFIPS {
            if lastCountyFIPS != nil, g.radio.newCountyMode != .off {
                deliver([RadioAnnouncer.countyChange(c, coverage: nwr, point: currentReferencePoint, mode: g.radio.newCountyMode, now: now)])
            }
            lastCountyFIPS = c.fips
        }
        // Alerts never wait. Everything else slows down while Data Saver is on, and loads only while you look at it
        // unless something you hear depends on it.
        let saving = savingData
        // NWS office feed: the whole feed while you're looking at it (or in the background if you asked for that);
        // otherwise just damage surveys, now and then, when they're announced.
        if officeFeedVisible || g.data.officeFeedInBackground {
            let every = officeFeedVisible ? g.officeFeed.pollSeconds : DataPlan.interval(g.officeFeed.pollSeconds, .officeFeed, saving: saving)
            if due("office", every: every, now: now) {
                lastPoll["office"] = now
                deliver(await monitor.pollOfficeFeed(now: now))
                await officeFeedSnapshot()
            }
        } else if profile.hwo.damageSurveyMode != .off, due("office", every: DataPlan.interval(900, .officeFeed, saving: saving), now: now) {
            lastPoll["office"] = now
            deliver(await monitor.pollOfficeFeed(now: now, surveysOnly: true))
            await officeFeedSnapshot()
        }
        // On its own, so a slow answer never holds up the alerts.
        Task { await WeatherStoryCenter.shared.checkIfDue(model: self, now: now) }
        // Chasers: the Chasers tab refreshes itself while open; in the background only to hear who goes live.
        if !chasersVisible, g.chasers.liveAlerts != .off,
           due("chasers", every: DataPlan.interval(max(2, g.chasers.refreshMinutes) * 60, .chasers, saving: saving), now: now) {
            lastPoll["chasers"] = now
            await refreshChasers(background: true)
        }
        if due("reports", every: DataPlan.interval(g.reportPollSeconds, .reports, saving: saving), now: now) {
            lastPoll["reports"] = now
            deliver(await monitor.pollReports(now: now))
            didWork = true
        }
        if due("spc", every: DataPlan.interval(g.productPollSeconds, .spc, saving: saving), now: now) {
            lastPoll["spc"] = now
            deliver(await monitor.pollSPC(now: now))
            didWork = true
        }
        if due("afd", every: DataPlan.interval(g.afdPollSeconds, .forecasts, saving: saving), now: now) {
            lastPoll["afd"] = now
            deliver(await monitor.pollAFD(now: now))
            didWork = true
        }
        // Snapshots for the UI: after any work, and every 20 s so countdowns stay fresh.
        if didWork || now.timeIntervalSince(lastSnapshot) > 20 {
            lastSnapshot = now
            await refreshSnapshots()
        }
        if now.timeIntervalSince(lastZoneSave) > 300 {
            lastZoneSave = now
            Storage.save(zones: await monitor.zoneCache)
        }
    }

    func refreshSnapshots() async {
        activeAlerts = await monitor.activeAlertInfos()
        reports = await monitor.recentReports(minutes: 180)
        mds = await monitor.mds
        watches = await monitor.watches
        outlooks = await monitor.outlooks
        afds = await monitor.afds
        hwos = await monitor.hwos
        sourceStatus = await monitor.status
        pointInfo = await monitor.pointInfo
    }

    /// Downloads SPC products and AFDs now (for the Products tab). New items are only spoken while monitoring.
    func refreshProducts() async {
        guard !productsLoading else { return }
        productsLoading = true
        defer { productsLoading = false }
        if let loc = location.location ?? (monitoring ? nil : pendingLocation) {
            let anns = await monitor.updateLocation(GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude), now: Date())
            if monitoring { deliver(anns) }
        } else if !monitoring {
            location.requestPermission()
            location.requestOnce()
        }
        let spc = await monitor.pollSPC(now: Date())
        let afd = await monitor.pollAFD(now: Date())
        if monitoring { deliver(spc + afd) }
        lastPoll["spc"] = Date()
        lastPoll["afd"] = Date()
        productsUpdated = Date()
        await refreshSnapshots()
    }

    /// Force all feeds to refresh on the next tick.
    func refreshNow() {
        lastPoll = [:]
        if !monitoring { startMonitoring() }
    }

    private func locationChanged(_ loc: CLLocation) {
        ChaseServices.shared.record(loc)
        if !monitoring && selectedTab == .dashboard && afds.isEmpty && !productsLoading {
            Task { await refreshProducts() }
        }
        guard profile.location.mode == .gps || profile.location.fixedPoint == nil else { return }
        if let last = lastLocationSent, loc.distance(from: last) < 150 { return }
        lastLocationSent = loc
        pendingLocation = loc
    }

    // MARK: Announcements

    var isSnoozed: Bool { (snoozedUntil ?? .distantPast) > Date() }

    func snooze(minutes: Int) {
        snoozedUntil = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
        if minutes > 0 { speech.stopAll() }
    }

    private func deliver(_ list: [Announcement]) {
        guard !list.isEmpty else { return }
        if let top = list.filter(settings.general.display.flashes).max(by: { $0.priority < $1.priority }) {
            flash = top
        }
        for a in list {
            feed.insert(a, at: 0)
            let snoozed = isSnoozed && a.priority < 9
            if !snoozed { speech.enqueue(a) }
            if a.notify && settings.general.postNotifications { NotificationService.shared.post(a) }
        }
        if feed.count > 500 { feed.removeLast(feed.count - 500) }
        Storage.save(feed: feed)
    }

    /// Spec 12 hook: Radio additions sends its announcements through the same path as the radio's own (feed, banner,
    /// speech, notifications, snooze).
    func deliverFromModule(_ list: [Announcement]) { deliver(list) }

    /// Spec 12 hook: your driving direction (nil when stopped or turned off), for "ahead and to your left".
    func setDrivingHeading(_ heading: Double?) { Task { [monitor] in await monitor.setHeading(heading) } }

    /// Speak something on demand (and log it in the feed).
    func say(_ a: Announcement) {
        feed.insert(a, at: 0)
        Storage.save(feed: feed)
        speech.speakNow(a)
    }

    func readNearby() { Task { say(await monitor.nearbySummary()) } }
    func readLatestMD(nearest: Bool = false) { Task { say(await monitor.mdAnnouncement(nearest: nearest)) } }
    func readOutlook(day: Int) { Task { say(await monitor.outlookAnnouncement(day: day)) } }
    func readAFD() { Task { say(await monitor.afdAnnouncement()) } }

    // MARK: NWS office feed

    func refreshOfficeFeed() async {
        guard !officeFeedLoading else { return }
        officeFeedLoading = true
        defer { officeFeedLoading = false }
        if let loc = location.location, !monitoring {
            _ = await monitor.updateLocation(GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude), now: Date())
        }
        let anns = await monitor.pollOfficeFeed(now: Date())
        if monitoring { deliver(anns) }
        lastPoll["office"] = Date()
        await officeFeedSnapshot()
        sourceStatus = await monitor.status
    }

    private func officeFeedSnapshot() async {
        officeProducts = await monitor.officeProducts
        feedOffices = await monitor.feedOffices
        officeFeedUpdated = Date()
    }

    /// Text for a product further down the list.
    func loadOfficeProduct(_ id: String) async -> OfficeProduct? {
        let p = await monitor.loadOfficeProduct(id: id)
        officeProducts = await monitor.officeProducts
        return p
    }

    func readOfficeProduct(_ p: OfficeProduct) {
        let name = p.officeName
        let text: String
        if let survey = p.damageSurvey {
            text = survey.spoken(officeName: name)
        } else {
            text = Spoken.joinSentences(["\(p.title ?? p.name) from the National Weather Service in \(name).", Spoken.normalizeForSpeech(p.summary ?? "")])
        }
        say(Announcement(date: Date(), category: .summary, title: "\(p.title ?? p.name) · NWS \(name)", spokenText: text,
                         detailText: p.text ?? "", priority: 3, notify: false, link: p.webPage, kind: p.code))
    }

    // MARK: Radio frequencies

    /// The NOAA Weather Radio station you'll most likely hear best where you are.
    var localNWR: NWRTransmitter? {
        guard let c = yourCounty else { return nil }
        return nwr.best(forCounty: c.fips, near: currentReferencePoint)
    }

    nonisolated private static var nwrCacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("nwr-coverage.json")
    }

    nonisolated private static func loadNWR() -> NWRCoverage {
        guard let data = try? Data(contentsOf: nwrCacheURL), let c = try? JSONDecoder().decode(NWRCoverage.self, from: data),
              c.transmitters.count > 500 else { return .bundled }
        return c
    }

    /// Downloads the current NOAA Weather Radio list (about 2.5 MB) from the NWS.
    func updateNWR() async -> String {
        do {
            var req = URLRequest(url: NWRCoverage.sourceURL)
            req.setValue("UltimateChase/1.0 (personal storm chasing app)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: req)
            let fresh = NWRCoverage.parseCCL(String(decoding: data, as: UTF8.self))
            guard fresh.transmitters.count > 500 else { return "The NWS list looked incomplete, so the old one was kept." }
            nwr = fresh
            let url = Self.nwrCacheURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let out = try? JSONEncoder().encode(fresh) { try? out.write(to: url, options: .atomic) }
            let down = fresh.transmitters.values.filter(\.isOutOfService).count
            return "Updated: \(fresh.transmitters.count) transmitters, \(down) out of service."
        } catch {
            return "Couldn't download the list: \(error.localizedDescription)"
        }
    }

    // MARK: Chasers

    /// Checks who's live. `background`: nobody's looking (Data Saver skips spotter positions then).
    /// `frames`: also reload the stream pictures (nil = on the Chasers tab, if "New frames on every check" is on and
    /// Data Saver isn't holding back).
    func refreshChasers(background: Bool = false, frames: Bool? = nil) async {
        guard !chasersLoading else { return }
        chasersLoading = true
        defer { chasersLoading = false }
        let positions = !(background && savingData) || mapChasersVisible
        let anns = await chaserMonitor.refresh(now: Date(), from: currentReferencePoint, compass: profile.phrasing.compass, positions: positions)
        if monitoring { deliver(anns) }
        chaserStates = await chaserMonitor.ordered
        spotters = await chaserMonitor.spotters
        chaserError = await chaserMonitor.lastError
        chasersUpdated = Date()
        lastPoll["chasers"] = Date()
        if frames ?? (chasersVisible && settings.general.data.autoFrames && !savingData) { frameRefresh += 1 }
    }

    /// SpotterNetwork positions only (the map's chaser layer).
    func refreshChaserPositions() async {
        await chaserMonitor.refreshPositions()
        spotters = await chaserMonitor.spotters
        chaserStates = await chaserMonitor.ordered
    }
    func readHWO() { Task { say(await monitor.hwoAnnouncement()) } }
    func readReports() { Task { say(await monitor.reportsSummary()) } }
    func readWatches() { Task { say(await monitor.watchAnnouncement()) } }

    func readAlert(_ info: ActiveAlertInfo) {
        let ph = AlertPhraser(options: profile.phrasing, template: profile.template)
        let ref = currentReferencePoint
        let ctx = AlertContext(reference: ref, now: Date(), zoneMatch: info.inside && info.alert.geometry == nil, path: info.path, verb: .inEffect)
        say(Announcement(date: Date(), category: .summary, title: info.title, spokenText: ph.compose(info.alert, ctx),
                         detailText: info.alert.description, priority: 5, notify: false, link: info.alert.webLink,
                         eventKey: info.id, kind: info.alert.event))
    }

    func clearFeed() {
        feed.removeAll()
        Storage.save(feed: feed)
        NotificationService.shared.clearDelivered()
    }

    func deleteFeedItems(_ ids: Set<String>) {
        feed.removeAll { ids.contains($0.id) }
        Storage.save(feed: feed)
    }

    // MARK: Scanners & links

    /// The county you're in (NWS county, or the closest one before the NWS lookup finishes).
    var yourCounty: County? {
        if let ugc = pointInfo?.countyUGC, let c = CountyDirectory.county(ugc: ugc),
           let ref = currentReferencePoint, Geo.distanceMiles(pointInfo?.point ?? ref, ref) < 5 {
            return c
        }
        return currentReferencePoint.flatMap(CountyDirectory.nearest(to:))
    }

    /// The county containing a point (asks the NWS; falls back to the closest county).
    func county(at p: GeoPoint) async -> County? {
        if let ugc = try? await monitor.client.countyUGC(at: p), let c = CountyDirectory.county(ugc: ugc) { return c }
        return CountyDirectory.nearest(to: p)
    }

    var linkContext: LinkContext { LinkContext(point: currentReferencePoint, info: pointInfo) }

    func saveScannerFeed(_ feed: ScannerFeed) {
        guard !settings.general.scanner.favorites.contains(where: { $0.url == feed.url }) else { return }
        settings.general.scanner.favorites.append(feed)
    }

    func isSavedScannerFeed(_ url: String) -> Bool { settings.general.scanner.favorites.contains { $0.url == url } }

    /// Saves the feed if needed and puts it in "my usual lineup" (started with one tap).
    func addToLineup(_ feed: ScannerFeed) {
        saveScannerFeed(feed)
        if !settings.general.scanner.lineup.contains(feed.url) { settings.general.scanner.lineup.append(feed.url) }
    }

    func toggleLineup(_ feed: ScannerFeed) {
        if let i = settings.general.scanner.lineup.firstIndex(of: feed.url) {
            settings.general.scanner.lineup.remove(at: i)
        } else {
            addToLineup(feed)
        }
    }

    /// Where you really are: the iPad's live position (GPS receiver, GPS or Wi-Fi estimate), whenever iOS has one,
    /// whatever the radio profile listens from (spec 20).
    var livePoint: GeoPoint? {
        location.location.map { GeoPoint(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude) }
    }

    /// "Where I am" for distances, the map and the chase log: your live position, else the radio's reference point.
    var youPoint: GeoPoint? { livePoint ?? currentReferencePoint }

    /// The radio's listening point: a fixed point when the profile has one, else GPS.
    var currentReferencePoint: GeoPoint? {
        let loc = profile.location
        let gps = location.location.map { GeoPoint(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude) }
        switch loc.mode {
        case .fixed: return loc.fixedPoint ?? gps
        case .gps: return gps ?? loc.fixedPoint
        }
    }

    var locationDescription: String {
        let loc = profile.location
        var s: String
        switch loc.mode {
        case .gps:
            if let l = location.location {
                s = String(format: "GPS %.3f, %.3f", l.coordinate.latitude, l.coordinate.longitude)
            } else {
                s = "Waiting for GPS…"
            }
        case .fixed:
            if let p = loc.fixedPoint {
                s = loc.fixedName.isEmpty ? String(format: "Fixed %.3f, %.3f", p.lat, p.lon) : "Fixed: \(loc.fixedName)"
            } else {
                s = "Fixed point not set (using GPS)"
            }
        }
        if let info = pointInfo, let city = info.city { s += " · near \(city), \(info.state ?? "")" }
        if loc.areaMode == .polygon && loc.polygon.count >= 3 {
            s += " · area: \(loc.polygonName.isEmpty ? "custom polygon" : loc.polygonName)"
        } else {
            s += " · \(Int(loc.radiusMiles)) mi radius"
        }
        return s
    }
}
