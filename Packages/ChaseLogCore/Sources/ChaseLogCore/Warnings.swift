import Foundation
import ChaseKit
import StormRadioCore

/// One version of a warning as the radio saw it (a polygon and the times it was valid). A warning that's updated
/// (SVS / a new polygon) gets a new snapshot; the old one stops counting when the new one was sent.
public struct WarningSnapshot: Codable, Hashable, Sendable {
    /// The event this version belongs to (VTEC key, e.g. "KFGF.TO.W.0012").
    public var key: String
    /// The CAP message id of this version.
    public var messageID: String
    public var event: String
    public var office: String?
    /// When this version took effect (message sent time, or when first seen).
    public var validFrom: Date
    /// When this version ends (ends / VTEC end / expires).
    public var validTo: Date?
    public var firstSeen: Date
    /// Last time the radio saw the warning still active (it can be cancelled early).
    public var lastSeen: Date
    public var shape: GeoShape?
    /// True when the area is made of zone or county outlines rather than a polygon.
    public var fromZones: Bool
    /// "OBSERVED", "RADAR INDICATED"… for tornado warnings.
    public var tornadoDetection: String?
    public var maxHailInches: Double?
    public var maxWindMPH: Int?
    /// "CONSIDERABLE", "DESTRUCTIVE"… (tornado or thunderstorm damage tag).
    public var damageTag: String?
    public var pds: Bool
    public var emergency: Bool

    public init(key: String, messageID: String, event: String, office: String? = nil, validFrom: Date, validTo: Date?, firstSeen: Date,
                lastSeen: Date, shape: GeoShape?, fromZones: Bool = false, tornadoDetection: String? = nil, maxHailInches: Double? = nil,
                maxWindMPH: Int? = nil, damageTag: String? = nil, pds: Bool = false, emergency: Bool = false) {
        self.key = key
        self.messageID = messageID
        self.event = event
        self.office = office
        self.validFrom = validFrom
        self.validTo = validTo
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.shape = shape
        self.fromZones = fromZones
        self.tornadoDetection = tornadoDetection
        self.maxHailInches = maxHailInches
        self.maxWindMPH = maxWindMPH
        self.damageTag = damageTag
        self.pds = pds
        self.emergency = emergency
    }

    public init(key: String, alert a: WeatherAlert, now: Date) {
        let damage = a.tornadoDamage != .none ? a.tornadoDamage : a.thunderstormDamage
        self.init(key: key, messageID: a.id, event: a.event, office: a.officeName.isEmpty ? nil : a.officeName,
                  validFrom: a.sent ?? a.effective ?? now, validTo: a.endTime, firstSeen: now, lastSeen: now,
                  shape: a.geometry.map { WarningArchive.simplify($0) }, fromZones: a.geometryFromZones,
                  tornadoDetection: a.tornadoDetection == .unknown ? nil : a.tornadoDetection.rawValue,
                  maxHailInches: a.maxHailInches, maxWindMPH: a.maxWindMPH,
                  damageTag: (damage == .none || damage == .base) ? nil : damage.rawValue,
                  pds: a.isPDS, emergency: a.isEmergency)
    }
}

/// Keeps the warning versions seen during a chase.
public enum WarningArchive {
    /// Is this alert a warning (the kind "warnings you were inside" counts)?
    public static func isWarning(_ event: String) -> Bool { event.hasSuffix("Warning") }

    /// Adds new versions and refreshes `lastSeen` of ones still active. `active` = (event key, current alert) pairs,
    /// e.g. from the radio's active alert list. Returns true when something changed.
    @discardableResult
    public static func record(_ active: [(key: String, alert: WeatherAlert)], into list: inout [WarningSnapshot], now: Date) -> Bool {
        var changed = false
        for (key, a) in active where isWarning(a.event) && a.geometry != nil {
            if let i = list.firstIndex(where: { $0.messageID == a.id && $0.key == key }) {
                if list[i].lastSeen < now { list[i].lastSeen = now; changed = true }
                // A zone warning's area can grow as segments are added under the same newest message.
                if let g = a.geometry, list[i].fromZones, g.polygons.count != list[i].shape?.polygons.count {
                    list[i].shape = simplify(g)
                }
            } else {
                list.append(WarningSnapshot(key: key, alert: a, now: now))
                changed = true
            }
        }
        return changed
    }

    /// Caps very detailed outlines (zone warnings) at about `maxPoints` points per ring, so chase files stay small.
    public static func simplify(_ shape: GeoShape, maxPoints: Int = 300) -> GeoShape {
        GeoShape(polygons: shape.polygons.map { poly in
            GeoPolygon(outer: thin(poly.outer, maxPoints), holes: poly.holes.map { thin($0, maxPoints) })
        })
    }

    static func thin(_ ring: [GeoPoint], _ maxPoints: Int) -> [GeoPoint] {
        guard ring.count > maxPoints, maxPoints >= 4 else { return ring }
        let step = Double(ring.count) / Double(maxPoints)
        var out: [GeoPoint] = []
        var i = 0.0
        while Int(i) < ring.count { out.append(ring[Int(i)]); i += step }
        return out
    }
}

/// A warning you were inside, and for how long.
public struct WarningInside: Codable, Hashable, Identifiable, Sendable {
    public var id: String { key }
    public var key: String
    public var event: String
    public var office: String?
    public var firstInside: Date
    public var lastInside: Date
    /// Time inside, seconds (from the GPS track).
    public var seconds: Double
    public var tornadoDetection: String?
    public var maxHailInches: Double?
    public var maxWindMPH: Int?
    public var damageTag: String?
    public var pds: Bool
    public var emergency: Bool

    public var minutes: Int { Int((seconds / 60).rounded()) }
}

/// "Every warning you were inside and how long": the chase's track checked against the warning versions.
public enum WarningsInside {
    /// Points further apart than this don't count as time inside (the app wasn't recording in between).
    public static let maxGapSeconds: Double = 15 * 60
    /// A warning last seen active this long ago is treated as ended then (cancelled, or the radio stopped).
    public static let lastSeenGraceSeconds: Double = 3 * 60

    /// When each version counts: from `validFrom` until the next version, its own end, or shortly after it was last
    /// seen active, whichever is first.
    static func windows(_ snapshots: [WarningSnapshot]) -> [(WarningSnapshot, Date, Date)] {
        var out: [(WarningSnapshot, Date, Date)] = []
        for (_, versions) in Dictionary(grouping: snapshots, by: \.key) {
            let sorted = versions.sorted { $0.validFrom < $1.validFrom }
            let lastSeen = sorted.map(\.lastSeen).max() ?? .distantPast
            for (i, v) in sorted.enumerated() where v.shape != nil {
                var end = lastSeen.addingTimeInterval(lastSeenGraceSeconds)
                if let to = v.validTo { end = min(end, to) }
                if i + 1 < sorted.count { end = min(end, sorted[i + 1].validFrom) }
                if end > v.validFrom { out.append((v, v.validFrom, end)) }
            }
        }
        return out
    }

    public static func compute(track: [TrackPoint], snapshots: [WarningSnapshot]) -> [WarningInside] {
        let points = track.sorted { $0.time < $1.time }
        guard !points.isEmpty, !snapshots.isEmpty else { return [] }
        let wins = windows(snapshots).map { w -> (WarningSnapshot, Date, Date, BBox) in (w.0, w.1, w.2, BBox(w.0.shape!)) }

        // Which warnings each point was inside.
        var insideAt: [Set<String>] = []
        var info: [String: WarningSnapshot] = [:]
        for p in points {
            var keys = Set<String>()
            let gp = p.point
            for (snap, from, to, box) in wins where p.time >= from && p.time <= to && box.contains(gp) {
                if Geo.contains(snap.shape!, gp) {
                    keys.insert(snap.key)
                    info[snap.key] = merge(info[snap.key], snap)
                }
            }
            insideAt.append(keys)
        }

        var seconds: [String: Double] = [:]
        var first: [String: Date] = [:]
        var last: [String: Date] = [:]
        for (i, keys) in insideAt.enumerated() {
            for k in keys {
                if first[k] == nil { first[k] = points[i].time }
                last[k] = points[i].time
                seconds[k, default: 0] += 0
            }
            guard i + 1 < points.count else { continue }
            let dt = points[i + 1].time.timeIntervalSince(points[i].time)
            guard dt > 0, dt <= maxGapSeconds else { continue }
            let next = insideAt[i + 1]
            for k in keys.union(next) {
                seconds[k, default: 0] += (keys.contains(k) && next.contains(k)) ? dt : dt / 2
            }
        }

        return seconds.keys.compactMap { k -> WarningInside? in
            guard let s = info[k], let f = first[k], let l = last[k] else { return nil }
            return WarningInside(key: k, event: s.event, office: s.office, firstInside: f, lastInside: l, seconds: seconds[k] ?? 0,
                                 tornadoDetection: s.tornadoDetection, maxHailInches: s.maxHailInches, maxWindMPH: s.maxWindMPH,
                                 damageTag: s.damageTag, pds: s.pds, emergency: s.emergency)
        }.sorted { $0.firstInside < $1.firstInside }
    }

    /// Keeps the most serious tags seen across a warning's versions.
    static func merge(_ a: WarningSnapshot?, _ b: WarningSnapshot) -> WarningSnapshot {
        guard var m = a else { return b }
        if detectionRank(b.tornadoDetection) > detectionRank(m.tornadoDetection) { m.tornadoDetection = b.tornadoDetection }
        if (b.maxHailInches ?? 0) > (m.maxHailInches ?? 0) { m.maxHailInches = b.maxHailInches }
        if (b.maxWindMPH ?? 0) > (m.maxWindMPH ?? 0) { m.maxWindMPH = b.maxWindMPH }
        if DamageTag(tag: b.damageTag) > DamageTag(tag: m.damageTag) { m.damageTag = b.damageTag }
        m.pds = m.pds || b.pds
        m.emergency = m.emergency || b.emergency
        return m
    }

    static func detectionRank(_ s: String?) -> Int {
        switch ThreatBasis(tag: s) {
        case .unknown: return 0
        case .possible: return 1
        case .radarIndicated, .radarAndGauge: return 2
        case .observed, .radarConfirmed: return 3
        }
    }

    /// Which warnings a single point is inside right now (for the live display), by event key.
    public static func inside(_ p: GeoPoint, at time: Date, snapshots: [WarningSnapshot]) -> [WarningSnapshot] {
        windows(snapshots).filter { time >= $0.1 && time <= $0.2 && Geo.contains($0.0.shape!, p) }.map(\.0)
    }
}

/// A latitude/longitude box for quick "could it be inside?" checks.
struct BBox {
    var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0

    init(_ shape: GeoShape) {
        for p in shape.allPoints {
            minLat = min(minLat, p.lat); maxLat = max(maxLat, p.lat)
            minLon = min(minLon, p.lon); maxLon = max(maxLon, p.lon)
        }
    }

    init(points: [GeoPoint]) {
        for p in points {
            minLat = min(minLat, p.lat); maxLat = max(maxLat, p.lat)
            minLon = min(minLon, p.lon); maxLon = max(maxLon, p.lon)
        }
    }

    func contains(_ p: GeoPoint) -> Bool { p.lat >= minLat && p.lat <= maxLat && p.lon >= minLon && p.lon <= maxLon }
}
