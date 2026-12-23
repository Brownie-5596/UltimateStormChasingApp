import Foundation

/// A meaningful difference between two versions of the same alert.
public enum AlertChange: Hashable, Sendable {
    case extended(to: Date)
    case shortened(to: Date)
    case hail(from: Double?, to: Double?, basis: ThreatBasis)
    case hailBasis(to: ThreatBasis)
    case wind(from: Int?, to: Int?, basis: ThreatBasis)
    case windBasis(to: ThreatBasis)
    case tornado(from: ThreatBasis, to: ThreatBasis)
    case damage(from: DamageTag, to: DamageTag)
    case becamePDS
    case becameEmergency
    case areaReduced(percent: Int)
    case areaExpanded(percent: Int)
    case areasAdded([String])
    case areasRemoved([String])

    /// Changes that make the situation more dangerous.
    public var isEscalation: Bool {
        switch self {
        case .hail(let f, let t, _): return (t ?? 0) > (f ?? 0)
        case .hailBasis(let b), .windBasis(let b): return b == .observed
        case .wind(let f, let t, _): return (t ?? 0) > (f ?? 0)
        case .tornado(let f, let t): return Self.tornadoRank(t) > Self.tornadoRank(f)
        case .damage(let f, let t): return t > f
        case .becamePDS, .becameEmergency: return true
        default: return false
        }
    }

    /// Changes big enough to re-read the whole warning: tornado more certain, damage tag raised, PDS, emergency,
    /// hail reaching golf ball size (1.75") or wind reaching 70 mph.
    public var isMajorEscalation: Bool {
        switch self {
        case .tornado(let f, let t): return Self.tornadoRank(t) > Self.tornadoRank(f)
        case .damage(let f, let t): return t > f
        case .becamePDS, .becameEmergency: return true
        case .hail(let f, let t, _): return (t ?? 0) >= 1.75 && (f ?? 0) < 1.75
        case .wind(let f, let t, _): return (t ?? 0) >= 70 && (f ?? 0) < 70
        default: return false
        }
    }

    /// Order in which changes are read: most important first.
    public var importance: Int {
        switch self {
        case .becameEmergency: return 100
        case .becamePDS: return 90
        case .tornado: return 80
        case .damage: return 70
        case .hailBasis, .windBasis: return 60
        case .hail, .wind: return 50
        case .extended, .shortened: return 30
        default: return 20
        }
    }

    public var isThreatChange: Bool {
        switch self {
        case .hail, .hailBasis, .wind, .windBasis, .tornado, .damage, .becamePDS, .becameEmergency: return true
        default: return false
        }
    }

    static func tornadoRank(_ b: ThreatBasis) -> Int {
        switch b {
        case .unknown: return 0
        case .possible: return 1
        case .radarIndicated, .radarAndGauge: return 2
        case .observed, .radarConfirmed: return 3
        }
    }
}

/// Everything we know about one event (all messages sharing a VTEC event key).
public struct TrackedEvent: Identifiable, Sendable {
    public var key: String
    public var id: String { key }
    /// The message that counts for you: the segment covering your county (else the closest one, else the newest).
    public var latest: WeatherAlert
    /// Active (non-ending) messages for this event from the latest poll; zone-based events can have several segments.
    public var activeMessages: [WeatherAlert]
    public var firstSeen: Date
    /// True when first seen as a NEW issuance (as opposed to already in progress).
    public var seenAsNew: Bool
    public var ended: Bool = false
    public var endedAt: Date?
    /// When the message that ended it was sent (nil when it just vanished from the feed).
    public var endedBy: Date?
    public var missingPolls: Int = 0

    // State maintained by the monitor
    public var announced: Bool = false
    public var inRange: Bool = false
    public var userInside: Bool = false
    public var pathThresholdsFired: Set<Int> = []
    public var lastPathETA: Double?

    /// Union of UGC codes across active segments.
    public var ugc: Set<String> { Set(activeMessages.flatMap { $0.ugc }).union(latest.ugc) }

    /// Merged view used for distance checks: polygon events use the newest polygon, zone events union all segments.
    public var current: WeatherAlert {
        var a = latest
        if !a.geometryFromZones, a.geometry != nil { return a }
        let shapes = activeMessages.compactMap { $0.geometry }.flatMap { $0.polygons }
        if !shapes.isEmpty {
            a.geometry = GeoShape(polygons: shapes)
            a.geometryFromZones = true
        }
        a.ugc = Array(ugc).sorted()
        if activeMessages.count > 1 {
            var names: [String] = []
            for n in activeMessages.flatMap({ $0.areaNames }) where !names.contains(n) { names.append(n) }
            a.areaDesc = names.joined(separator: "; ")
        }
        return a
    }
}

/// Lifecycle events produced by comparing polls.
public enum AlertLifecycle: Sendable {
    /// Already active at the first poll.
    case initial(String)
    /// Newly issued (or first seen after startup).
    case issued(String)
    case updated(String, previous: WeatherAlert, changes: [AlertChange])
    case partiallyCancelled(String, cancel: WeatherAlert, previous: WeatherAlert, changes: [AlertChange])
    case cancelled(String, message: WeatherAlert)
    /// EXP message received or the event vanished at/after its end time.
    case expired(String, message: WeatherAlert?)
    /// Vanished before its end time with no cancellation message.
    case ended(String)
    /// The event was replaced by another (VTEC UPG), e.g. watch -> warning.
    /// `toEvent` is empty when the replacement isn't known.
    case upgraded(String, toEvent: String)
    /// Some of its counties were upgraded (`message` lists them); the rest of the event goes on. `previous` is the
    /// part that covered you before.
    case partiallyUpgraded(String, message: WeatherAlert, previous: WeatherAlert, toEvent: String)

    public var key: String {
        switch self {
        case .initial(let k), .issued(let k), .ended(let k): return k
        case .updated(let k, _, _), .partiallyCancelled(let k, _, _, _), .cancelled(let k, _), .expired(let k, _), .upgraded(let k, _), .partiallyUpgraded(let k, _, _, _): return k
        }
    }
}

/// Keeps the set of active events and turns successive polls into lifecycle events.
public final class AlertTracker {
    public private(set) var events: [String: TrackedEvent] = [:]
    private var seen: [String: Date] = [:]
    public private(set) var initialized = false
    public var areaChangeThresholdPercent: Int = 15

    /// Your county/zone codes and position: decides which segment of a county-based alert is yours.
    private var focusCodes: Set<String> = []
    private var focusPoint: GeoPoint?

    public init() {}

    /// Call when your position changes, so each event's times and text come from the segment that covers you.
    public func setFocus(codes: Set<String>, point: GeoPoint?) {
        guard codes != focusCodes || point != focusPoint else { return }
        focusCodes = codes
        focusPoint = point
        for (k, e) in events where !e.ended && e.activeMessages.count > 1 {
            if let best = bestSegment(e.activeMessages) { events[k]?.latest = best }
        }
    }

    /// The segment that covers you, else the closest, else the newest.
    private func bestSegment(_ list: [WeatherAlert]) -> WeatherAlert? {
        guard list.count > 1 else { return list.first }
        func rank(_ a: WeatherAlert) -> (Double, Double, String) {
            var miles = Double.greatestFiniteMagnitude
            if !focusCodes.isDisjoint(with: a.ugc) { miles = 0 }
            else if let p = focusPoint, let g = a.geometry { miles = Geo.contains(g, p) ? 0 : Geo.distance(from: p, to: g)?.miles ?? miles }
            return (miles, -(a.sent?.timeIntervalSince1970 ?? 0), a.id)
        }
        return list.map { ($0, rank($0)) }.min { $0.1 < $1.1 }?.0
    }

    /// What an upgraded alert became: the alert from the same office that now covers the same counties.
    private static func upgradeTarget(_ m: WeatherAlert, old: String, in alerts: [WeatherAlert]) -> String {
        if m.event != old, !AlertSegments.isEnding(m) { return m.event }
        guard let v = m.primaryVTEC else { return "" }
        let codes = Set(m.ugc)
        let replacement = alerts.filter { a in
            guard let w = a.primaryVTEC, !AlertSegments.isEnding(a), w.office == v.office, w.eventKey != v.eventKey, a.event != old else { return false }
            return !codes.isDisjoint(with: a.ugc) && (a.sent ?? .distantPast) >= (m.sent ?? .distantPast)
                && [.new, .exa, .exb].contains(w.action) && w.significance == "W"
        }
        return replacement.max { ($0.sent ?? .distantPast, $0.id) < ($1.sent ?? .distantPast, $1.id) }?.event ?? ""
    }

    public func reset() {
        events = [:]
        seen = [:]
        initialized = false
    }

    public func event(_ key: String) -> TrackedEvent? { events[key] }

    public func update(_ key: String, _ body: (inout TrackedEvent) -> Void) {
        guard var e = events[key] else { return }
        body(&e)
        events[key] = e
    }

    public var activeEvents: [TrackedEvent] { events.values.filter { !$0.ended } }

    static func eventKey(for v: VTEC) -> String {
        // SPC watches are numbered nationally; WFOs each issue their own county segments under the same number.
        if v.significance == "A", v.phenomena == "TO" || v.phenomena == "SV" {
            return "SPC.\(v.phenomena).A.\(String(format: "%04d", v.eventNumber))"
        }
        return v.eventKey
    }

    static func key(_ a: WeatherAlert) -> String {
        a.primaryVTEC.map(eventKey(for:)) ?? "ID:\(a.id)"
    }

    /// Feed the full list of currently active alerts. Returns what changed.
    public func ingest(_ alerts: [WeatherAlert], now: Date) -> [AlertLifecycle] {
        var out: [AlertLifecycle] = []
        let actual = AlertSegments.resolve(alerts.filter { $0.status.lowercased() == "actual" }, now: now)
        var byKey: [String: [WeatherAlert]] = [:]
        for a in actual { byKey[Self.key(a), default: []].append(a) }

        // Upgrades: a message carrying an UPG VTEC ends that older event for the counties it lists. The event itself
        // goes on when other counties are still under it.
        var upgrades: [String: [WeatherAlert]] = [:]
        for a in actual where seen[a.id] == nil {
            for v in a.vtec where v.action == .upg { upgrades[Self.eventKey(for: v), default: []].append(a) }
        }
        for (k, messages) in upgrades {
            guard var e = events[k], !e.ended, let m = bestSegment(messages) else { continue }
            let to = Self.upgradeTarget(m, old: e.latest.event, in: actual)
            if (byKey[k] ?? []).contains(where: { !AlertSegments.isEnding($0) }) {
                out.append(.partiallyUpgraded(k, message: m, previous: e.latest, toEvent: to))
            } else {
                e.ended = true
                e.endedAt = now
                e.endedBy = messages.compactMap(\.sent).max()
                events[k] = e
                out.append(.upgraded(k, toEvent: to))
            }
        }

        for (key, msgs) in byKey {
            let fresh = msgs.filter { seen[$0.id] == nil }.sorted { ($0.sent ?? .distantPast) < ($1.sent ?? .distantPast) }
            let ongoing = msgs.filter { !AlertSegments.isEnding($0) }
            for m in fresh { seen[m.id] = now }

            // An event that had ended (or run out while there was no signal) and is in effect again starts over.
            var known = events[key]
            if let e = known, e.ended, let end = ongoing.compactMap(\.endTime).max(), end > now,
               ongoing.contains(where: { ($0.sent ?? .distantPast) > (e.endedBy ?? .distantPast) }) {
                known = nil
            }

            if var e = known {
                let before = e.current
                e.missingPolls = 0
                if !ongoing.isEmpty, !e.ended {
                    e.activeMessages = ongoing
                    if let best = bestSegment(ongoing) { e.latest = best }
                }
                guard !fresh.isEmpty, !e.ended else { events[key] = e; continue }
                let cancels = fresh.filter { $0.primaryVTEC?.action == .can || ($0.messageType == "Cancel" && $0.primaryVTEC?.action != .exp && $0.primaryVTEC?.action != .upg) }
                let exps = fresh.filter { $0.primaryVTEC?.action == .exp }
                let others = fresh.filter { !AlertSegments.isEnding($0) }
                let previous = before
                if !others.isEmpty {
                    let changes = Self.diff(before, e.current, areaThreshold: areaChangeThresholdPercent)
                    if let c = bestSegment(cancels) {
                        out.append(.partiallyCancelled(key, cancel: c, previous: previous, changes: changes))
                    } else {
                        out.append(.updated(key, previous: previous, changes: changes))
                    }
                } else if let c = bestSegment(cancels) {
                    if ongoing.isEmpty {
                        e.ended = true
                        e.endedAt = now
                        e.endedBy = c.sent
                        out.append(.cancelled(key, message: c))
                    } else {
                        // Some segments cancelled, others still active (zone-based products).
                        let changes = Self.diff(before, e.current, areaThreshold: areaChangeThresholdPercent)
                        out.append(.partiallyCancelled(key, cancel: c, previous: previous, changes: changes))
                    }
                } else if let x = exps.last {
                    if ongoing.isEmpty {
                        e.ended = true
                        e.endedAt = now
                        e.endedBy = x.sent
                        out.append(.expired(key, message: x))
                    }
                }
                events[key] = e
            } else {
                // Unknown event. Ignore if all we have is its ending.
                guard let newest = bestSegment(ongoing) else { continue }
                if let end = newest.endTime, end < now { continue }
                let isNew = fresh.contains { $0.primaryVTEC?.action == .new } || newest.primaryVTEC == nil && newest.messageType == "Alert"
                let e = TrackedEvent(key: key, latest: newest, activeMessages: ongoing, firstSeen: now, seenAsNew: initialized && isNew)
                events[key] = e
                out.append(initialized ? .issued(key) : .initial(key))
            }
        }

        // Events that disappeared from the feed.
        for (key, var e) in events where !e.ended && byKey[key] == nil {
            e.missingPolls += 1
            if e.missingPolls >= 2 {
                e.ended = true
                e.endedAt = now
                if let end = e.latest.endTime, now.addingTimeInterval(120) >= end {
                    out.append(.expired(key, message: nil))
                } else {
                    out.append(.ended(key))
                }
            }
            events[key] = e
        }

        // Forget long-ended events and old message ids.
        // (Winter messages stay in the feed for a day or more: those must stay "seen", or they'd be announced again.)
        for a in alerts where seen[a.id] != nil { seen[a.id] = now }
        let cutoff = now.addingTimeInterval(-3 * 3600)
        events = events.filter { !$0.value.ended || ($0.value.endedAt ?? now) > now.addingTimeInterval(-1800) }
        seen = seen.filter { $0.value > cutoff }

        initialized = true
        return out
    }

    /// Compares two versions of an alert.
    public static func diff(_ old: WeatherAlert, _ new: WeatherAlert, areaThreshold: Int = 15) -> [AlertChange] {
        var c: [AlertChange] = []
        if let oe = old.endTime, let ne = new.endTime {
            if ne.timeIntervalSince(oe) > 90 { c.append(.extended(to: ne)) }
            else if oe.timeIntervalSince(ne) > 90 { c.append(.shortened(to: ne)) }
        }
        if old.maxHailInches != new.maxHailInches, new.maxHailInches != nil || old.maxHailInches != nil {
            c.append(.hail(from: old.maxHailInches, to: new.maxHailInches, basis: new.hailBasis))
        } else if new.maxHailInches != nil, old.hailBasis != new.hailBasis, new.hailBasis == .observed {
            c.append(.hailBasis(to: new.hailBasis))
        }
        if old.maxWindMPH != new.maxWindMPH, new.maxWindMPH != nil || old.maxWindMPH != nil {
            c.append(.wind(from: old.maxWindMPH, to: new.maxWindMPH, basis: new.windBasis))
        } else if new.maxWindMPH != nil, old.windBasis != new.windBasis, new.windBasis == .observed {
            c.append(.windBasis(to: new.windBasis))
        }
        if old.tornadoDetection != new.tornadoDetection {
            c.append(.tornado(from: old.tornadoDetection, to: new.tornadoDetection))
        }
        let od = max(old.thunderstormDamage, old.tornadoDamage, old.flashFloodDamage)
        let nd = max(new.thunderstormDamage, new.tornadoDamage, new.flashFloodDamage)
        if od != nd { c.append(.damage(from: od, to: nd)) }
        if new.isEmergency && !old.isEmergency { c.append(.becameEmergency) }
        else if new.isPDS && !old.isPDS { c.append(.becamePDS) }

        if let og = old.geometry, let ng = new.geometry, !old.geometryFromZones, !new.geometryFromZones {
            let oa = Geo.areaSquareMiles(og), na = Geo.areaSquareMiles(ng)
            if oa > 0 {
                let pct = Int(((na - oa) / oa * 100).rounded())
                if pct <= -areaThreshold { c.append(.areaReduced(percent: -pct)) }
                else if pct >= areaThreshold { c.append(.areaExpanded(percent: pct)) }
            }
        } else {
            let oldNames = Set(old.areaNames), newNames = Set(new.areaNames)
            let added = new.areaNames.filter { !oldNames.contains($0) }
            let removed = old.areaNames.filter { !newNames.contains($0) }
            if !added.isEmpty && !oldNames.isEmpty { c.append(.areasAdded(added)) }
            if !removed.isEmpty && !newNames.isEmpty { c.append(.areasRemoved(removed)) }
        }
        return c
    }
}
