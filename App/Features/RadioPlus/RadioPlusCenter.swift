import Foundation
import Combine
import CoreLocation
import WidgetKit
import ChaseKit
import StormRadioCore
import DashboardCore
import MapCore
import RadioPlusCore
import RadioPlusShared

/// Spec 12: runs the new announcement types while the radio is on, applies quiet hours, gives other modules' driving
/// alerts / fatigue checks / local reports their own settings, and keeps the widget and Live Activity up to date.
///
/// Everything it says goes through `AppModel.deliverFromModule` (feed, banner, speech, notifications, snooze), so it
/// never touches the audio session itself.
@MainActor
final class RadioPlusCenter: ObservableObject {
    static let shared = RadioPlusCenter()

    /// One line per source for the settings page ("Radar storms · 1 min ago · 3 storms").
    @Published private(set) var sourceStatus: [String: String] = [:]
    @Published private(set) var snapshot: RadioSnapshot?
    /// Where the widget snapshot is written (nil = no App Group from the sideloader; the widget fetches its own).
    @Published private(set) var sharedFolder: URL?
    @Published private(set) var heldDuringQuiet = 0
    /// Your driving direction (degrees), when moving.
    @Published private(set) var heading: Double?

    let live = RadioLiveActivityController()

    private var track = StormTrackWatch()
    private var echo = FirstEchoWatch()
    private var lightning = LightningWatch()
    private var snow = BlowingSnowWatch()
    private var lastRun: [String: Date] = [:]
    private var cells: [RadarCell] = []
    private var cellsAt: Date?
    private var flashes: [LightningFlash] = []
    private var surfaceObs: [RadioPlusCore.SurfaceOb] = []
    private var seenPings: [String] = UserDefaults.standard.stringArray(forKey: "radioplus.seenPings") ?? []
    private var headingAt: Date?
    private var wasQuiet = false
    private var started = false
    private var cancellables: Set<AnyCancellable> = []
    private let fetcher = URLSessionFetcher(timeout: 25)
    nonisolated static let headers: [String: String] = ["User-Agent": "UltimateChase/1.0 (personal storm chasing app)"]

    var settings: RadioPlusSettings { ChaseServices.shared.chase.module(RadioPlusSettings.self) }
    private var model: AppModel { AppModel.shared }
    private var profileID: String { model.settings.activeProfileID }

    // MARK: Start

    func start() {
        guard !started else { return }
        started = true
        sharedFolder = RadioSharedContainer.url()
        // Every queued announcement passes through here first (spec 12 hook in SpeechCenter).
        model.speech.willEnqueue = { [weak self] a in
            guard let self else { return a }
            return self.route(a)
        }
        model.location.$location
            .compactMap { $0 }
            .sink { [weak self] loc in self?.locationChanged(loc) }
            .store(in: &cancellables)
        model.$monitoring
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] on in
                guard let self else { return }
                if !on {
                    self.live.end()
                    self.track = StormTrackWatch()
                }
                Task { await self.refreshSnapshot(monitoring: on) }
            }
            .store(in: &cancellables)
        Task { await refreshSnapshot(monitoring: model.monitoring) }
    }

    // MARK: Routing (quiet hours, other modules' messages)

    /// Called for every announcement before it's queued for speech. Returns nil to drop it.
    func route(_ a: Announcement) -> Announcement? {
        let s = settings
        guard let routed = RadioPlusRetagger.route(a, settings: s, profileID: profileID, you: you) else { return nil }
        let out = s.quietHours.apply(routed, now: Date())
        if out.mode == .notifyOnly && routed.mode != .notifyOnly && routed.mode != .off { heldDuringQuiet += 1 }
        return out
    }

    // MARK: Position and heading

    /// GPS when you have a fix, else the profile's fixed point.
    var you: GeoPoint? {
        if model.profile.location.mode == .gps || model.profile.location.fixedPoint == nil, let l = model.location.location {
            return GeoPoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        }
        return model.profile.location.fixedPoint
    }

    private func locationChanged(_ loc: CLLocation) {
        let usingGPS = model.profile.location.mode == .gps || model.profile.location.fixedPoint == nil
        let now = Date()
        var h: Double?
        if settings.relativeDirections, usingGPS {
            if let fresh = RelativeDirection.heading(course: loc.course >= 0 ? loc.course : nil, speedMetersPerSecond: loc.speed >= 0 ? loc.speed : nil) {
                h = fresh
                headingAt = now
            } else if let last = heading, let at = headingAt, now.timeIntervalSince(at) < 90 {
                // Keep the last direction through a stop sign or a red light.
                h = last
            }
        }
        if h != heading {
            heading = h
            model.setDrivingHeading(h)
        }
    }

    // MARK: The job (every 30 s while monitoring)

    func tick() async {
        let now = Date()
        let s = settings
        quietHoursCheck(s, now: now)
        if let p = you {
            let saving = model.savingData
            await stormCells(s, you: p, now: now, saving: saving)
            await engineFeeds(s, you: p, now: now, saving: saving)
            await winter(s, you: p, now: now, saving: saving)
        }
        await refreshSnapshot(monitoring: model.monitoring)
    }

    private func due(_ key: String, minutes: Int, saving: Bool, now: Date) -> Bool {
        let wait = Double(max(1, minutes)) * 60 * (saving ? 2 : 1) - 5
        guard let last = lastRun[key] else { return true }
        return now.timeIntervalSince(last) >= wait
    }

    private func announcer(_ k: RadioPlusKind, _ s: RadioPlusSettings) -> RadioPlusAnnouncer {
        RadioPlusAnnouncer(kind: k, settings: s, profileID: profileID)
    }

    private var compass: CompassStyle { model.profile.phrasing.compass }
    private var dirHeading: Double? { settings.relativeDirections ? heading : nil }

    // MARK: Radar storms (storm tracks, first echo, lightning fallback)

    private func stormCells(_ s: RadioPlusSettings, you: GeoPoint, now: Date, saving: Bool) async {
        let trackOn = announcer(.stormTrack, s).isOn
        let echoOn = announcer(.firstStorm, s).isOn && s.firstStorm.radarStandIn && s.firstStorm.target != nil
        let lightningOn = announcer(.lightning, s).isOn && s.lightning.probSevereFallback
        guard trackOn || echoOn || lightningOn else { sourceStatus["Radar storms"] = "Off"; return }
        guard due("cells", minutes: s.stormTrack.pollMinutes, saving: saving, now: now) else { return }
        lastRun["cells"] = now
        // Shares the Dashboard's ProbSevere download (same cache, about 40 KB a time).
        let store = DashboardStore.shared
        await store.loadStorms(force: false)
        guard let stamped = store.storms else {
            sourceStatus["Radar storms"] = "Couldn't download NOAA's ProbSevere storms; trying again in \(s.stormTrack.pollMinutes) min"
            return
        }
        let valid = stamped.value.valid ?? stamped.fetchedAt
        guard now.timeIntervalSince(valid) < 15 * 60 else {
            cells = []
            sourceStatus["Radar storms"] = "Last radar storms are from \(Self.age(valid, now: now)): too old to use"
            return
        }
        cells = RadarCell.cells(from: stamped.value, fetchedAt: stamped.fetchedAt)
        cellsAt = valid
        sourceStatus["Radar storms"] = "\(cells.count) storms in the US · \(Self.age(valid, now: now))"

        var out: [Announcement] = []
        if trackOn {
            let warnings = model.activeAlerts.filter { $0.alert.event.hasSuffix("Warning") }.compactMap { $0.alert.geometry }
            out += track.update(cells: cells, you: you, heading: dirHeading, now: now, warnings: warnings,
                                announcer: announcer(.stormTrack, s), options: s.stormTrack, compass: compass,
                                directions: s.relativeDirections)
        }
        if echoOn, let target = s.firstStorm.target {
            let a = announcer(.firstStorm, s)
            let radius = a.rule.maxDistanceMiles > 0 ? a.rule.maxDistanceMiles : 40
            if let c = echo.update(cells: cells, target: target, radiusMiles: radius, quietMinutes: s.firstStorm.quietMinutes, now: now) {
                let miles = Geo.distanceMiles(target, c.center)
                let text = FirstEchoWatch.spoken(c, target: target, targetName: s.firstStorm.targetName, you: you, heading: dirHeading, compass: compass)
                if let ann = a.make(id: "echo-\(c.id)", date: now,
                                    title: "First echo near \(s.firstStorm.targetName.isEmpty ? "your target" : s.firstStorm.targetName) · \(Int(miles.rounded())) mi",
                                    spoken: text, point: c.center, miles: nil) {
                    out.append(ann)
                }
            }
        }
        model.deliverFromModule(out)
        if lightningOn && !s.lightning.useEngine { checkLightning(s, you: you, now: now) }
    }

    // MARK: Engine feeds (lightning flashes, first storm pings)

    private func engineFeeds(_ s: RadioPlusSettings, you: GeoPoint, now: Date, saving: Bool) async {
        let feeds = ChaseServices.shared.remoteFeeds
        guard feeds.transport != nil else {
            sourceStatus["Engine"] = "No engine address set (Settings › Chasing › Background engine)"
            if announcer(.lightning, s).isOn && s.lightning.useEngine { checkLightning(s, you: you, now: now) }
            return
        }
        if announcer(.lightning, s).isOn, s.lightning.useEngine, due("lightning", minutes: 1, saving: false, now: now) {
            lastRun["lightning"] = now
            if let r = try? await feeds.fetch("lightning", as: LightningFlash.self, now: now) {
                flashes = r.fromCache ? [] : r.feed.items
                sourceStatus["Engine lightning"] = r.fromCache ? "Engine not answering (saved copy is too old to use)"
                    : "\(r.feed.items.count) flashes · \(Self.age(r.feed.generated, now: now))"
            } else {
                flashes = []
                sourceStatus["Engine lightning"] = "No lightning feed from the engine yet"
            }
            checkLightning(s, you: you, now: now)
        }
        if announcer(.firstStorm, s).isOn, s.firstStorm.useEngine, due("pings", minutes: 1, saving: saving, now: now) {
            lastRun["pings"] = now
            guard let r = try? await feeds.fetch("engine-pings", as: EnginePing.self, now: now) else {
                sourceStatus["Engine first storm"] = "No pings feed from the engine yet"
                return
            }
            sourceStatus["Engine first storm"] = "\(r.feed.items.count) pings · \(Self.age(r.feed.generated, now: now))"
            let a = announcer(.firstStorm, s)
            var out: [Announcement] = []
            for p in r.feed.items where p.type == "first-storm" && !seenPings.contains(p.id) {
                seenPings.append(p.id)
                guard now.timeIntervalSince(p.time ?? now) < 30 * 60 else { continue }
                let miles = p.point.map { Geo.distanceMiles(you, $0) }
                if let ann = a.make(id: "ping-\(p.id)", date: now, title: p.title, spoken: "First storm going up. " + p.spoken,
                                    point: p.point, miles: miles, link: p.url.flatMap(URL.init(string:))) {
                    out.append(ann)
                }
            }
            if seenPings.count > 200 { seenPings.removeFirst(seenPings.count - 200) }
            UserDefaults.standard.set(seenPings, forKey: "radioplus.seenPings")
            model.deliverFromModule(out)
        }
    }

    private func checkLightning(_ s: RadioPlusSettings, you: GeoPoint, now: Date) {
        let a = announcer(.lightning, s)
        guard a.isOn else { return }
        let fresh = cellsAt.map { now.timeIntervalSince($0) < 15 * 60 } == true ? cells : nil
        guard let hit = lightning.update(flashes: flashes, cells: fresh, you: you, now: now, maxMiles: a.rule.maxDistanceMiles,
                                         options: s.lightning) else { return }
        let bearing = Geo.bearing(from: you, to: hit.point)
        let title = (hit.stormEstimate ? "Lightning in a storm" : "Close lightning") + " · \(Int(hit.miles.rounded())) mi \(Compass.abbreviation(for: bearing))"
        if let ann = a.make(date: now, title: title,
                            spoken: LightningWatch.spoken(hit, you: you, heading: dirHeading, now: now, compass: compass),
                            point: hit.point, miles: hit.miles) {
            model.deliverFromModule([ann])
            if s.lightning.startCountdown && !hit.stormEstimate { DashboardStore.shared.lastStrike = hit.time }
        }
    }

    // MARK: Winter (ground blizzard)

    private func winter(_ s: RadioPlusSettings, you: GeoPoint, now: Date, saving: Bool) async {
        let a = announcer(.blowingSnow, s)
        guard a.isOn else { sourceStatus["Ground blizzard"] = "Off"; return }
        guard !s.blowingSnow.winterOnly || BlowingSnowWatch.inSeason(now) else {
            sourceStatus["Ground blizzard"] = "Waiting for winter (October to April)"
            return
        }
        guard due("snow", minutes: s.blowingSnow.pollMinutes, saving: saving, now: now) else { return }
        lastRun["snow"] = now
        let miles = a.rule.maxDistanceMiles > 0 ? a.rule.maxDistanceMiles : 30
        var obs: [RadioPlusCore.SurfaceOb] = []
        var failed = 0
        for net in IEMCurrents.networks(near: you, miles: miles, roadStations: s.blowingSnow.includeRoadStations) {
            if let d = try? await fetcher.get(IEMCurrents.url(network: net), headers: Self.headers), let o = try? IEMCurrents.parse(d) {
                obs += o
            } else {
                failed += 1
            }
        }
        surfaceObs = obs
        sourceStatus["Ground blizzard"] = "\(obs.filter { Geo.distanceMiles(you, $0.point) <= miles }.count) stations within \(Int(miles)) mi"
            + (failed > 0 ? " · \(failed) networks didn't answer" : "") + " · checked \(now.formatted(date: .omitted, time: .shortened))"
        var out: [Announcement] = []
        if let ann = snow.update(obs: obs, you: you, heading: dirHeading, now: now, announcer: a, options: s.blowingSnow, compass: compass) {
            out.append(ann)
        }
        if s.blowingSnow.useWSSI {
            var best: WSSI.Result?
            var ahead = false
            var answered = false
            if let d = try? await fetcher.get(WSSI.pointURL(you), headers: Self.headers), let r = try? WSSI.parse(d) {
                best = r
                answered = true
            }
            if let h = heading {
                let p = Geo.destination(from: you, bearingDegrees: h, miles: 25)
                if let d = try? await fetcher.get(WSSI.pointURL(p), headers: Self.headers), let r = try? WSSI.parse(d),
                   r.impact > (best?.impact ?? WSSIImpact.none) {
                    best = r
                    ahead = true
                }
            }
            // No answer isn't "no impact".
            let checked = now.formatted(date: .omitted, time: .shortened)
            sourceStatus["WSSI"] = answered || best != nil ? "Blowing snow impact: \((best?.impact ?? WSSIImpact.none).label) · checked \(checked)"
                : "Didn't answer at \(checked)"
            if answered || best != nil, let ann = snow.update(wssi: best, ahead: ahead, now: now, announcer: a, options: s.blowingSnow) { out.append(ann) }
        }
        model.deliverFromModule(out)
    }

    // MARK: Quiet hours

    private func quietHoursCheck(_ s: RadioPlusSettings, now: Date) {
        let quiet = s.quietHours.isQuiet(at: now)
        defer { wasQuiet = quiet }
        guard wasQuiet, !quiet else { return }
        let held = heldDuringQuiet
        heldDuringQuiet = 0
        guard s.quietHours.summaryAtEnd, let text = QuietHours.summary(held: held) else { return }
        model.deliverFromModule([Announcement(date: now, category: .summary, title: "Quiet hours are over", spokenText: text,
                                              mode: .speak, priority: 4, notify: false)])
    }

    // MARK: Widget and Live Activity

    func refreshSnapshot(monitoring: Bool) async {
        let now = Date()
        let s = settings
        let arrival = track.soonest.map { SnapshotPing(title: "Storm arrives", date: $0.arrival) }
        let snap = RadioSnapshotBuilder.make(
            alerts: model.activeAlerts.map { RadioSnapshotBuilder.AlertInput($0) }, monitoring: monitoring,
            profileName: model.profile.name, you: you, heading: dirHeading, now: now, timeZone: .current,
            sunsetReminderMinutes: model.profile.sunsetReminderMinutes, quiet: s.quietHours, stormArrival: arrival,
            lastMessage: model.feed.first, color: { NWSHazardColors.color($0) })
        let changed = snapshot.map { !Self.sameForWidget($0, snap) } ?? true
        snapshot = snap
        if s.widget, sharedFolder != nil, changed {
            RadioSharedContainer.write(snap)
            WidgetCenter.shared.reloadAllTimelines()
        }
        if monitoring && s.liveActivity {
            live.update(RadioLiveState.make(from: snap, stormArrival: arrival, now: now), profileName: snap.profileName)
        } else {
            live.end()
        }
    }

    private static func sameForWidget(_ a: RadioSnapshot, _ b: RadioSnapshot) -> Bool {
        var a2 = a, b2 = b
        a2.updated = .distantPast
        b2.updated = .distantPast
        return a2 == b2 && b.updated.timeIntervalSince(a.updated) < 15 * 60
    }

    // MARK: Try it (replay scenarios from RadioPlusCore)

    /// Plays one test scenario through the real delivery path (feed, banner, speech) with your current settings.
    func play(_ scenario: RadioPlusScenario) {
        let list = scenario.run(settings, profileID, Date())
        if list.isEmpty {
            model.say(Announcement(date: Date(), category: .system, title: "Nothing to say",
                                   spokenText: "\(scenario.kind.title) is turned off in this profile, or the test is outside your distance setting.",
                                   mode: .speak, priority: 3, notify: false))
        } else {
            // Played right away and logged in the feed, like the radio's own test buttons.
            for a in list { model.say(a) }
        }
    }

    static func age(_ d: Date, now: Date) -> String {
        let m = Int(now.timeIntervalSince(d) / 60)
        return m < 1 ? "just now" : m == 1 ? "1 min ago" : m < 120 ? "\(m) min ago" : "\(m / 60) h ago"
    }
}
