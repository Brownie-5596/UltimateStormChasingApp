import Foundation

public struct SourceStatus: Hashable, Sendable {
    public var lastAttempt: Date?
    public var lastSuccess: Date?
    public var lastError: String?
    public var itemCount: Int = 0

    public var ok: Bool { lastError == nil && lastSuccess != nil }
}

/// One active alert as shown in the app.
public struct ActiveAlertInfo: Identifiable, Sendable {
    public var id: String
    public var alert: WeatherAlert
    public var title: String
    public var distanceMiles: Double?
    public var bearing: Double?
    public var inside: Bool
    public var inRange: Bool
    public var risk: Int
    public var path: PathResult?
    public var priority: Int
}

/// The brain of the radio: polls the data sources, tracks what changed and decides what to announce.
///
/// An actor, so polling, location updates and on-demand reads can safely overlap.
public actor StormMonitor {
    public private(set) var settings: AppSettings
    public var profile: Profile { settings.activeProfile }
    public let client: WeatherClient
    public let tracker = AlertTracker()
    public private(set) var timeZone: TimeZone = .current

    public private(set) var gpsPoint: GeoPoint?
    public private(set) var pointInfo: PointInfo?
    public private(set) var reports: [String: StormReport] = [:]
    public private(set) var mds: [MesoscaleDiscussion] = []
    public private(set) var watches: [SPCWatch] = []
    public private(set) var outlooks: [Int: OutlookSummary] = [:]
    public private(set) var afds: [String: AreaForecastDiscussion] = [:]
    /// Hazardous weather outlooks by office.
    public private(set) var hwos: [String: HazardousWeatherOutlook] = [:]
    /// Latest products from the NWS offices around you, newest first.
    public private(set) var officeProducts: [OfficeProduct] = []
    var officeFeedReady = false
    public private(set) var status: [String: SourceStatus] = [:]
    /// Zone/county outlines keyed by API URL. The app can persist this between launches.
    public private(set) var zoneCache: [String: GeoShape] = [:]

    var outlookLayers: [Int: [String: OutlookLayer]] = [:]
    var seenReports: Set<String> = []
    var reportsInitialized = false
    var announcedReports: [StormReport] = []
    var seenProducts: Set<String> = []
    var initializedFeeds: Set<String> = []
    var needsStartupSummary = true
    var pointInfoTask: Date?
    var sunsetReminded: Date?

    public init(settings: AppSettings, client: WeatherClient = WeatherClient()) {
        self.settings = settings
        self.client = client
        client.contactInfo = settings.general.contactInfo
        client.mpingAPIKey = settings.general.mpingAPIKey
        tracker.areaChangeThresholdPercent = max(5, settings.activeProfile.updates.areaReducedMinPercent)
    }

    // MARK: Settings & location

    public func setTimeZone(_ tz: TimeZone) { timeZone = tz }

    public func setZoneCache(_ cache: [String: GeoShape]) { zoneCache.merge(cache) { a, _ in a } }

    public var activeEventCount: Int { tracker.activeEvents.count }

    /// Speak a startup summary on the next alert poll (e.g. when monitoring is switched on).
    public func requestStartupSummary() { needsStartupSummary = true }

    /// Apply new settings. Alert state is re-baselined quietly so a settings change doesn't cause a burst of speech.
    public func apply(settings new: AppSettings) {
        let profileChanged = new.activeProfileID != settings.activeProfileID
        let alertSettingsChanged = new.activeProfile.alertRules != profile.alertRules
            || new.activeProfile.location != profile.location
            || new.activeProfile.otherAlertsRule != profile.otherAlertsRule
        settings = new
        client.contactInfo = new.general.contactInfo
        client.mpingAPIKey = new.general.mpingAPIKey
        tracker.areaChangeThresholdPercent = max(5, profile.updates.areaReducedMinPercent)
        if profileChanged || alertSettingsChanged {
            tracker.reset()
            if profileChanged { needsStartupSummary = true }
        }
    }

    /// The point distances are measured from: GPS or the fixed point (falls back to the other, then the polygon center).
    public var referencePoint: GeoPoint? {
        let loc = profile.location
        let p: GeoPoint?
        switch loc.mode {
        case .fixed: p = loc.fixedPoint ?? gpsPoint
        case .gps: p = gpsPoint ?? loc.fixedPoint
        }
        if p == nil, loc.areaMode == .polygon, loc.polygon.count >= 3 { return Geo.centroid(GeoShape(ring: loc.polygon)) }
        return p
    }

    var usingGPS: Bool { profile.location.mode == .gps && gpsPoint != nil }

    var areaPolygon: GeoShape? {
        let loc = profile.location
        guard loc.areaMode == .polygon, loc.polygon.count >= 3 else { return nil }
        return GeoShape(ring: loc.polygon)
    }

    /// Call when the phone's location changes. Returns entered/left/path announcements.
    public func updateLocation(_ p: GeoPoint?, now: Date) -> [Announcement] {
        let hadReference = referencePoint != nil
        gpsPoint = p
        guard tracker.initialized else { return [] }
        updateFocus()
        if !hadReference && referencePoint != nil {
            // First fix after alerts were already loaded: baseline quietly and give one summary
            // instead of announcing every in-range alert as "came into range".
            baselineQuietly(now: now)
            needsStartupSummary = false
            return profile.startupSummary ? [nearbySummary(now: now, startup: true)] : []
        }
        return evaluateLocation(now: now)
    }

    /// Marks the current range/inside state of every alert as already known, without announcing.
    func baselineQuietly(now: Date) {
        guard let ref = referencePoint else { return }
        for e in liveEvents(now: now) {
            let a = e.current
            let zm = zoneMatch(a)
            let inRange = isInRange(a, zoneMatch: zm)
            let inside = AlertGeo.isInside(a, ref, zoneMatch: zm)
            var fired = e.pathThresholdsFired
            if let pr = pathResult(a, now: now), pr.inPath, let eta = pr.etaMinutes {
                for t in profile.path.leadTimesMinutes where Double(t) >= eta { fired.insert(t) }
            }
            tracker.update(e.key) {
                $0.inRange = inRange
                $0.userInside = inside
                $0.announced = $0.announced || inRange
                $0.pathThresholdsFired = fired
            }
        }
    }

    func refreshPointInfoIfNeeded() async {
        guard let ref = referencePoint else { return }
        if let info = pointInfo, Geo.distanceMiles(info.point, ref) < 3 { return }
        if let last = pointInfoTask, Date().timeIntervalSince(last) < 20 { return }
        pointInfoTask = Date()
        do {
            pointInfo = try await client.pointInfo(ref)
            markOK("NWS location", count: 1)
        } catch {
            markError("NWS location", error)
        }
    }

    func alertStates() -> [String]? {
        guard settings.general.limitToNearbyStates, let st = pointInfo?.state, StateNeighbors.map[st] != nil else { return nil }
        return StateNeighbors.withNeighbors([st])
    }

    func markOK(_ source: String, count: Int) {
        var s = status[source] ?? SourceStatus()
        s.lastAttempt = Date()
        s.lastSuccess = Date()
        s.lastError = nil
        s.itemCount = count
        status[source] = s
    }

    func markError(_ source: String, _ error: Error) {
        var s = status[source] ?? SourceStatus()
        s.lastAttempt = Date()
        s.lastError = error.localizedDescription
        status[source] = s
    }

    // MARK: Range logic

    func zoneMatch(_ a: WeatherAlert) -> Bool {
        guard let info = pointInfo, let ref = referencePoint, Geo.distanceMiles(info.point, ref) < 3 else { return false }
        return !info.ugcCodes.isDisjoint(with: Set(a.ugc))
    }

    /// Tells the tracker where you are, so a county-based alert's times and text come from the part that covers you.
    func updateFocus() {
        let ref = referencePoint
        let codes = pointInfo.flatMap { info in ref.map { Geo.distanceMiles(info.point, $0) < 3 ? info.ugcCodes : [] } } ?? []
        tracker.setFocus(codes: codes, point: ref)
    }

    /// Tracked alerts that haven't run out. With no signal nothing tells us an alert ended, so its own end time does.
    func liveEvents(now: Date) -> [TrackedEvent] {
        tracker.activeEvents.filter { $0.latest.endTime.map { $0 > now } ?? true }
    }

    func inMonitoredArea(_ a: WeatherAlert, zoneMatch zm: Bool) -> Bool {
        if let area = areaPolygon {
            if let g = a.geometry { return Geo.intersects(g, area) || zm }
            return zm
        }
        guard let ref = referencePoint else { return false }
        guard let d = AlertGeo.rangeDistance(a, from: ref, zoneMatch: zm) else { return false }
        return d <= profile.location.radiusMiles
    }

    func isInRange(_ a: WeatherAlert, zoneMatch zm: Bool) -> Bool {
        let rule = profile.rule(for: a.event)
        guard rule.enabled, rule.mode != .off, inMonitoredArea(a, zoneMatch: zm) else { return false }
        if areaPolygon != nil { return true }
        guard let ref = referencePoint, let d = AlertGeo.rangeDistance(a, from: ref, zoneMatch: zm) else { return false }
        return d <= rule.maxDistanceMiles + 0.01
    }

    public func priority(base: Int, for a: WeatherAlert) -> Int {
        let i = profile.interrupts
        if a.isEmergency && i.emergencyAlwaysTop { return 10 }
        var p = base
        if a.isPDS { p += i.pdsBoost }
        if a.thunderstormDamage == .destructive { p += i.destructiveBoost }
        if a.thunderstormDamage == .considerable || a.flashFloodDamage == .considerable { p += i.considerableBoost }
        if a.tornadoDetection == .observed || a.tornadoDetection == .radarConfirmed { p += i.observedTornadoBoost }
        return min(10, max(1, p))
    }

    var phraser: AlertPhraser { AlertPhraser(options: profile.phrasing, template: profile.template) }

    func context(_ a: WeatherAlert, now: Date, verb: AlertVerb, path: PathResult? = nil) -> AlertContext {
        AlertContext(reference: referencePoint, now: now, timeZone: timeZone, zoneMatch: zoneMatch(a), path: path, verb: verb,
                     heading: usingGPS ? heading : nil)
    }

    /// Spec 12 hook: the way you're driving (degrees true, nil when stopped), for "ahead and to your left".
    public private(set) var heading: Double?
    public func setHeading(_ h: Double?) { heading = h }

    func pathResult(_ a: WeatherAlert, now: Date) -> PathResult? {
        guard let m = a.motion, let ref = referencePoint else { return nil }
        return StormPath.evaluate(motion: m, point: ref, now: now, halfWidthMiles: profile.path.pathHalfWidthMiles)
    }

    func alertDetail(_ a: WeatherAlert) -> String {
        var parts: [String] = []
        if let h = a.headline { parts.append(h) }
        if let h = a.nwsHeadline { parts.append("...\(h)...") }
        parts.append(a.description)
        if let i = a.instruction, !i.isEmpty { parts.append(i) }
        if !a.areaDesc.isEmpty { parts.append("Areas: \(a.areaDesc)") }
        return parts.joined(separator: "\n\n")
    }

    func makeAlertAnnouncement(_ category: AnnouncementCategory, key: String, alert a: WeatherAlert, text: String, now: Date,
                               escalation: Bool = true, priorityOffset: Int = 0, title: String? = nil, toneOverride: ToneID? = nil,
                               modeOverride: AnnounceMode? = nil) -> Announcement {
        let rule = profile.rule(for: a.event)
        var mode = modeOverride ?? rule.mode
        var tone = toneOverride ?? rule.tone
        if !escalation {
            if mode == .toneThenSpeak { mode = .speak; tone = .none }
            if mode == .tone { tone = .blip }
        }
        let pr = priority(base: rule.priority + priorityOffset, for: a)
        let ctx = context(a, now: now, verb: .inEffect)
        return Announcement(
            date: now, category: category, title: title ?? phraser.title(a, ctx), spokenText: text, detailText: alertDetail(a),
            mode: mode, tone: tone, priority: pr,
            canInterrupt: escalation && (rule.canInterrupt || a.isEmergency || a.isPDS),
            notify: rule.notify && settings.general.postNotifications && mode != .off,
            link: a.webLink, eventKey: key, kind: a.event, point: a.geometry.flatMap(Geo.centroid))
    }

    /// The path estimate to include in a message (only when it's within your lead times), marking those lead times as said.
    func pathForMessage(key: String, _ a: WeatherAlert, now: Date) -> PathResult? {
        guard let path = pathResult(a, now: now), path.inPath, let eta = path.etaMinutes, profile.path.enabled,
              RiskIndex.score(a) >= profile.path.minimumRisk, eta <= Double(profile.path.leadTimesMinutes.max() ?? 30) else { return nil }
        let leads = profile.path.leadTimesMinutes
        tracker.update(key) { e in
            for t in leads where Double(t) >= eta { e.pathThresholdsFired.insert(t) }
        }
        return path
    }

    /// Full announcement of an alert (issuance / came into range / read on demand).
    func fullAnnouncement(key: String, _ a: WeatherAlert, verb: AlertVerb, now: Date, prefix: String? = nil,
                          category: AnnouncementCategory? = nil) -> Announcement {
        let ctx = context(a, now: now, verb: verb, path: pathForMessage(key: key, a, now: now))
        var text = phraser.compose(a, ctx)
        if let p = prefix { text = "\(p) \(text)" }
        return makeAlertAnnouncement(category ?? (verb == .updated ? .update : .warning), key: key, alert: a, text: text, now: now)
    }

    func filteredChanges(_ changes: [AlertChange]) -> [AlertChange] {
        let u = profile.updates
        return changes.filter { c in
            switch c {
            case .extended, .shortened: return u.extensions
            case .areaReduced(let pct): return u.areaReduced && pct >= u.areaReducedMinPercent
            case .areasRemoved: return u.areaReduced
            case .areaExpanded, .areasAdded: return u.areaExpanded
            default: return u.threatChanges
            }
        }
    }

    // MARK: Alerts

    /// Outlines bundled with the app by zone/county code ("NDZ027"), slightly simplified. Used until the exact outline
    /// is downloaded, so an alert isn't silent while api.weather.gov struggles.
    private var bundledOutline: (@Sendable (String) -> GeoShape?)?
    public func setBundledOutlines(_ lookup: @escaping @Sendable (String) -> GeoShape?) { bundledOutline = lookup }

    func attachZoneGeometry(_ alerts: inout [WeatherAlert]) async {
        var needed: [String] = []
        var bundled: [String: GeoShape] = [:]
        let ref = referencePoint
        for a in alerts where a.geometry == nil {
            for z in a.affectedZones where zoneCache[z] == nil && bundled[z] == nil && !needed.contains(z) {
                if let code = z.split(separator: "/").last, let s = bundledOutline?(String(code)) {
                    bundled[z] = s
                    // Exact outlines only matter near you; the rest would hold up the warnings and use data.
                    if let r = ref, (Geo.distance(from: r, to: s)?.miles ?? 0) > 30 { continue }
                }
                needed.append(z)
            }
        }
        if !needed.isEmpty {
            let batch = Array(needed.prefix(40))
            let client = self.client
            let fetched: [(String, GeoShape?)] = await withTaskGroup(of: (String, GeoShape?).self) { group in
                var results: [(String, GeoShape?)] = []
                var iterator = batch.makeIterator()
                for _ in 0..<min(5, batch.count) {
                    if let z = iterator.next() { group.addTask { (z, try? await client.zoneShape(z)) } }
                }
                while let r = await group.next() {
                    results.append(r)
                    if let z = iterator.next() { group.addTask { (z, try? await client.zoneShape(z)) } }
                }
                return results
            }
            for (z, s) in fetched { if let s = s { zoneCache[z] = s } }
        }
        for i in alerts.indices where alerts[i].geometry == nil {
            let polys = alerts[i].affectedZones.compactMap { zoneCache[$0] ?? bundled[$0] }.flatMap { $0.polygons }
            if !polys.isEmpty {
                alerts[i].geometry = GeoShape(polygons: polys)
                alerts[i].geometryFromZones = true
            }
        }
    }

    /// Download alerts and turn changes into announcements.
    public func pollAlerts(now: Date = Date()) async -> [Announcement] {
        await refreshPointInfoIfNeeded()
        var alerts: [WeatherAlert]
        do {
            alerts = try await client.activeAlerts(states: alertStates())
            markOK("NWS alerts", count: alerts.count)
            alertProblem = nil
            alertRetryProblem = nil
            alertSource = .nws
        } catch {
            markError("NWS alerts", error)
            let problem = AlertDownloadProblem(error)
            alertProblem = problem
            alertRetryProblem = problem
            // While api.weather.gov fails (and the internet works), warnings come from the backup source.
            guard problem != .noInternet else { return [] }
            guard let backup = await pollBackupAlerts(now: now) else {
                // Neither server could be reached: on a hotspot with no cell signal requests just time out.
                if problem == .serverNotAnswering, backupUnreachable { alertProblem = .noInternet }
                return []
            }
            alerts = backup
        }
        alerts = AlertSegments.resolve(alerts, now: now)
        alerts = alerts.filter { let r = profile.rule(for: $0.event); return r.enabled && r.mode != .off }
        await attachZoneGeometry(&alerts)
        return process(alerts: alerts, now: now)
    }

    /// Where alerts are coming from right now.
    public enum AlertSource: String, Sendable {
        case nws
        /// The Iowa Environmental Mesonet's current warnings (api.weather.gov isn't answering).
        case backup
    }

    /// Where the alerts in use came from (Settings › Source status).
    public private(set) var alertSource: AlertSource = .nws
    /// Why the last NWS alert download failed (nil when it worked).
    public private(set) var alertProblem: AlertDownloadProblem?
    /// What api.weather.gov itself did, which decides how soon to try again. Differs from `alertProblem` when neither
    /// server answers: that's shown as "no internet", but is still worth the quick retries.
    public private(set) var alertRetryProblem: AlertDownloadProblem?
    var lastBackupPoll: Date?
    var lastBackupAlerts: [WeatherAlert]?
    /// The backup server couldn't be reached either (no answer at all, not an error page).
    var backupUnreachable = false

    /// The status name of the backup source.
    public static let backupStatusName = "Backup alerts (Iowa Environmental Mesonet)"

    /// The backup source's warnings, plus every other alert the radio was tracking (watches, advisories... the
    /// backup doesn't carry them, and they shouldn't be called "ended"). Downloaded at most once per normal alert
    /// interval, so the quick retries after a server error don't hit it. Nil when there's nothing to use.
    func pollBackupAlerts(now: Date) async -> [WeatherAlert]? {
        var warnings = lastBackupAlerts
        let every = Double(max(30, settings.general.alertPollSeconds)) - 1
        if lastBackupPoll.map({ now.timeIntervalSince($0) >= every }) ?? true {
            lastBackupPoll = now
            do {
                let list = try await client.backupWarnings(now: now)
                let states = alertStates().map(Set.init)
                warnings = list.filter { a in
                    guard let states else { return true }
                    let alertStates = Set(CountyDirectory.counties(for: a).map(\.state))
                    return alertStates.isEmpty || !alertStates.isDisjoint(with: states)
                }
                lastBackupAlerts = warnings
                backupUnreachable = false
                markOK(Self.backupStatusName, count: warnings?.count ?? 0)
            } catch {
                markError(Self.backupStatusName, error)
                lastBackupAlerts = nil
                backupUnreachable = [.noInternet, .serverNotAnswering].contains(AlertDownloadProblem(error))
                alertSource = .nws
                return nil
            }
        }
        guard let warnings else { return nil }
        alertSource = .backup
        return Self.mergeBackup(warnings, tracked: tracker.initialized ? tracker.activeEvents.flatMap(\.activeMessages) : [], now: now)
    }

    /// Storm-based warnings the backup source lists (so one missing from it has really ended).
    static let backupCovers: Set<String> = ["TO.W", "SV.W", "FF.W", "SQ.W", "EW.W", "MA.W", "DS.W"]

    /// Backup warnings, plus tracked alerts the backup doesn't cover and that haven't run out.
    public static func mergeBackup(_ backup: [WeatherAlert], tracked: [WeatherAlert], now: Date) -> [WeatherAlert] {
        let keys = Set(backup.map(\.eventKey))
        var out = backup
        for a in tracked where !keys.contains(a.eventKey) {
            if let v = a.primaryVTEC, backupCovers.contains("\(v.phenomena).\(v.significance)") { continue }
            if let end = a.endTime, end <= now { continue }
            out.append(a)
        }
        return out
    }

    /// Processing step separated from networking (used by tests and the simulator).
    public func process(alerts: [WeatherAlert], now: Date) -> [Announcement] {
        updateFocus()
        let life = tracker.ingest(alerts, now: now)
        var out = handle(life, now: now)
        out += evaluateLocation(now: now)
        if needsStartupSummary {
            needsStartupSummary = false
            if profile.startupSummary { out.insert(nearbySummary(now: now, startup: true), at: 0) }
        }
        return out
    }

    func handle(_ life: [AlertLifecycle], now: Date) -> [Announcement] {
        var out: [Announcement] = []
        let u = profile.updates
        for l in life {
            guard let e = tracker.event(l.key) else { continue }
            let a = e.current
            let rule = profile.rule(for: a.event)
            let zm = zoneMatch(a)
            let inRange = isInRange(a, zoneMatch: zm)
            let inside = referencePoint.map { AlertGeo.isInside(a, $0, zoneMatch: zm) } ?? false
            let wasAnnounced = e.announced
            switch l {
            case .initial:
                tracker.update(l.key) { $0.inRange = inRange; $0.userInside = inside; $0.announced = inRange }
            case .issued:
                tracker.update(l.key) { $0.inRange = inRange; $0.userInside = inside; $0.announced = inRange }
                if inRange {
                    out.append(fullAnnouncement(key: l.key, a, verb: e.seenAsNew ? .issued : .inEffect, now: now))
                }
            case .updated(_, _, let changes):
                tracker.update(l.key) { $0.inRange = inRange; $0.userInside = inside }
                if wasAnnounced {
                    guard rule.announceUpdates else { break }
                    let relevant = filteredChanges(changes)
                    let escalated = relevant.contains { $0.isEscalation }
                    if relevant.contains(where: { $0.isMajorEscalation }) {
                        if u.fullMessageOnUpgrade || relevant.contains(.becameEmergency) {
                            // What changed first, then the whole warning as it stands now.
                            let lead = phraser.updateLead(a, changes: relevant, context(a, now: now, verb: .updated))
                            out.append(fullAnnouncement(key: l.key, a, verb: .inEffect, now: now, prefix: lead, category: .update))
                        } else {
                            let ctx = context(a, now: now, verb: .updated, path: pathForMessage(key: l.key, a, now: now))
                            out.append(makeAlertAnnouncement(.update, key: l.key, alert: a, text: phraser.escalationText(a, changes: relevant, ctx), now: now))
                        }
                    } else if !relevant.isEmpty || u.routineUpdates {
                        let ctx = context(a, now: now, verb: .updated)
                        out.append(makeAlertAnnouncement(.update, key: l.key, alert: a, text: phraser.updateText(a, changes: relevant, ctx),
                                                         now: now, escalation: escalated, priorityOffset: escalated ? 0 : -1))
                    }
                } else if inRange && u.cameIntoRange {
                    tracker.update(l.key) { $0.announced = true }
                    out.append(fullAnnouncement(key: l.key, a, verb: .inEffect, now: now))
                }
            case .partiallyCancelled(_, let cancel, _, let changes):
                tracker.update(l.key) { $0.inRange = inRange; $0.userInside = inside }
                if wasAnnounced && !inside && zoneMatch(cancel) {
                    // Your county was the part that's cancelled: say that, not that "part of it" was.
                    tracker.update(l.key) { $0.announced = false }
                    if rule.announceEnding && u.cancellations {
                        let ctx = context(cancel, now: now, verb: .updated)
                        out.append(makeAlertAnnouncement(.update, key: l.key, alert: cancel,
                                                         text: phraser.cancelText(cancel, cancel: cancel, includeReason: u.cancelReason, ctx),
                                                         now: now, escalation: false, priorityOffset: -2))
                    }
                } else if wasAnnounced && rule.announceEnding && u.cancellations {
                    let ctx = context(a, now: now, verb: .updated)
                    out.append(makeAlertAnnouncement(.update, key: l.key, alert: a,
                                                     text: phraser.partialCancelText(a, cancel: cancel, changes: filteredChanges(changes), ctx),
                                                     now: now, escalation: false, priorityOffset: -2))
                }
            case .cancelled(_, let msg):
                if wasAnnounced && rule.announceEnding && u.cancellations {
                    let ctx = context(a, now: now, verb: .updated)
                    out.append(makeAlertAnnouncement(.update, key: l.key, alert: a,
                                                     text: phraser.cancelText(a, cancel: msg, includeReason: u.cancelReason, ctx),
                                                     now: now, escalation: false, priorityOffset: -2))
                }
            case .expired(_, let msg):
                if wasAnnounced && rule.announceEnding && u.expirations {
                    let ctx = context(a, now: now, verb: .updated)
                    out.append(makeAlertAnnouncement(.update, key: l.key, alert: a, text: phraser.expiredText(a, message: msg, ctx),
                                                     now: now, escalation: false, priorityOffset: -2))
                }
            case .ended:
                if wasAnnounced && rule.announceEnding && (u.cancellations || u.expirations) {
                    let ctx = context(a, now: now, verb: .updated)
                    out.append(makeAlertAnnouncement(.update, key: l.key, alert: a, text: phraser.endedText(a, ctx),
                                                     now: now, escalation: false, priorityOffset: -2))
                }
            case .upgraded(_, let toEvent):
                if wasAnnounced && rule.announceUpdates {
                    let ctx = context(a, now: now, verb: .updated)
                    out.append(makeAlertAnnouncement(.update, key: l.key, alert: a, text: phraser.upgradedText(a, toEvent: toEvent, ctx),
                                                     now: now, escalation: false, priorityOffset: -1))
                }
            case .partiallyUpgraded(_, let msg, let previous, let toEvent):
                // Only your counties' upgrade matters to you. You haven't "left" the old one, so that isn't said.
                let mine = zoneMatch(msg) || (e.userInside && !inside)
                guard mine, !inside else { break }
                tracker.update(l.key) { $0.inRange = inRange; $0.userInside = false; $0.announced = false }
                if wasAnnounced && rule.announceUpdates {
                    let coversYou = zoneMatch(msg) || (referencePoint.map { AlertGeo.isInside(msg, $0, zoneMatch: false) } ?? false)
                    // The upgrade message can list other counties than yours: then talk about the alert you were under,
                    // and the warning that covers you now.
                    let subject = coversYou ? msg : previous
                    let to = coversYou ? toEvent : replacementHere(for: l.key, old: previous.event)
                    let ctx = context(subject, now: now, verb: .updated)
                    let text = to.map { phraser.upgradedText(subject, toEvent: $0, ctx) } ?? phraser.endedText(subject, ctx)
                    out.append(makeAlertAnnouncement(.update, key: l.key, alert: subject, text: text,
                                                     now: now, escalation: false, priorityOffset: -1))
                }
            }
        }
        return out
    }

    /// The warning now covering you in place of an older alert, if there is one.
    private func replacementHere(for key: String, old: String) -> String? {
        guard let ref = referencePoint else { return nil }
        return tracker.activeEvents.filter { e in
            let a = e.current
            return e.key != key && a.event != old && a.primaryVTEC?.significance == "W"
                && a.primaryVTEC?.office == tracker.event(key)?.latest.primaryVTEC?.office
                && !["TO", "SV", "FF", "SQ"].contains(a.primaryVTEC?.phenomena ?? "")
                && AlertGeo.isInside(a, ref, zoneMatch: zoneMatch(a))
        }.max { $0.firstSeen < $1.firstSeen }?.latest.event
    }

    /// Range, inside/outside and path checks for every active alert against the current reference point.
    func evaluateLocation(now: Date) -> [Announcement] {
        guard let ref = referencePoint else { return [] }
        var out: [Announcement] = []
        let u = profile.updates
        let ps = profile.path
        for e in liveEvents(now: now) {
            let a = e.current
            let rule = profile.rule(for: a.event)
            guard rule.enabled, rule.mode != .off else { continue }
            let zm = zoneMatch(a)
            let inRange = isInRange(a, zoneMatch: zm)
            let inside = AlertGeo.isInside(a, ref, zoneMatch: zm)
            var announced = e.announced
            var enteredNow = false

            if usingGPS && inside != e.userInside {
                if inside && u.enteredWarning {
                    let ctx = context(a, now: now, verb: .inEffect)
                    out.append(makeAlertAnnouncement(.location, key: e.key, alert: a, text: phraser.enteredText(a, details: u.enteredWarningDetails, ctx),
                                                     now: now, title: "Entered \(a.event)"))
                    announced = true
                    enteredNow = true
                } else if !inside && u.leftWarning && announced {
                    let ctx = context(a, now: now, verb: .inEffect)
                    out.append(makeAlertAnnouncement(.location, key: e.key, alert: a, text: phraser.leftText(a, ctx), now: now,
                                                     escalation: false, priorityOffset: -2, title: "Left \(a.event)"))
                }
            }
            if inRange != e.inRange {
                if inRange && !announced && !enteredNow && u.cameIntoRange {
                    out.append(fullAnnouncement(key: e.key, a, verb: .inEffect, now: now))
                    announced = true
                } else if !inRange && announced && u.wentOutOfRange && !inside {
                    let ctx = context(a, now: now, verb: .inEffect)
                    let text = Spoken.joinSentences(["\(Spoken.capitalizeFirst(phraser.reference(a, ctx))) is now out of range"])
                    out.append(makeAlertAnnouncement(.update, key: e.key, alert: a, text: text, now: now, escalation: false, priorityOffset: -3))
                }
            }

            var fired = tracker.event(e.key)?.pathThresholdsFired ?? e.pathThresholdsFired
            var lastETA: Double? = nil
            if ps.enabled, ps.mode != .off, a.motion != nil, RiskIndex.score(a) >= ps.minimumRisk, inMonitoredArea(a, zoneMatch: zm),
               let pr = pathResult(a, now: now), pr.inPath, let eta = pr.etaMinutes, !ps.onlyInsideWarning || inside {
                lastETA = eta
                let newly = ps.leadTimesMinutes.filter { Double($0) >= eta && !fired.contains($0) }
                if !newly.isEmpty {
                    for t in ps.leadTimesMinutes where Double(t) >= eta { fired.insert(t) }
                    let ctx = context(a, now: now, verb: .inEffect, path: pr)
                    var ann = makeAlertAnnouncement(.path, key: e.key, alert: a, text: phraser.pathText(a, path: pr, ctx), now: now,
                                                    title: "In path: \(a.event) · ~\(Int(eta.rounded())) min", toneOverride: ps.tone, modeOverride: ps.mode)
                    ann.priority = max(ann.priority, priority(base: ps.priority, for: a))
                    out.append(ann)
                }
            }
            tracker.update(e.key) {
                $0.inRange = inRange
                $0.userInside = inside
                $0.announced = announced
                $0.pathThresholdsFired = fired
                $0.lastPathETA = lastETA
            }
        }
        return out
    }

    // MARK: Lists for the UI

    public func activeAlertInfos(now: Date = Date()) -> [ActiveAlertInfo] {
        let ref = referencePoint
        return liveEvents(now: now).map { e in
            let a = e.current
            let zm = zoneMatch(a)
            let ctx = context(a, now: now, verb: .inEffect)
            let pos = ref.flatMap { AlertGeo.position(of: a, from: $0, measure: .nearestEdge, now: now, zoneMatch: zm) }
            let pr = pathResult(a, now: now)
            return ActiveAlertInfo(id: e.key, alert: a, title: phraser.title(a, ctx), distanceMiles: pos?.miles, bearing: pos?.bearing,
                                   inside: pos?.inside ?? false, inRange: isInRange(a, zoneMatch: zm), risk: RiskIndex.score(a),
                                   path: (pr?.inPath ?? false) ? pr : nil, priority: priority(base: profile.rule(for: a.event).priority, for: a))
        }.sorted { ($0.priority, -($0.distanceMiles ?? 9999)) > ($1.priority, -($1.distanceMiles ?? 9999)) }
    }

    /// "There are 2 alerts in range..." followed by each one.
    public func nearbySummary(now: Date = Date(), startup: Bool = false) -> Announcement {
        let infos = activeAlertInfos(now: now).filter { $0.inRange }
        var parts: [String] = []
        if startup { parts.append("Storm Radio is monitoring, profile \(profile.name)") }
        if infos.isEmpty {
            parts.append(referencePoint == nil ? "Waiting for a location" : "No active alerts in range")
        } else {
            let counts = Dictionary(grouping: infos, by: { $0.alert.event }).map { (k, v) in "\(v.count) \(k.lowercased())\(v.count > 1 ? "s" : "")" }
            parts.append("Active in range: \(Spoken.list(counts.sorted()))")
            for info in infos.prefix(6) {
                let ctx = context(info.alert, now: now, verb: .inEffect, path: info.path)
                parts.append(phraser.compose(info.alert, ctx))
            }
            if infos.count > 6 { parts.append("And \(infos.count - 6) more") }
        }
        let text = parts.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
        return Announcement(date: now, category: .summary, title: startup ? "Monitoring started · \(profile.name)" : "Nearby alerts summary",
                            spokenText: text, detailText: text, mode: .speak, priority: 5, notify: false)
    }

    // MARK: Storm reports

    func reportInArea(_ r: StormReport) -> Bool {
        if let area = areaPolygon { return Geo.contains(area, r.point) }
        guard let ref = referencePoint else { return false }
        return Geo.distanceMiles(ref, r.point) <= min(profile.location.radiusMiles, profile.reports.maxDistanceMiles)
    }

    public func pollReports(now: Date = Date()) async -> [Announcement] {
        let rs = profile.reports
        guard rs.enabled else { return [] }
        await refreshPointInfoIfNeeded()
        var all: [StormReport] = []
        if rs.sourceEnabled(.nwsLSR) {
            do {
                let states = pointInfo?.state.map { StateNeighbors.withNeighbors([$0]) }
                let r = try await client.localStormReports(hours: max(2, rs.maxAgeMinutes / 60 + 1), states: settings.general.limitToNearbyStates ? states : nil)
                all += r
                markOK("NWS storm reports", count: r.count)
            } catch { markError("NWS storm reports", error) }
        }
        if rs.sourceEnabled(.spotterNetwork) {
            do {
                let r = try await client.spotterNetworkReports()
                all += r
                markOK("SpotterNetwork", count: r.count)
            } catch { markError("SpotterNetwork", error) }
        }
        if rs.sourceEnabled(.mping) && !settings.general.mpingAPIKey.isEmpty {
            do {
                let r = try await client.mpingReports(since: now.addingTimeInterval(-Double(max(rs.maxAgeMinutes, 60)) * 60))
                all += r
                markOK("mPING", count: r.count)
            } catch { markError("mPING", error) }
        }
        return process(reports: all, now: now)
    }

    public func process(reports all: [StormReport], now: Date) -> [Announcement] {
        let rs = profile.reports
        for r in all { reports[r.id] = r }
        reports = reports.filter { now.timeIntervalSince($0.value.eventTime) < 6 * 3600 }
        let fresh = all.filter { !seenReports.contains($0.id) }
        for r in fresh { seenReports.insert(r.id) }
        guard reportsInitialized else { reportsInitialized = true; return [] }

        let phr = ReportPhraser(settings: rs, phrasing: profile.phrasing)
        var out: [Announcement] = []
        for r in fresh.sorted(by: { $0.eventTime < $1.eventTime }) {
            let rule = rs.rule(for: r.category)
            guard rule.enabled, rule.mode != .off else { continue }
            if rule.minMagnitude > 0, r.category == .hail || r.category == .windGust {
                guard let m = r.magnitude, m >= rule.minMagnitude else { continue }
            }
            guard now.timeIntervalSince(r.eventTime) <= Double(rs.maxAgeMinutes) * 60, reportInArea(r) else { continue }
            let dup = announcedReports.contains { o in
                o.category == r.category && o.source != r.source && Geo.distanceMiles(o.point, r.point) < 3 && abs(o.eventTime.timeIntervalSince(r.eventTime)) < 900
            }
            if dup { continue }
            announcedReports.append(r)
            out.append(Announcement(
                date: now, category: .report, title: phr.title(r, from: referencePoint),
                spokenText: phr.compose(r, from: referencePoint, now: now, timeZone: timeZone),
                detailText: reportDetail(r), mode: rule.mode, tone: rule.tone, priority: rule.priority, canInterrupt: false,
                notify: settings.general.postNotifications && rule.mode != .off, link: r.webLink, kind: r.category.rawValue, point: r.point))
        }
        announcedReports = announcedReports.filter { now.timeIntervalSince($0.eventTime) < 3600 }
        if out.count > 6 {
            let extra = out.count - 5
            out = Array(out.sorted { $0.priority > $1.priority }.prefix(5))
            out.append(Announcement(date: now, category: .report, title: "+\(extra) more reports", spokenText: "And \(extra) more storm reports.",
                                    mode: .speak, priority: 3, notify: false))
        }
        return out
    }

    func reportDetail(_ r: StormReport) -> String {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        f.timeZone = timeZone
        var lines = ["\(r.source.label): \(r.typeText)"]
        if let m = r.magnitude { lines.append("Magnitude: \(m) \(r.unit ?? "")\(r.measured == true ? " (measured)" : r.measured == false ? " (estimated)" : "")") }
        if let p = r.place { lines.append("Location: \(p)\(r.county.map { ", \($0) County" } ?? "")\(r.state.map { ", \($0)" } ?? "")") }
        if let who = r.reporter { lines.append("Reported by: \(who)") }
        lines.append("Happened: \(f.string(from: r.eventTime))")
        if let rel = r.releasedTime { lines.append("Released: \(f.string(from: rel))\(r.delayMinutes.map { $0 >= 5 ? " (\($0) min later)" : "" } ?? "")") }
        if let rem = r.remark, !rem.isEmpty { lines.append("Remarks: \(rem)") }
        return lines.joined(separator: "\n")
    }

    public func recentReports(now: Date = Date(), minutes: Int = 60) -> [StormReport] {
        reports.values.filter { now.timeIntervalSince($0.eventTime) <= Double(minutes) * 60 && reportInArea($0) }
            .sorted { $0.eventTime > $1.eventTime }
    }

    public func reportsSummary(now: Date = Date()) -> Announcement {
        let rs = recentReports(now: now, minutes: profile.reports.maxAgeMinutes)
        let phr = ReportPhraser(settings: profile.reports, phrasing: profile.phrasing)
        var text: String
        if rs.isEmpty { text = "No storm reports in range in the last \(Spoken.duration(minutes: profile.reports.maxAgeMinutes))." }
        else {
            text = "\(Spoken.plural(rs.count, "storm report")) in range in the last \(Spoken.duration(minutes: profile.reports.maxAgeMinutes)). "
            text += rs.prefix(5).map { phr.compose($0, from: referencePoint, now: now, timeZone: timeZone) }.joined(separator: " ")
        }
        return Announcement(date: now, category: .summary, title: "Storm reports summary", spokenText: text, detailText: text, priority: 4, notify: false)
    }

    // MARK: SPC products

    public func pollSPC(now: Date = Date()) async -> [Announcement] {
        var out: [Announcement] = []
        let spc = profile.spc
        let ref = referencePoint

        // Mesoscale discussions
        do {
            let refs = try await client.products(type: "SWO", location: "MCD")
            for pr in refs.prefix(8) where !seenProducts.contains(pr.id) && now.timeIntervalSince(pr.issued) < 8 * 3600 {
                let text = try await client.productText(id: pr.id)
                seenProducts.insert(pr.id)
                guard let md = MesoscaleDiscussion.parse(text, id: pr.id, issued: pr.issued) else { continue }
                mds.append(md)
                guard initializedFeeds.contains("MCD"), spc.mdEnabled, spc.mdMode != .off, now.timeIntervalSince(pr.issued) < 3600 else { continue }
                var near = spc.mdNationwide
                if !near, let r = ref, let s = md.shape, let d = Geo.distance(from: r, to: s) { near = d.miles <= spc.mdMaxDistanceMiles }
                guard near else { continue }
                out.append(Announcement(date: now, category: .md, title: "MD \(md.number): \(md.areasAffected)",
                                        spokenText: md.announcement(from: ref, compass: profile.phrasing.compass, readSummary: spc.mdReadSummary),
                                        detailText: md.rawText, mode: spc.mdMode, tone: spc.mdTone, priority: spc.mdPriority,
                                        notify: settings.general.postNotifications, link: md.link, kind: "MD",
                                        point: md.shape.flatMap(Geo.centroid)))
            }
            mds = Array(mds.sorted { $0.issued > $1.issued }.prefix(20))
            initializedFeeds.insert("MCD")
            markOK("SPC mesoscale discussions", count: mds.count)
        } catch { markError("SPC mesoscale discussions", error) }

        // Watches (SPC SEL products)
        do {
            let refs = try await client.products(type: "SEL")
            for pr in refs.prefix(6) where !seenProducts.contains(pr.id) && now.timeIntervalSince(pr.issued) < 12 * 3600 {
                let text = try await client.productText(id: pr.id)
                seenProducts.insert(pr.id)
                guard let w = SPCWatch.parse(text, id: pr.id, issued: pr.issued) else { continue }
                watches.append(w)
                guard initializedFeeds.contains("SEL"), spc.watchEnabled, spc.watchMode != .off, now.timeIntervalSince(pr.issued) < 3600 else { continue }
                out.append(Announcement(date: now, category: .watch, title: "\(w.isPDS ? "PDS " : "")\(w.type) \(w.number)",
                                        spokenText: w.announcement(readThreats: spc.watchReadThreats, pdsStyle: profile.phrasing.pdsStyle), detailText: w.rawText,
                                        mode: spc.watchMode, tone: spc.watchTone, priority: min(10, spc.watchPriority + (w.isPDS ? 2 : 0)),
                                        canInterrupt: w.isPDS, notify: settings.general.postNotifications, link: w.link, kind: w.type))
            }
            watches = Array(watches.sorted { $0.issued > $1.issued }.prefix(20))
            initializedFeeds.insert("SEL")
            markOK("SPC watches", count: watches.count)
        } catch { markError("SPC watches", error) }

        // Convective outlooks
        let days = Set(spc.outlookDays + [1]).sorted()
        for day in days where (1...3).contains(day) {
            let feed = "DY\(day)"
            do {
                let refs = try await client.products(type: "SWO", location: feed)
                guard let newest = refs.first else { continue }
                if outlooks[day]?.id != newest.id {
                    let text = try await client.productText(id: newest.id)
                    var o = OutlookSummary.parse(text, day: day, id: newest.id, issued: newest.issued)
                    var layers: [String: OutlookLayer] = [:]
                    for kind in day == 3 ? ["cat", "prob"] : ["cat", "torn", "wind", "hail"] {
                        if let l = try? await client.outlookLayer(day: day, kind: kind) { layers[kind] = l }
                    }
                    outlookLayers[day] = layers
                    if let catMax = layers["cat"]?.maxCategory, catMax > o.maxCategory { o.maxCategory = catMax }
                    fillMyRisk(&o)
                    outlooks[day] = o
                    if initializedFeeds.contains(feed), spc.outlookEnabled, spc.outlookDays.contains(day), spc.outlookMode != .off,
                       o.maxCategory >= spc.outlookMinimumRisk, now.timeIntervalSince(newest.issued) < 3600 {
                        out.append(Announcement(date: now, category: .outlook, title: "SPC Day \(day) outlook · \(o.maxCategory.label)",
                                                spokenText: o.announcement(sayMyRisk: spc.outlookSayMyRisk, readSummary: spc.outlookReadSummary),
                                                detailText: o.rawText, mode: spc.outlookMode, tone: spc.outlookTone, priority: spc.outlookPriority,
                                                notify: settings.general.postNotifications, link: o.link, kind: "Outlook"))
                    }
                }
                initializedFeeds.insert(feed)
                markOK("SPC outlooks", count: outlooks.count)
            } catch { markError("SPC outlooks", error) }
        }
        return out
    }

    func fillMyRisk(_ o: inout OutlookSummary) {
        guard let ref = referencePoint, let layers = outlookLayers[o.day] else { return }
        o.myCategory = layers["cat"]?.category(at: ref)
        if o.day == 3 {
            o.mySevere = layers["prob"]?.probability(at: ref)
        } else {
            o.myTornado = layers["torn"]?.probability(at: ref)
            o.myWind = layers["wind"]?.probability(at: ref)
            o.myHail = layers["hail"]?.probability(at: ref)
        }
    }

    public func outlookAnnouncement(day: Int, now: Date = Date()) -> Announcement {
        guard var o = outlooks[day] else {
            return Announcement(date: now, category: .summary, title: "Day \(day) outlook", spokenText: "The day \(day) outlook has not been downloaded yet.", priority: 3, notify: false)
        }
        fillMyRisk(&o)
        return Announcement(date: now, category: .summary, title: "SPC Day \(day) outlook · \(o.maxCategory.label)",
                            spokenText: o.announcement(sayMyRisk: true, readSummary: true), detailText: o.rawText,
                            priority: 3, notify: false, link: o.link, kind: "Outlook")
    }

    /// Reads the most recent mesoscale discussion (the nearest recent one if `nearest`).
    public func mdAnnouncement(now: Date = Date(), nearest: Bool = false) -> Announcement {
        let recent = mds.filter { now.timeIntervalSince($0.issued) < 4 * 3600 }
        var pick = recent.first
        if nearest, let ref = referencePoint {
            pick = recent.min { a, b in
                let da = a.shape.flatMap { Geo.distance(from: ref, to: $0)?.miles } ?? .infinity
                let db = b.shape.flatMap { Geo.distance(from: ref, to: $0)?.miles } ?? .infinity
                return da < db
            }
        }
        guard let md = pick else {
            return Announcement(date: now, category: .summary, title: "Mesoscale discussions", spokenText: "No mesoscale discussions in the last 4 hours.", priority: 3, notify: false)
        }
        return Announcement(date: now, category: .summary, title: "MD \(md.number): \(md.areasAffected)",
                            spokenText: md.announcement(from: referencePoint, compass: profile.phrasing.compass, readSummary: true),
                            detailText: md.rawText, priority: 3, notify: false, link: md.link, kind: "MD")
    }

    public func watchAnnouncement(now: Date = Date()) -> Announcement {
        let recent = watches.filter { now.timeIntervalSince($0.issued) < 8 * 3600 }
        guard !recent.isEmpty else {
            return Announcement(date: now, category: .summary, title: "SPC watches", spokenText: "No new watches from S P C in the last 8 hours.", priority: 3, notify: false)
        }
        let text = recent.prefix(4).map { $0.announcement(readThreats: true, pdsStyle: profile.phrasing.pdsStyle) }.joined(separator: " ")
        return Announcement(date: now, category: .summary, title: "Recent SPC watches", spokenText: text, detailText: recent.map { $0.rawText }.joined(separator: "\n\n"), priority: 3, notify: false)
    }

    // MARK: Area forecast discussions

    var afdOffices: [String] {
        var out: [String] = []
        if profile.afd.includeLocalOffice, let cwa = pointInfo?.cwa, !cwa.isEmpty { out.append(cwa) }
        for o in profile.afd.extraOffices.map({ $0.uppercased().trimmingCharacters(in: .whitespaces) }) where !o.isEmpty && !out.contains(o) { out.append(o) }
        return out
    }

    public static func officeName(from text: String) -> String? {
        for line in text.split(separator: "\n").prefix(12) where line.hasPrefix("National Weather Service ") {
            var name = line.dropFirst("National Weather Service ".count).trimmingCharacters(in: .whitespaces)
            // Drop trailing state codes: "Tulsa OK" -> "Tulsa", "Quad Cities IA IL" -> "Quad Cities".
            while name.count > 3, name.dropLast(2).hasSuffix(" "), name.suffix(2).allSatisfy(\.isUppercase) { name = String(name.dropLast(3)) }
            return name
        }
        return nil
    }

    /// Downloads new area forecast discussions and hazardous weather outlooks from the offices you follow.
    public func pollAFD(now: Date = Date()) async -> [Announcement] {
        var out: [Announcement] = []
        if profile.afd.enabled { out += await pollDiscussions(now: now) }
        if profile.hwo.enabled { out += await pollHWO(now: now) }
        return out
    }

    func pollDiscussions(now: Date) async -> [Announcement] {
        let s = profile.afd
        await refreshPointInfoIfNeeded()
        var out: [Announcement] = []
        for office in afdOffices {
            do {
                let refs = try await client.products(type: "AFD", location: office)
                guard let newest = refs.first else { continue }
                if afds[office]?.id != newest.id {
                    let text = try await client.productText(id: newest.id)
                    let afd = AreaForecastDiscussion.parse(text, office: office, id: newest.id, issued: newest.issued)
                    afds[office] = afd
                    let feed = "AFD-\(office)"
                    if initializedFeeds.contains(feed), s.mode != .off, now.timeIntervalSince(newest.issued) < 3600 {
                        let name = Self.officeName(from: text) ?? office
                        var spoken = "New area forecast discussion from the National Weather Service in \(name)."
                        if !s.readSectionsOnIssue.isEmpty { spoken = afd.spoken(sections: s.readSectionsOnIssue, officeName: name) }
                        out.append(Announcement(date: now, category: .afd, title: "AFD · \(name)", spokenText: spoken, detailText: text,
                                                mode: s.mode, tone: s.tone, priority: s.priority, notify: settings.general.postNotifications,
                                                link: afd.link, kind: "AFD"))
                    }
                    initializedFeeds.insert(feed)
                } else {
                    initializedFeeds.insert("AFD-\(office)")
                }
                markOK("Forecast discussions", count: afds.count)
            } catch { markError("Forecast discussions", error) }
        }
        return out
    }

    // MARK: Hazardous weather outlook

    /// Your office first, then the other offices you follow for AFDs.
    var hwoOffices: [String] {
        var out: [String] = []
        if let cwa = pointInfo?.cwa, !cwa.isEmpty { out.append(cwa) }
        for o in profile.afd.extraOffices.map({ $0.uppercased().trimmingCharacters(in: .whitespaces) }) where !o.isEmpty && !out.contains(o) { out.append(o) }
        return out
    }

    func pollHWO(now: Date) async -> [Announcement] {
        await refreshPointInfoIfNeeded()
        var out: [Announcement] = []
        for office in hwoOffices {
            let feed = "HWO-\(office)"
            do {
                // Not every office issues a text outlook; an empty list is fine.
                guard let newest = try await client.products(type: "HWO", location: office).first else {
                    initializedFeeds.insert(feed)
                    continue
                }
                if hwos[office]?.id != newest.id {
                    let text = try await client.productText(id: newest.id)
                    let hwo = HazardousWeatherOutlook.parse(text, office: office, id: newest.id, issued: newest.issued)
                    hwos[office] = hwo
                    if initializedFeeds.contains(feed), now.timeIntervalSince(newest.issued) < 3600, let a = hwoIssued(hwo, now: now) {
                        out.append(a)
                    }
                }
                initializedFeeds.insert(feed)
                markOK("Hazardous weather outlooks", count: hwos.count)
            } catch { markError("Hazardous weather outlooks", error) }
        }
        return out
    }

    /// What to say when a new outlook comes out. Spotter activation is spoken even when routine outlooks are silent.
    func hwoIssued(_ hwo: HazardousWeatherOutlook, now: Date) -> Announcement? {
        let s = profile.hwo
        let codes = pointInfo?.ugcCodes ?? []
        let spotter = hwo.segment(for: codes)?.spotterActivation ?? false
        var mode = s.mode
        if spotter && s.speakSpotterActivation && !mode.speaks { mode = mode.playsTone ? .toneThenSpeak : .speak }
        guard mode != .off else { return nil }
        let name = Self.officeName(from: hwo.rawText) ?? hwo.office
        return Announcement(date: now, category: .afd, title: spotter ? "Spotters may be needed · NWS \(name)" : "Hazardous weather outlook · NWS \(name)",
                            spokenText: hwo.summary(for: codes, officeName: name), detailText: hwo.rawText, mode: mode, tone: s.tone,
                            priority: spotter ? max(s.priority, 4) : s.priority, notify: settings.general.postNotifications,
                            link: hwo.link, kind: "HWO")
    }

    /// For the "Weather outlook" button.
    public func hwoAnnouncement(now: Date = Date()) -> Announcement {
        guard let o = hwoOffices.first(where: { hwos[$0] != nil }), let hwo = hwos[o] else {
            let msg: String
            if !profile.hwo.enabled { msg = "Hazardous weather outlooks are turned off for this profile." }
            else if pointInfo == nil { msg = "No hazardous weather outlook yet. Storm Radio needs your location to find your N W S office." }
            else { msg = "Your N W S office hasn't issued a hazardous weather outlook recently. Not every office issues one." }
            return Announcement(date: now, category: .summary, title: "Hazardous weather outlook", spokenText: msg, priority: 2, notify: false)
        }
        let name = Self.officeName(from: hwo.rawText) ?? o
        return Announcement(date: now, category: .summary, title: "Hazardous weather outlook · \(name)",
                            spokenText: hwo.spoken(for: pointInfo?.ugcCodes ?? [], officeName: name), detailText: hwo.rawText,
                            priority: 2, notify: false, link: hwo.link, kind: "HWO")
    }

    // MARK: NWS office feed

    /// Your office first, then the offices covering the counties around you, plus extras, minus hidden ones.
    public var feedOffices: [String] {
        let s = settings.general.officeFeed
        var out: [String] = []
        if let cwa = pointInfo?.cwa, !cwa.isEmpty { out.append(cwa) }
        if let ref = referencePoint {
            for o in NWSOffices.covering(ref, miles: max(0, s.radiusMiles)) where !out.contains(o) { out.append(o) }
        }
        for raw in s.extraOffices {
            let o = NWSOffices.shortID(raw.uppercased().trimmingCharacters(in: .whitespaces))
            if NWSOffices.office(o) != nil && !out.contains(o) { out.append(o) }
        }
        let hidden = Set(s.hiddenOffices.map { NWSOffices.shortID($0.uppercased()) })
        return out.filter { !hidden.contains($0) }
    }

    /// Downloads the newest products from the offices around you. New damage surveys can be announced.
    /// `surveysOnly`: just public information statements (damage surveys), for checking in the background with little data.
    public func pollOfficeFeed(now: Date = Date(), surveysOnly: Bool = false) async -> [Announcement] {
        await refreshPointInfoIfNeeded()
        let offices = feedOffices
        guard !offices.isEmpty else { return [] }
        var kinds = surveysOnly ? Set<OfficeProductKind>() : Set(settings.general.officeFeed.enabledKinds)
        if profile.hwo.damageSurveyMode != .off { kinds.insert(.publicInfo) }
        let codes = OfficeProductKind.allCases.filter { kinds.contains($0) }.flatMap(\.codes)
        guard !codes.isEmpty else { return [] }
        do {
            let refs = try await client.productList(offices: offices.map(NWSOffices.icao), types: codes, limit: 60)
            var known: [String: OfficeProduct] = [:]
            for p in officeProducts { known[p.id] = p }
            let latestIDs = Set(refs.map(\.id))
            var merged: [OfficeProduct] = refs.map { r in
                known[r.id] ?? OfficeProduct(id: r.id, code: (r.code ?? "").uppercased(), name: r.name ?? r.code ?? "Product",
                                              office: NWSOffices.shortID(r.office ?? ""), issued: r.issued)
            }
            merged += officeProducts.filter { !latestIDs.contains($0.id) && now.timeIntervalSince($0.issued) < 3 * 86_400 }
            merged.sort { $0.issued > $1.issued }
            if merged.count > 200 { merged.removeLast(merged.count - 200) }
            // Text for the newest ones (the rest load when opened).
            var fetched = 0
            for i in merged.indices where merged[i].text == nil && fetched < 20 {
                fetched += 1
                if let t = try? await client.productText(id: merged[i].id) { merged[i].setText(t) }
            }
            var out: [Announcement] = []
            if officeFeedReady {
                for p in merged where known[p.id] == nil && now.timeIntervalSince(p.issued) < 6 * 3600 {
                    if let a = damageSurveyAnnouncement(p, now: now) { out.append(a) }
                }
            }
            officeProducts = merged
            officeFeedReady = true
            markOK("NWS office feed", count: merged.count)
            return out
        } catch {
            markError("NWS office feed", error)
            return []
        }
    }

    func damageSurveyAnnouncement(_ p: OfficeProduct, now: Date) -> Announcement? {
        let mode = profile.hwo.damageSurveyMode
        guard mode != .off, let survey = p.damageSurvey else { return nil }
        let name = p.officeName
        return Announcement(date: now, category: .afd, title: "Damage survey · NWS \(name): \(survey.shortSummary)",
                            spokenText: survey.spoken(officeName: name), detailText: p.text ?? "", mode: mode, tone: profile.hwo.tone,
                            priority: 3, notify: settings.general.postNotifications, link: p.webPage, kind: "PNS")
    }

    /// Loads one product's text (for products further down the feed).
    public func loadOfficeProduct(id: String) async -> OfficeProduct? {
        guard let i = officeProducts.firstIndex(where: { $0.id == id }) else { return nil }
        if officeProducts[i].text == nil, let t = try? await client.productText(id: id) { officeProducts[i].setText(t) }
        return officeProducts[i]
    }

    // MARK: Sunset

    /// "Sunset in 30 minutes, at 8:21 PM." once per day, when the profile asks for it.
    public func sunsetReminder(now: Date = Date()) -> Announcement? {
        let mins = profile.sunsetReminderMinutes
        guard mins > 0, let ref = referencePoint else { return nil }
        let tz = pointInfo?.timeZone.flatMap(TimeZone.init(identifier:)) ?? timeZone
        guard let sunset = SunTimes.nextSunset(after: now, at: ref, timeZone: tz) else { return nil }
        let left = sunset.timeIntervalSince(now)
        guard left <= Double(mins) * 60, left > 60 else { return nil }
        if let r = sunsetReminded, abs(r.timeIntervalSince(sunset)) < 6 * 3600 { return nil }
        sunsetReminded = sunset
        let text = SunTimes.reminderText(sunset: sunset, now: now, timeZone: tz)
        return Announcement(date: now, category: .system, title: "Sunset reminder", spokenText: text, detailText: text,
                            mode: .speak, priority: 3, notify: false, kind: "sunset")
    }

    public func afdAnnouncement(now: Date = Date()) -> Announcement {
        let office = afdOffices.first
        guard let o = office, let afd = afds[o] else {
            return Announcement(date: now, category: .summary, title: "Area forecast discussion", spokenText: "No forecast discussion downloaded yet.", priority: 2, notify: false)
        }
        let name = Self.officeName(from: afd.rawText) ?? o
        return Announcement(date: now, category: .summary, title: "AFD · \(name)",
                            spokenText: afd.spoken(sections: profile.afd.readSectionsOnDemand, officeName: name),
                            detailText: afd.rawText, priority: 2, notify: false, link: afd.link, kind: "AFD")
    }
}
