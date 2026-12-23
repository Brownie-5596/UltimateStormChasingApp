import Foundation
import StormRadioCore
import MapToolsCore

/// One storm from NOAA's ProbSevere v3 file with everything the core check uses. A value the file leaves out (or writes
/// as "N/A") is nil, never zero.
public struct CoreStorm: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// When the radar data is from.
    public var time: Date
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
                     speedMPH: speedMPH, tornado: (probTor ?? 0) >= 20)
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
            var center = Geo.centroid(GeoShape(ring: outline)) ?? outline[0]
            if let la = n("MLAT"), let lo = n("MLON") { center = GeoPoint(lat: la, lon: lo) }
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

    /// The same storm in earlier scans, oldest first, ending with the newest. NOAA keeps a storm's number, but gives a
    /// new one when storms split or merge: then the storm that was where this one should have been is used.
    public func track(_ storm: CoreStorm) -> [CoreStorm] {
        var out = [storm], cur = storm
        for scan in scans.reversed() where scan.time < storm.time {
            if let same = scan.storms.first(where: { $0.id == cur.id }) { cur = same } else {
                let at = cur.moved(to: scan.time).center
                guard let near = scan.storms.map({ (storm: $0, miles: Geo.distanceMiles($0.center, at)) }).min(by: { $0.miles < $1.miles }),
                      near.miles <= 5 else { break }
                cur = near.storm
            }
            out.append(cur)
        }
        return out.reversed()
    }

    /// This storm's numbers, newest first (NOAA changes them when storms split or merge).
    public func ids(_ storm: CoreStorm) -> [String] {
        track(storm).reversed().reduce(into: []) { if !$0.contains($1.id) { $0.append($1.id) } }
    }

    /// The storm in the newest scan that used to have this number. Nil when it can't be found any more.
    public func follow(_ id: String) -> CoreStorm? {
        latest?.storms.first { $0.id == id } ?? latest?.storms.first { ids($0).contains(id) }
    }

    public func trend(_ storm: CoreStorm) -> CoreTrend? { CoreTrend(track(storm)) }
}

/// How a storm changed over about 15 minutes. Nil parts weren't known at both ends.
public struct CoreTrend: Hashable, Sendable {
    public enum Core: String, Sendable { case growing, steady, collapsing }

    /// Minutes the numbers cover.
    public var minutes: Double
    /// Inches, km, per second: newest minus oldest.
    public var hail: Double?
    public var top: Double?
    public var shear: Double?
    /// How far the 50 dBZ top fell from its highest in this time, km.
    public var fall: Double?

    /// Less than this many minutes says nothing.
    static let least = 8.0

    public init?(_ track: [CoreStorm]) {
        guard let new = track.last else { return nil }
        let used = track.filter { new.time.timeIntervalSince($0.time) <= 17 * 60 }
        guard let old = used.first, new.time.timeIntervalSince(old.time) >= Self.least * 60 else { return nil }
        minutes = new.time.timeIntervalSince(old.time) / 60
        func change(_ v: (CoreStorm) -> Double?) -> Double? { v(new).flatMap { n in v(old).map { n - $0 } } }
        hail = change(\.mesh)
        top = change(\.echoTop50)
        shear = change(\.lowShear)
        let tops = used.compactMap(\.echoTop50)
        fall = new.echoTop50.flatMap { n in tops.max().map { $0 - n } }
    }

    public var core: Core? {
        guard let top, let fall else { return nil }
        if fall >= 2.5 { return .collapsing }
        return top >= 1.5 ? .growing : .steady
    }

    /// Hail size 15 minutes from now if it keeps growing at this rate. Shrinking doesn't count.
    func hailAhead(from now: Double) -> Double? { hail.map { now + max(0, $0) / minutes * 15 } }
}
