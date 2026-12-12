import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// "Roads I've driven": the GPS track turned into simplified lines, one set per day, kept in its own file so it
/// outlives the track (which is pruned after its keep-days).
public enum DrivenRoads {
    /// Lines from track points: a new line starts after a gap of more than `maxGapSeconds` or a jump of more than
    /// `maxJumpMiles`; points slower than `minMPH` (parked) are skipped. Lines are simplified to `toleranceMeters`.
    public static func lines(from points: [TrackPoint], maxGapSeconds: Double = 300, maxJumpMiles: Double = 1,
                             minMPH: Double = 3, toleranceMeters: Double = 12) -> [[GeoPoint]] {
        var out: [[GeoPoint]] = []
        var cur: [GeoPoint] = []
        var last: TrackPoint?
        for p in points.sorted(by: { $0.time < $1.time }) {
            if let acc = p.accuracy, acc > 50 { continue }
            if let l = last {
                let dt = p.time.timeIntervalSince(l.time)
                let miles = Geo.distanceMiles(l.point, p.point)
                let mph = dt > 0 ? miles / dt * 3600 : 0
                if dt > maxGapSeconds || miles > maxJumpMiles {
                    if cur.count >= 2 { out.append(simplify(cur, toleranceMeters: toleranceMeters)) }
                    cur = []
                } else if (p.mph ?? mph) < minMPH {
                    continue
                }
            }
            cur.append(p.point)
            last = p
        }
        if cur.count >= 2 { out.append(simplify(cur, toleranceMeters: toleranceMeters)) }
        return out.filter { $0.count >= 2 }
    }

    /// Douglas–Peucker in a local flat projection.
    public static func simplify(_ pts: [GeoPoint], toleranceMeters: Double) -> [GeoPoint] {
        guard pts.count > 2, let origin = pts.first else { return pts }
        let xy = pts.map { Geo.project($0, origin: origin) }   // miles
        let tol = toleranceMeters / 1609.344
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let ax = xy[a].x, ay = xy[a].y, bx = xy[b].x, by = xy[b].y
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            var best = -1.0, bi = -1
            for i in (a + 1)..<b {
                let px = xy[i].x - ax, py = xy[i].y - ay
                let d: Double
                if len2 == 0 { d = (px * px + py * py).squareRoot() } else {
                    let t = max(0, min(1, (px * dx + py * dy) / len2))
                    let ex = px - t * dx, ey = py - t * dy
                    d = (ex * ex + ey * ey).squareRoot()
                }
                if d > best { best = d; bi = i }
            }
            if best > tol {
                keep[bi] = true
                stack.append((a, bi))
                stack.append((bi, b))
            }
        }
        return pts.enumerated().filter { keep[$0.offset] }.map(\.element)
    }

    /// Age group for coloring: 0 today, 1 this week, 2 this month, 3 this year, 4 older.
    public static func ageGroup(day: String, now: Date = Date()) -> Int {
        guard let d = dayFormatter.date(from: day) else { return 4 }
        let days = now.timeIntervalSince(d) / 86_400
        if days < 1 { return 0 }
        if days < 7 { return 1 }
        if days < 31 { return 2 }
        if days < 366 { return 3 }
        return 4
    }

    /// The start and end of a "yyyy-MM-dd" UTC day (to read that day's track points).
    public static func dayRange(_ day: String) -> (start: Date, end: Date)? {
        guard let d = dayFormatter.date(from: day) else { return nil }
        return (d, d.addingTimeInterval(86_400 - 0.001))
    }

    public static let ageTitles = ["Today", "This week", "This month", "This year", "Older"]
    public static let ageColors = ["#FF2D55", "#FF9500", "#FFCC00", "#30B0C7", "#8E8E93"]

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// Driven lines by day (UTC, like the track's files), in `Application Support/Roads/driven.json`.
public final class DrivenRoadsStore: @unchecked Sendable {
    public struct Day: Codable, Hashable, Sendable {
        /// Each line as [lon, lat] pairs (5 decimals).
        public var lines: [[[Double]]]
        public var updated: Date
    }

    private let url: URL?
    private let lock = NSLock()
    private var days: [String: Day] = [:]

    public init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url), let d = try? JSONDecoder.chaseKit.decode([String: Day].self, from: data) {
            days = d
        }
    }

    public static func defaultURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Roads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("driven.json")
    }

    public var dayNames: [String] { lock.lock(); defer { lock.unlock() }; return days.keys.sorted() }

    public var totalMiles: Double {
        lock.lock(); defer { lock.unlock() }
        return days.values.reduce(0) { sum, d in
            sum + d.lines.reduce(0) { s, l in
                s + zip(l, l.dropFirst()).reduce(0) { $0 + Geo.distanceMiles(GeoPoint(lat: $1.0[1], lon: $1.0[0]), GeoPoint(lat: $1.1[1], lon: $1.1[0])) }
            }
        }
    }

    /// Brings the store up to date with the track: re-reads days that are new or recent (`refreshDays`).
    /// `points(day)` returns the track points of a "yyyy-MM-dd" UTC day. Returns whether anything changed.
    @discardableResult
    public func update(trackDays: [String], now: Date = Date(), refreshDays: Int = 2,
                       points: (String) -> [TrackPoint]) -> Bool {
        let recent = Set((0..<refreshDays).map { DrivenRoads.dayFormatter.string(from: now.addingTimeInterval(Double(-$0) * 86_400)) })
        lock.lock()
        let have = Set(days.keys)
        lock.unlock()
        var changed = false
        for day in trackDays where !have.contains(day) || recent.contains(day) {
            let lines = DrivenRoads.lines(from: points(day))
            let encoded = lines.map { $0.map { [($0.lon * 1e5).rounded() / 1e5, ($0.lat * 1e5).rounded() / 1e5] } }
            lock.lock()
            if days[day]?.lines != encoded {
                if encoded.isEmpty { days[day] = nil } else { days[day] = Day(lines: encoded, updated: now) }
                changed = true
            }
            lock.unlock()
        }
        if changed { save() }
        return changed
    }

    public func clear() {
        lock.lock()
        days = [:]
        lock.unlock()
        save()
    }

    private func save() {
        guard let url else { return }
        lock.lock()
        let copy = days
        lock.unlock()
        if let data = try? JSONEncoder.chaseKitCompact.encode(copy) { try? data.write(to: url, options: .atomic) }
    }

    /// Lines for the map, newest drawn last, with `age` (0 today … 4 older) and `day`.
    public func geoJSON(now: Date = Date(), maxDays: Int = 3650) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        lock.lock()
        let copy = days
        lock.unlock()
        let cutoff = now.addingTimeInterval(-Double(maxDays) * 86_400)
        for day in copy.keys.sorted() {
            if let d = DrivenRoads.dayFormatter.date(from: day), d < cutoff { continue }
            let age = DrivenRoads.ageGroup(day: day, now: now)
            for (i, line) in (copy[day]?.lines ?? []).enumerated() {
                b.line(line.map { GeoPoint(lat: $0[1], lon: $0[0]) }, id: "\(day)-\(i)",
                       properties: ["age": .int(age), "day": .string(day)])
            }
        }
        return b
    }
}
