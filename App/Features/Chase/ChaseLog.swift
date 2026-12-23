import SwiftUI
import UIKit
import CoreLocation
import UserNotifications
import Combine
import StormRadioCore
import ChaseKit
import ChaseLogCore

/// The Chase tab's state (spec 06): the chase log, marks, recoveries, gear and timers. One instance, kept for the
/// app's lifetime so tabs can be rebuilt freely. Files live in Documents/Chase Log (visible in the Files app).
@MainActor
final class ChaseLog: ObservableObject {
    static let shared = ChaseLog()

    let store: ChaseLogStore
    @Published private(set) var chases: [ChaseRecord]
    @Published private(set) var marks: [ChaseMark]
    @Published private(set) var recoveries: [RecoveryRecord]
    @Published private(set) var gear: [GearItem]
    @Published private(set) var state: ChaseLogState
    /// The newest mark (the MARK button shows it for a moment, with label buttons).
    @Published private(set) var lastMark: ChaseMark?
    @Published private(set) var summaryRefreshing = false
    /// Nearest NWS observation (wind chill timer, Kestrel pressure).
    @Published private(set) var observation: StationObservation?
    @Published private(set) var observationError: String?
    @Published private(set) var observationLoading = false
    /// Said when the station was picked from an old or made-up position ("Nearest to where you were 2 hours ago").
    @Published private(set) var observationPlaceNote: String?
    /// Spoken "drive home" check, shown on screen too.
    @Published var homeCheck: String?

    let signal = SignalLogger()
    let markSources = MarkSources()
    private var started = false
    private var trackToken: UUID?
    private var saveTasks: [String: Task<Void, Never>] = [:]
    private var outsideTasks: [Task<Void, Never>] = []
    private var lastReportCheck = Date.distantPast
    private var lastSummary = Date.distantPast
    private var cancellables: Set<AnyCancellable> = []

    static var root: URL { Storage.documents.appendingPathComponent("Chase Log", isDirectory: true) }

    init() {
        store = ChaseLogStore(root: Self.root)
        chases = store.loadChases()
        marks = store.loadMarks()
        recoveries = store.loadRecoveries()
        gear = store.loadGear()
        state = store.loadState()
    }

    var services: ChaseServices { ChaseServices.shared }
    var settings: ChaseLogSettings { services.chase.module(ChaseLogSettings.self) }
    var openChase: ChaseRecord? { chases.first { $0.isOpen } }
    var runningRecovery: RecoveryRecord? { recoveries.first { $0.isRunning } }

    func chase(_ id: String) -> ChaseRecord? { chases.first { $0.id == id } }

    /// Called once at launch by the module.
    func start() {
        guard !started else { return }
        started = true
        trackToken = services.track.observe { point in
            Task { @MainActor in ChaseLog.shared.trackPoint(point) }
        }
        markSources.onMark = { [weak self] source in self?.mark(source: source) }
        markSources.configure(settings)
        services.$chase
            .map { $0.module(ChaseLogSettings.self) }
            .removeDuplicates()
            .sink { [weak self] s in self?.markSources.configure(s) }
            .store(in: &cancellables)
        // An open chase keeps location (and the chase track) running, in the background too, monitoring or not.
        $chases
            .map { list in list.contains { $0.isOpen } }
            .removeDuplicates()
            .sink { open in
                if open { AppModel.shared.location.want("open-chase", precise: true, background: true) }
                else { AppModel.shared.location.unwant("open-chase") }
            }
            .store(in: &cancellables)
        // Resume an "I'm outside" timer after a relaunch.
        if let since = state.outsideSince {
            scheduleOutside(since: since, notify: false)
        }
    }

    // MARK: Position

    /// The freshest position we have (track or the radio's location), if under `maxAge` seconds old.
    func currentPoint(maxAge: TimeInterval = 120, now: Date = Date()) -> TrackPoint? {
        var best = services.track.last
        if let loc = AppModel.shared.location.location, loc.horizontalAccuracy >= 0, loc.timestamp > (best?.time ?? .distantPast) {
            best = TrackPoint(time: loc.timestamp, lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                              altitude: loc.verticalAccuracy >= 0 ? loc.altitude : nil, speed: loc.speed >= 0 ? loc.speed : nil,
                              course: loc.course >= 0 ? loc.course : nil, accuracy: loc.horizontalAccuracy)
        }
        guard let p = best, abs(now.timeIntervalSince(p.time)) <= maxAge else { return nil }
        return p
    }

    // MARK: Marks

    /// Marks this moment. The time is exact; the position comes from the last fix (or a fix asked for now).
    @discardableResult
    func mark(source: MarkSource, label: String? = nil, note: String? = nil) -> ChaseMark {
        let now = Date()
        var m = ChaseMark(time: now, label: label, note: note, source: source)
        if let p = currentPoint(maxAge: 30, now: now) { m.locate(p) }
        marks.append(m)
        store.saveMarks(marks)
        lastMark = m
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if settings.speakMarks {
            AppModel.shared.speech.enqueue(Announcement(date: now, category: .system, title: "Marked", spokenText: "Marked.",
                                                        mode: .speak, priority: 4, notify: false, kind: "chaselog"))
        }
        if m.lat == nil { Task { await fillPosition(markID: m.id) } }
        return m
    }

    /// How old a position may be and still say roughly where a mark was made (its age is shown on the mark).
    static let oldMarkPosition: TimeInterval = 15 * 60

    /// Asks for a fix now and waits up to `seconds` for one under a minute old.
    private func freshPoint(seconds: Double) async -> TrackPoint? {
        let location = AppModel.shared.location
        // Keeps updates on while waiting, even if you leave the screen that wanted them.
        let key = "fresh-fix-\(UUID().uuidString)"
        location.requestPermission()
        location.want(key)
        defer { location.unwant(key) }
        location.requestOnce()
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let p = currentPoint(maxAge: 60) { return p }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return currentPoint(maxAge: 60)
    }

    /// Waits up to `seconds` for a fix and puts it on a mark that had none. Without one, the last position from up to
    /// 15 minutes before is used, and the mark says how old it is.
    func fillPosition(markID: String, seconds: Double = 20) async {
        let fresh = await freshPoint(seconds: seconds)
        guard let i = marks.firstIndex(where: { $0.id == markID }), marks[i].lat == nil,
              let p = fresh ?? currentPoint(maxAge: Self.oldMarkPosition) else { return }
        marks[i].locate(p)
        store.saveMarks(marks)
        if lastMark?.id == markID { lastMark = marks[i] }
    }

    func update(_ m: ChaseMark) {
        guard let i = marks.firstIndex(where: { $0.id == m.id }) else { return }
        var m = m
        if m.lat == nil, marks[i].lat != nil {
            // The position came in while the mark was being edited: keep it.
            m.lat = marks[i].lat
            m.lon = marks[i].lon
            m.accuracy = marks[i].accuracy
            m.speed = marks[i].speed
            m.heading = marks[i].heading
            m.positionDelaySeconds = marks[i].positionDelaySeconds
        }
        marks[i] = m
        if lastMark?.id == m.id { lastMark = m }
        store.saveMarks(marks)
    }

    func delete(_ m: ChaseMark) {
        marks.removeAll { $0.id == m.id }
        if lastMark?.id == m.id { lastMark = nil }
        store.saveMarks(marks)
    }

    func clearLastMark() { lastMark = nil }

    func marks(in chase: ChaseRecord) -> [ChaseMark] {
        let end = chase.effectiveEnd()
        return marks.filter { $0.time >= chase.start && $0.time <= end }
    }

    // MARK: Chases

    @discardableResult
    func startChase(auto: Bool = false, wakeTime: Date? = nil, title: String? = nil) -> ChaseRecord {
        if let open = openChase { return open }
        let now = Date()
        let c = ChaseRecord(title: title ?? ChaseRecord.defaultTitle(start: now), start: now, autoStarted: auto, wakeTime: wakeTime)
        chases.insert(c, at: 0)
        store.save(c)
        state.suppressAutoStart = false
        saveState()
        if auto {
            say("Chase started. The chase log is recording.", title: "Chase started")
        }
        if !AppModel.shared.monitoring {
            // The GPS track only records while the radio is monitoring.
            AppModel.shared.startMonitoring()
        }
        return c
    }

    func endChase(at end: Date = Date(), byHand: Bool = true) {
        guard var c = openChase else { return }
        c.end = max(c.start, end)
        update(c, saveNow: true)
        if byHand, let p = currentPoint(), !settings.isHome(p.point) {
            state.suppressAutoStart = true
            saveState()
        }
        refreshSummary(c.id)
    }

    /// Saves a changed chase (debounced: typing in a note doesn't rewrite the file on every key).
    func update(_ c: ChaseRecord, saveNow: Bool = false) {
        guard let i = chases.firstIndex(where: { $0.id == c.id }) else { return }
        chases[i] = c
        saveTasks[c.id]?.cancel()
        if saveNow {
            store.save(c)
        } else {
            saveTasks[c.id] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !Task.isCancelled, let self, let latest = self.chase(c.id) else { return }
                self.store.save(latest)
            }
        }
    }

    func binding(_ id: String) -> Binding<ChaseRecord> {
        Binding(get: { self.chase(id) ?? ChaseRecord(title: "", start: Date()) },
                set: { self.update($0) })
    }

    func delete(_ c: ChaseRecord) {
        chases.removeAll { $0.id == c.id }
        store.delete(c)
    }

    /// Works out the chase's summary from the track (off the main thread).
    func refreshSummary(_ id: String) {
        guard let c = chase(id) else { return }
        summaryRefreshing = true
        let track = services.track
        let homes = settings.homes
        Task.detached(priority: .utility) {
            let pts = track.points(from: c.start, to: c.effectiveEnd())
            let s = ChaseStats.summarize(chase: c, points: pts, homes: homes)
            await MainActor.run {
                let log = ChaseLog.shared
                log.summaryRefreshing = false
                guard var latest = log.chase(id) else { return }
                // Old track days deleted: keep the summary worked out while they still existed.
                if s.pointCount == 0, let old = latest.summary, old.pointCount > 0 { return }
                latest.summary = s
                log.update(latest, saveNow: true)
            }
        }
    }

    func addPhoto(_ data: Data, to chaseID: String, kind: PhotoRef.Kind = .general) {
        guard var c = chase(chaseID), let name = store.savePhoto(Self.jpeg(data) ?? data) else { return }
        c.photos.append(PhotoRef(fileName: name, time: Date(), kind: kind))
        update(c, saveNow: true)
    }

    func removePhoto(_ p: PhotoRef, from chaseID: String) {
        guard var c = chase(chaseID) else { return }
        c.photos.removeAll { $0.id == p.id }
        store.deletePhoto(p.fileName)
        update(c, saveNow: true)
    }

    /// Shrinks a photo to at most 2048 px as JPEG (keeps the chase log small).
    static func jpeg(_ data: Data, maxSide: CGFloat = 2048) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        let scale = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        return out.jpegData(compressionQuality: 0.8)
    }

    // MARK: Background tick (every 30 s)

    func tick() async {
        let now = Date()
        let model = AppModel.shared
        let s = settings

        // Auto start / stop.
        let action = AutoChase.decide(settings: s, monitoring: model.monitoring, profileName: model.profile.name, last: services.track.last,
                                      openChase: openChase, backHomeSince: state.backHomeSince, now: now)
        switch action {
        case .start where !state.suppressAutoStart: startChase(auto: true)
        case .stop(let at):
            endChase(at: at, byHand: false)
            say("Welcome home. The chase log has ended the chase.", title: "Chase ended")
        default: break
        }

        guard var c = openChase else { return }
        var changed = false
        // Warnings: keep every version the radio sees while the chase is open.
        let active = model.activeAlerts.map { (key: $0.id, alert: $0.alert) }
        if WarningArchive.record(active, into: &c.warnings, now: now) { changed = true }
        // Storm reports near the route (every 2 minutes).
        if now.timeIntervalSince(lastReportCheck) >= 120, !model.reports.isEmpty {
            lastReportCheck = now
            let pts = services.track.points(from: c.start, to: now)
            let near = ReportMatcher.near(model.reports, track: pts, start: c.start, end: now, radiusMiles: s.reportRadiusMiles)
            if ReportMatcher.merge(near, into: &c.reports) { changed = true }
        }
        if changed { update(c) }
        // Fatigue reminders.
        let pts = services.track.points(from: c.start, to: now)
        let status = Fatigue.status(chaseStart: c.start, wakeTime: c.wakeTime, points: pts, homes: s.homes, homeMph: s.driveHomeMph, now: now)
        var advisor = state.fatigue
        let due = advisor.due(status, settings: s, now: now)
        if advisor != state.fatigue { state.fatigue = advisor; saveState() }
        for r in due { say(r.text, title: "Fatigue check") }
        // Keep the summary fresh while open (every 3 minutes).
        if now.timeIntervalSince(lastSummary) >= 180 {
            lastSummary = now
            refreshSummary(c.id)
        }
    }

    func fatigueStatus(now: Date = Date()) -> FatigueStatus? {
        guard let c = openChase else { return nil }
        let s = settings
        return Fatigue.status(chaseStart: c.start, wakeTime: c.wakeTime, points: services.track.points(from: c.start, to: now),
                              homes: s.homes, homeMph: s.driveHomeMph, now: now)
    }

    /// "Drive home is X hours, you've been up Y hours" — shown and spoken.
    func headingHomeCheck() {
        let status = fatigueStatus() ?? {
            let s = settings
            let pts = currentPoint(maxAge: 3600).map { [$0] } ?? []
            return Fatigue.status(chaseStart: Date().addingTimeInterval(-60), wakeTime: nil, points: pts, homes: s.homes, homeMph: s.driveHomeMph)
        }()
        let text = Fatigue.homeCheckText(status)
        homeCheck = text
        say(text, title: "Drive home", now: true)
    }

    // MARK: Track points (home area, cell signal)

    private func trackPoint(_ p: TrackPoint) {
        let s = settings
        if !s.homes.isEmpty {
            if s.isHome(p.point) {
                if state.backHomeSince == nil { state.backHomeSince = p.time }
                if state.suppressAutoStart { state.suppressAutoStart = false }
            } else if state.backHomeSince != nil {
                state.backHomeSince = nil
            }
        }
        // Cell signal: while a chase is open, or while driving anywhere.
        guard s.signalLogging else { return }
        let moving = (p.mph ?? 0) >= 5
        guard openChase != nil || moving else { return }
        if SignalLog.shouldSample(lastTime: state.lastSignalTime, lastPoint: signal.lastPoint, now: p.time, here: p.point,
                                  everyMiles: s.signalEveryMiles, everyMinutes: s.signalEveryMinutes, saving: AppModel.shared.savingData) {
            state.lastSignalTime = p.time
            signal.lastPoint = p.point
            Task {
                let sample = await signal.sample(at: p)
                store.append(sample)
            }
        }
    }

    // MARK: Recoveries and gear

    @discardableResult
    func startRecovery() -> RecoveryRecord {
        if let r = runningRecovery { return r }
        let p = currentPoint(maxAge: 120)
        let r = RecoveryRecord(start: Date(), lat: p?.lat, lon: p?.lon, place: "", chaseID: openChase?.id)
        recoveries.insert(r, at: 0)
        store.saveRecoveries(recoveries)
        Task { await fillPlace(recoveryID: r.id, from: p) }
        return r
    }

    /// Fills in where a recovery is (position and county) once a fix comes in. Only from your real position, never the
    /// radio's listening point; an older position (up to 10 minutes) is used last, and the place says so.
    private func fillPlace(recoveryID: String, from known: TrackPoint?) async {
        var p = known
        var note = ""                 // "position from 6 min earlier"
        if p == nil { p = await freshPoint(seconds: 20) }
        if p == nil, let old = currentPoint(maxAge: 600) {
            p = old
            note = "position from \(max(1, Int(-old.time.timeIntervalSinceNow / 60))) min earlier"
        }
        guard let p else { return }
        change(recoveryID) {
            guard $0.lat == nil else { return }
            $0.lat = p.lat
            $0.lon = p.lon
            // Said in the notes, because a place you typed yourself is left alone.
            if !note.isEmpty { $0.notes += ($0.notes.isEmpty ? "" : "\n") + Spoken.capitalizeFirst(note) + "." }
        }
        guard let county = await AppModel.shared.county(at: p.point) else { return }
        change(recoveryID) { if $0.place.isEmpty { $0.place = county.displayName + (note.isEmpty ? "" : " (\(note))") } }
    }

    /// Changes the saved copy of a recovery, so two screens can't overwrite each other's changes.
    func change(_ id: String, _ edit: (inout RecoveryRecord) -> Void) {
        guard let i = recoveries.firstIndex(where: { $0.id == id }) else { return }
        edit(&recoveries[i])
        store.saveRecoveries(recoveries)
    }

    func save(_ r: RecoveryRecord) {
        if let i = recoveries.firstIndex(where: { $0.id == r.id }) { recoveries[i] = r } else { recoveries.insert(r, at: 0) }
        store.saveRecoveries(recoveries)
    }

    func delete(_ r: RecoveryRecord) {
        recoveries.removeAll { $0.id == r.id }
        for p in r.photos { store.deletePhoto(p.fileName) }
        store.saveRecoveries(recoveries)
    }

    func addPhoto(_ data: Data, toRecovery id: String, kind: PhotoRef.Kind) {
        guard var r = recoveries.first(where: { $0.id == id }), let name = store.savePhoto(Self.jpeg(data) ?? data) else { return }
        r.photos.append(PhotoRef(fileName: name, time: Date(), kind: kind))
        save(r)
    }

    func removePhoto(_ p: PhotoRef, fromRecovery id: String) {
        guard var r = recoveries.first(where: { $0.id == id }) else { return }
        r.photos.removeAll { $0.id == p.id }
        store.deletePhoto(p.fileName)
        save(r)
    }

    func save(_ g: GearItem) {
        if let i = gear.firstIndex(where: { $0.id == g.id }) { gear[i] = g } else { gear.append(g) }
        store.saveGear(gear)
    }

    func delete(_ g: GearItem) {
        gear.removeAll { $0.id == g.id }
        store.saveGear(gear)
    }

    func status(_ g: GearItem) -> GearStatus { GearStatus(gear: g, recoveries: recoveries) }

    /// Spoken after a recovery is saved, when a rope or strap is due for a look.
    func gearReminder(after r: RecoveryRecord) {
        let due = gear.filter { g in r.gearUse.contains { $0.gearID == g.id } }.filter { status($0).inspectDue || status($0).replaceDue }
        guard !due.isEmpty else { return }
        say("Inspect your \(due.map { $0.name.lowercased() }.joined(separator: " and ")) before the next pull.", title: "Gear check")
    }

    // MARK: Wind chill timer

    var outsidePlan: OutsidePlan? {
        guard state.outsideSince != nil else { return nil }
        let minutes = Double(settings.outsideReminderMinutes)
        guard let wc = state.outsideWindChillF else { return OutsidePlan(defaultMinutes: minutes) }
        return OutsidePlan(windChillF: wc, windMph: state.outsideWindMph ?? 0, defaultMinutes: minutes)
    }

    /// nil wind chill = nothing was entered: only the plain "time to warm up" reminder.
    func startOutside(windChillF: Double?, windMph: Double?) {
        let now = Date()
        state.outsideSince = now
        state.outsideWindChillF = windChillF
        state.outsideWindMph = windMph
        saveState()
        scheduleOutside(since: now, notify: true)
    }

    func stopOutside() {
        state.outsideSince = nil
        saveState()
        outsideTasks.forEach { $0.cancel() }
        outsideTasks = []
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["chaselog.outside.headsup", "chaselog.outside.warmup"])
    }

    private func scheduleOutside(since: Date, notify: Bool) {
        outsideTasks.forEach { $0.cancel() }
        outsideTasks = []
        guard let plan = outsidePlan else { return }
        let degrees = state.outsideWindChillF.map { "\(Int($0.rounded()))" } ?? "unknown"
        let cold = state.outsideWindMph == nil ? "The temperature is \(degrees) and no wind was entered" : "Wind chill is \(degrees)"
        var steps: [(String, Double, String)] = []
        if let h = plan.headsUpMinutes {
            steps.append(("chaselog.outside.headsup", h, "You've been outside \(Int(h.rounded())) minutes. \(cold). Start heading back to warm up soon."))
        }
        steps.append(("chaselog.outside.warmup", plan.warmUpMinutes,
                      plan.risk.minutesLow != nil
                        ? "Warm up now. \(cold), and frostbite is possible on exposed skin."
                        : "You've been outside \(Int(plan.warmUpMinutes.rounded())) minutes. Time to warm up."))
        for (id, minutes, text) in steps {
            let fire = since.addingTimeInterval(minutes * 60)
            let wait = fire.timeIntervalSinceNow
            guard wait > 0 else { continue }
            if notify {
                let content = UNMutableNotificationContent()
                content.title = "Wind chill timer"
                content.body = text
                content.sound = .default
                content.interruptionLevel = .active
                let req = UNNotificationRequest(identifier: id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))
                UNUserNotificationCenter.current().add(req)
            }
            outsideTasks.append(Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.say(text, title: "Wind chill timer", now: true)
            })
        }
    }

    // MARK: Nearest observation

    /// True when a new report came in. When it didn't, the last one stays (its age is shown) with the reason.
    @discardableResult
    func fetchObservation() async -> Bool {
        guard !observationLoading else { return false }
        observationLoading = true
        defer { observationLoading = false }
        // Where you are now; without a recent fix, wait a moment for one, then use the last known position and say so.
        var point = currentPoint(maxAge: 300)?.point
        var note: String?
        if point == nil { point = await freshPoint(seconds: 5)?.point }
        if point == nil, let old = currentPoint(maxAge: .greatestFiniteMagnitude) {
            point = old.point
            note = "Nearest to where you were \(Spoken.duration(minutes: max(1, Int(-old.time.timeIntervalSinceNow / 60)))) ago (no newer position)."
        }
        if point == nil, let listening = AppModel.shared.youPoint {
            point = listening
            note = "Nearest to the radio's listening point, not to you (no position yet)."
        }
        guard let p = point else {
            observationError = "No position yet. Allow location for the app, or wait a few seconds."
            return false
        }
        do {
            observation = try await ObservationFetcher.nearest(to: p)
            observationError = nil
            observationPlaceNote = note
            return true
        } catch {
            observationError = (error as? ObservationError)?.localizedDescription
                ?? "Couldn't get the nearest station: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: Speech

    /// Speaks through the radio's voice (never touches the audio session itself).
    func say(_ text: String, title: String, now: Bool = false) {
        let a = Announcement(date: Date(), category: .system, title: title, spokenText: text, detailText: text, mode: .speak,
                             priority: now ? 5 : 3, notify: false, kind: "chaselog")
        if now { AppModel.shared.say(a) } else { AppModel.shared.speech.enqueue(a) }
    }

    private func saveState() { store.saveState(state) }

    // MARK: Signal import

    func importSignal(_ data: Data) -> String {
        do {
            let samples = try SignalLog.decodeFile(data)
            let added = store.importSignal(samples)
            return added == 0 ? "Nothing new in that file." : "Added \(added) connection checks."
        } catch {
            return "That file isn't a signal log or chase export."
        }
    }
}

/// Gets the nearest station's latest observation: api.weather.gov (`/points` → its `observationStations` list →
/// `/stations/{id}/observations/latest`), and if that fails the nearest airport report from aviationweather.gov.
enum ObservationFetcher {
    static func nearest(to p: GeoPoint) async throws -> StationObservation {
        var nws: StationObservation?
        var failure: Error = ObservationError.noData
        do {
            let o = try await fromNWS(p)
            if ObservationChooser.isComplete(o, now: Date()) { return o }
            nws = o
        } catch {
            failure = error
        }
        // The backup, when the NWS doesn't answer or has nothing recent with wind: the nearest METAR.
        let metar = try? MetarParser.nearest(try await get(MetarParser.url(near: p), accept: "application/json"), to: p)
        // If that fails too, say what went wrong with the NWS.
        guard let best = ObservationChooser.best([nws, metar].compactMap { $0 }, now: Date()) else { throw failure }
        return best
    }

    private static func fromNWS(_ p: GeoPoint) async throws -> StationObservation {
        let pointsURL = URL(string: String(format: "https://api.weather.gov/points/%.4f,%.4f", p.lat, p.lon))!
        let stationsURL = try ObservationParser.observationStationsURL(try await get(pointsURL))
        let stations = try ObservationParser.stations(try await get(stationsURL))
        guard !stations.isEmpty else { throw ObservationError.noStations }
        var lastError: Error = ObservationError.noData
        var found: [StationObservation] = []
        for s in stations.prefix(6) {
            do {
                let url = URL(string: "https://api.weather.gov/stations/\(s.id)/observations/latest")!
                let o = try ObservationParser.observation(try await get(url), stationID: s.id, stationName: s.name)
                if ObservationChooser.isComplete(o, now: Date()) { return o }
                found.append(o)
            } catch {
                lastError = error
                // No signal or a server that hangs: don't wait it out station by station.
                if let e = error as? ObservationError, e == .offline || e == .http(504) { break }
            }
        }
        guard let best = ObservationChooser.best(found, now: Date()) else { throw lastError }
        return best
    }

    private static func get(_ url: URL, accept: String = "application/geo+json") async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("UltimateChase/1.0 (personal storm chasing app)", forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw ObservationError.http(h.statusCode) }
            return data
        } catch let e as URLError where e.code == .notConnectedToInternet || e.code == .dataNotAllowed {
            throw ObservationError.offline
        } catch let e as URLError where e.code == .timedOut {
            throw ObservationError.http(504)
        }
    }
}
