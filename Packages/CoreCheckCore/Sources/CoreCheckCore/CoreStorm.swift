import Foundation
import StormRadioCore
import MapToolsCore

/// One storm from NOAA's ProbSevere v3 file with everything the core check uses. A value the file leaves out (or writes
/// as "N/A") is nil, never zero.
public struct CoreStorm: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// When the radar data is from.
    public var time: Date
    /// The middle of its outline.
    public var center: GeoPoint
    public var outline: [GeoPoint]
    /// The way it's GOING, degrees, and how fast.
    public var towardDegrees: Double?
    public var speedMPH: Double?

    /// Percent.
    public var probHail: Double?
    public var probTor: Double?
    public var probWind: Double?
    /// MESH, inches.
    public var mesh: Double?
    /// Height of the 50 dBZ echo, km above sea level. 0 = no echo that strong.
    public var echoTop50: Double?
    /// How far that is above the freezing level (from the forecast model NOAA uses), km.
    public var top50AboveFreezing: Double?
    /// kg/m².
    public var vil: Double?
    /// Strongest echo at any height, dBZ.
    public var maxDBZ: Double?
    /// Strongest low-level turning (azimuthal shear), per second, and its 98th percentile.
    public var lowShear: Double?
    public var lowShear98: Double?
    /// Height of the lowest radar beam over the storm, thousands of feet. High = low-level rotation can't be seen.
    public var beamKft: Double?
    /// Inches of water in the air above.
    public var pwat: Double?

    public init(id: String, time: Date, center: GeoPoint, outline: [GeoPoint], towardDegrees: Double? = nil, speedMPH: Double? = nil) {
        self.id = id
        self.time = time
        self.center = center
        self.outline = outline
        self.towardDegrees = towardDegrees
        self.speedMPH = speedMPH
    }

    public func age(now: Date) -> TimeInterval { now.timeIntervalSince(time) }

    var shape: GeoShape { GeoShape(ring: outline) }

    /// For the routing tools (escape check, storm side).
    public var tracked: TrackedStorm {
        TrackedStorm(id: "core-\(id)", title: "Radar storm", source: .radar, points: [center], time: time, towardDegrees: towardDegrees,
                     speedMPH: speedMPH, tornado: (probTor ?? 0) >= 20, outline: outline)
    }

    /// The middle of an outline by area; for a bent storm whose middle falls outside it, the nearest place on its edge.
    static func middle(of outline: [GeoPoint]) -> GeoPoint {
        let shape = GeoShape(ring: outline)
        guard let c = Geo.centroid(shape) else { return outline[0] }
        return Geo.distance(from: c, to: shape)?.nearest ?? c
    }

    /// How much of this storm, moved along to the other's time, the other one covers (0 to 1).
    func covered(by o: CoreStorm) -> Double {
        let mine = moved(to: o.time)
        guard Geo.distanceMiles(mine.center, o.center) < 80 else { return 0 }
        let a = GeoShape(ring: mine.outline), b = o.shape
        let lat = mine.outline.map(\.lat), lon = mine.outline.map(\.lon), n = 14
        guard let s = lat.min(), let t = lat.max(), let w = lon.min(), let e = lon.max(), t > s, e > w else { return 0 }
        var inside = 0, both = 0
        for i in 0..<n { for j in 0..<n {
            let q = GeoPoint(lat: s + (Double(i) + 0.5) / Double(n) * (t - s), lon: w + (Double(j) + 0.5) / Double(n) * (e - w))
            guard Geo.contains(a, q) else { continue }
            inside += 1
            if Geo.contains(b, q) { both += 1 }
        } }
        return inside == 0 ? 0 : Double(both) / Double(inside)
    }

    /// Where something at `p` now was, or will be, relative to the storm as it stood at `time`: moves the place back
    /// along the storm's motion so it can be compared with `outline`.
    func atScanTime(_ p: GeoPoint, _ date: Date) -> GeoPoint {
        guard let d = towardDegrees, let v = speedMPH, v > 0 else { return p }
        let miles = v * date.timeIntervalSince(time) / 3600
        return Geo.destination(from: p, bearingDegrees: Geo.normalizeDegrees(miles >= 0 ? d + 180 : d), miles: abs(miles))
    }

    /// Miles from the core's edge at `date`, if it keeps moving the same way (0 = inside).
    public func miles(to p: GeoPoint, at date: Date) -> Double {
        Geo.distance(from: atScanTime(p, date), to: shape)?.miles ?? Geo.distanceMiles(atScanTime(p, date), center)
    }

    /// The outline and middle moved to where they should be at `date`.
    public func moved(to date: Date) -> (outline: [GeoPoint], center: GeoPoint) {
        guard let d = towardDegrees, let v = speedMPH, v > 0 else { return (outline, center) }
        let miles = v * date.timeIntervalSince(time) / 3600, way = Geo.normalizeDegrees(miles >= 0 ? d : d + 180)
        func go(_ p: GeoPoint) -> GeoPoint { Geo.destination(from: p, bearingDegrees: way, miles: abs(miles)) }
        return (outline.map(go), go(center))
    }
}

/// One download: every storm at one time.
public struct CoreScan: Codable, Hashable, Sendable {
    public var time: Date
    public var storms: [CoreStorm]
    public init(time: Date, storms: [CoreStorm]) { self.time = time; self.storms = storms }
}

public enum CoreFeed {
    public static let listingURL = URL(string: "https://mrms.ncep.noaa.gov/ProbSevere/PROBSEVERE/")!

    public enum ReadError: Error, Equatable, LocalizedError {
        case notStorms, noTime
        public var errorDescription: String? {
            switch self {
            case .notStorms: return "NOAA's storm file couldn't be read."
            case .noTime: return "NOAA's storm file doesn't say what time it's from, so it can't be used."
            }
        }
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f
    }()

    static func date(_ s: String) -> Date? { stamp.date(from: String(s.prefix(15))) }

    /// Reads a ProbSevere v3 file. Without a time in the file it's refused: its age couldn't be shown.
    public static func parse(_ data: Data) throws -> CoreScan {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else { throw ReadError.notStorms }
        guard let time = (root["validTime"] as? String).flatMap(date) else { throw ReadError.noTime }
        let storms = features.compactMap { f -> CoreStorm? in
            guard let p = f["properties"] as? [String: Any], let g = f["geometry"] as? [String: Any],
                  let ring = (g["coordinates"] as? [[[Any]]])?.first else { return nil }
            let outline = ring.compactMap { c -> GeoPoint? in
                guard c.count >= 2, let lon = number(c[0]), let lat = number(c[1]) else { return nil }
                return GeoPoint(lat: lat, lon: lon)
            }
            guard outline.count >= 3 else { return nil }
            let n = { (k: String) in number(p[k]) }
            let id = (p["ID"] as? String) ?? n("ID").map { String(Int($0)) }
            guard let id else { return nil }
            // The file's own middle (MLAT, MLON) can't be used: its longitude is cut to whole degrees, up to 55 miles off.
            let center = CoreStorm.middle(of: outline)
            // MOTION_EAST and MOTION_SOUTH are the way it's going, meters per second.
            var toward: Double?, mph: Double?
            if let e = n("MOTION_EAST"), let s = n("MOTION_SOUTH") {
                mph = (e * e + s * s).squareRoot() * 2.236936
                toward = mph! > 1 ? Geo.normalizeDegrees(atan2(e, -s) * 180 / .pi) : nil
            }
            var c = CoreStorm(id: id, time: time, center: center, outline: outline, towardDegrees: toward, speedMPH: mph)
            // None of these can really be below zero: that's how a missing value is written.
            let v = { (k: String) in n(k).flatMap { $0 >= 0 ? $0 : nil } }
            c.probHail = v("ProbHail"); c.probTor = v("ProbTor"); c.probWind = v("ProbWind")
            c.mesh = v("MESH")
            c.echoTop50 = v("EchoTop_50"); c.top50AboveFreezing = v("H50_Above_0C")
            c.vil = v("VIL"); c.maxDBZ = v("COMPREF")
            c.lowShear = v("MAXLLAZ"); c.lowShear98 = v("P98LLAZ")
            c.beamKft = v("AVG_BEAM_HGT"); c.pwat = v("PWAT")
            return c
        }
        return CoreScan(time: time, storms: storms)
    }

    /// Numbers come as text, sometimes with units ("4.57 kft / 1.39 km"), and as "N/A" when missing.
    private static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d.isFinite ? d : nil }
        guard let s = v as? String, let d = Double(s.split(separator: " ").first.map(String.init) ?? s), d.isFinite else { return nil }
        return d
    }

    /// Files in NOAA's directory listing, oldest first.
    public static func files(inListing data: Data) -> [(url: URL, time: Date)] {
        guard let html = String(data: data, encoding: .utf8) else { return [] }
        var out: [String: Date] = [:], rest = html[...]
        while let r = rest.range(of: "MRMS_PROBSEVERE_") {
            let name = String(rest[r.lowerBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." })
            if name.hasSuffix(".json"), let t = date(String(name.dropFirst(16))) { out[name] = t }
            rest = rest[r.upperBound...]
        }
        return out.sorted { $0.value < $1.value }.map { (listingURL.appendingPathComponent($0.key), $0.value) }
    }

    /// Which files to download: the newest, and enough older ones (about every 5 minutes, 15 back) to see a trend.
    public static func wanted(_ files: [(url: URL, time: Date)], have: [Date]) -> [URL] {
        guard let newest = files.last else { return [] }
        var out = have.contains(newest.time) ? [] : [newest.url]
        for back in [5.0, 10, 15] {
            let at = newest.time.addingTimeInterval(-back * 60)
            if have.contains(where: { abs($0.timeIntervalSince(at)) <= 90 }) { continue }
            if let f = files.dropLast().min(by: { abs($0.time.timeIntervalSince(at)) < abs($1.time.timeIntervalSince(at)) }),
               abs(f.time.timeIntervalSince(at)) <= 90, !out.contains(f.url) { out.append(f.url) }
        }
        return out
    }
}

// MARK: - Trend

/// The last 20 minutes of scans, and how one storm changed over them.
public struct CoreHistory: Codable, Hashable, Sendable {
    public static let keep: TimeInterval = 22 * 60
    public private(set) var scans: [CoreScan] = []

    public init() {}

    public var latest: CoreScan? { scans.last }

    public mutating func add(_ s: CoreScan) {
        guard !scans.contains(where: { $0.time == s.time }) else { return }
        scans.append(s)
        scans.sort { $0.time < $1.time }
        let newest = scans.last!.time
        scans.removeAll { newest.timeIntervalSince($0.time) > Self.keep }
    }

    /// A storm with a new number is the same storm only when it covers this much of where the old one should be.
    static let clearly = 0.4
    /// Radar misses a storm in a scan now and then. Not longer than this.
    static let gap: TimeInterval = 6.5 * 60

    /// The same storm in earlier scans, oldest first, ending with the newest. NOAA keeps a storm's number, but gives a
    /// new one when storms split or merge: then the storm that ended there, and that this one now clearly covers, is used.
    /// A storm that still has its own number is never taken for this one's past.
    public func track(_ storm: CoreStorm) -> [CoreStorm] {
        var out = [storm], cur = storm, alive = Set(scans.last { $0.time == storm.time }?.storms.map(\.id) ?? [])
        for scan in scans.reversed() where scan.time < storm.time {
            defer { alive.formUnion(scan.storms.map(\.id)) }
            if let same = scan.storms.first(where: { $0.id == cur.id }) { cur = same } else {
                guard cur.time.timeIntervalSince(scan.time) <= Self.gap else { break }
                let ended = scan.storms.filter { !alive.contains($0.id) }.map { (storm: $0, share: $0.covered(by: cur)) }.filter { $0.share >= Self.clearly }
                guard let best = ended.max(by: { $0.share < $1.share }) else { continue }
                cur = best.storm
            }
            out.append(cur)
        }
        return out.reversed()
    }

    /// This storm's numbers, newest first (NOAA changes them when storms split or merge).
    public func ids(_ storm: CoreStorm) -> [String] {
        track(storm).reversed().reduce(into: []) { if !$0.contains($1.id) { $0.append($1.id) } }
    }

    /// The storm in the newest scan that has this number, or that clearly covers where the storm with this number should
    /// be. Nil when it's gone: never just the nearest one.
    public func follow(_ id: String) -> CoreStorm? {
        guard let k = scans.lastIndex(where: { $0.storms.contains { $0.id == id } }) else { return nil }
        var cur = scans[k].storms.first { $0.id == id }!
        for scan in scans[(k + 1)...] {
            if let same = scan.storms.first(where: { $0.id == cur.id }) { cur = same; continue }
            guard scan.time.timeIntervalSince(cur.time) <= Self.gap else { return nil }
            let all = scan.storms.map { (storm: $0, share: cur.covered(by: $0)) }.filter { $0.share >= Self.clearly }
            if let best = all.max(by: { $0.share < $1.share }) { cur = best.storm }
        }
        return cur.time == latest?.time ? cur : nil
    }

    public func trend(_ storm: CoreStorm) -> CoreTrend? { CoreTrend(track(storm)) }
}

/// How a storm changed over about 15 minutes, and over the last 5. Nil parts weren't known at both ends.
public struct CoreTrend: Hashable, Sendable {
    public enum Core: String, Sendable { case growing, steady, collapsing }

    /// Minutes the long numbers cover.
    public var minutes: Double
    /// Inches, km, per second: newest minus oldest.
    public var hail: Double?
    public var top: Double?
    public var shear: Double?
    /// How far the 50 dBZ top fell from its highest in this time, km.
    public var fall: Double?
    /// The last 5 minutes or so. Growth that just started is averaged away in the long numbers.
    public var lateMinutes: Double
    public var lateHail: Double?
    public var lateTop: Double?

    /// Less than this many minutes says nothing.
    static let least = 8.0
    static let late = 3.5...7.5

    public init?(_ track: [CoreStorm]) {
        guard let new = track.last else { return nil }
        func age(_ c: CoreStorm) -> Double { new.time.timeIntervalSince(c.time) / 60 }
        let used = track.filter { age($0) <= 17 }
        let old = used.first.flatMap { age($0) >= Self.least ? $0 : nil }
        let recent = used.filter { Self.late.contains(age($0)) }.min { abs(age($0) - 5) < abs(age($1) - 5) }
        guard old != nil || recent != nil else { return nil }
        func change(_ from: CoreStorm?, _ v: (CoreStorm) -> Double?) -> Double? { v(new).flatMap { n in from.flatMap(v).map { n - $0 } } }
        minutes = old.map(age) ?? 0
        hail = change(old, \.mesh)
        top = change(old, \.echoTop50)
        shear = change(old, \.lowShear)
        let tops = used.compactMap(\.echoTop50)
        fall = old == nil ? nil : new.echoTop50.flatMap { n in tops.max().map { $0 - n } }
        lateMinutes = recent.map(age) ?? 0
        lateHail = change(recent, \.mesh)
        lateTop = change(recent, \.echoTop50)
    }

    public var core: Core? {
        guard let top, let fall else { return nil }
        if fall >= 2.5 { return .collapsing }
        return max(top, lateTop ?? top) >= 1.5 ? .growing : .steady
    }

    /// Hail size 15 minutes from now if it keeps growing as fast as in the last 5 or 15 minutes, whichever is worse.
    /// Shrinking doesn't count, and neither does a change too small to mean anything.
    func hailAhead(from now: Double) -> (inches: Double, up: Double, minutes: Double)? {
        [(hail, minutes), (lateHail, lateMinutes)].compactMap { d, m in
            d.flatMap { $0 >= 0.25 && m > 0 ? (inches: now + $0 / m * 15, up: $0, minutes: m) : nil }
        }.max { $0.inches < $1.inches }
    }
}
