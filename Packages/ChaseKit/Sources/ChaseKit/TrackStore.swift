import Foundation
import StormRadioCore

/// One GPS fix in the shared track.
public struct TrackPoint: Codable, Hashable, Sendable {
    public var time: Date
    public var lat: Double
    public var lon: Double
    /// Meters above sea level.
    public var altitude: Double?
    /// Meters per second (nil when unknown).
    public var speed: Double?
    /// Degrees clockwise from true north (nil when unknown).
    public var course: Double?
    /// Horizontal accuracy in meters.
    public var accuracy: Double?

    public init(time: Date, lat: Double, lon: Double, altitude: Double? = nil, speed: Double? = nil, course: Double? = nil, accuracy: Double? = nil) {
        self.time = time
        self.lat = lat
        self.lon = lon
        self.altitude = altitude
        self.speed = speed
        self.course = course
        self.accuracy = accuracy
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }

    /// Speed in miles per hour, if known.
    public var mph: Double? { speed.map { $0 * 2.236_936 } }
}

public enum TrackMath {
    public static let metersPerMile = 1609.344

    public static func meters(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        Geo.distanceMiles(a.point, b.point) * metersPerMile
    }

    /// Miles driven along the points (in time order).
    public static func miles(_ points: [TrackPoint]) -> Double {
        guard points.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<points.count { total += Geo.distanceMiles(points[i - 1].point, points[i].point) }
        return total
    }
}

/// The one shared GPS track. The app feeds it every location update; modules (chase log, cell signal map, driven
/// roads…) read from it instead of starting their own location stream.
///
/// Stored as one JSON Lines file per UTC day (`track/2026-05-14.jsonl`), one `TrackPoint` per line, so a crash can at
/// worst lose a half-written last line (which is skipped when reading). Thread-safe; callbacks run on the caller's
/// thread of `append`.
public final class TrackStore: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()
    private var _settings: TrackSettings
    private var _last: TrackPoint?
    private var recent: [TrackPoint] = []
    private let recentWindow: TimeInterval
    private var observers: [UUID: @Sendable (TrackPoint) -> Void] = [:]

    /// - Parameters:
    ///   - directory: folder for the day files (created if needed).
    ///   - recentHours: how many hours of points to keep in memory for quick reads.
    public init(directory: URL, settings: TrackSettings = TrackSettings(), recentHours: Double = 24, now: Date = Date()) {
        self.directory = directory
        self._settings = settings
        self.recentWindow = recentHours * 3600
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Warm the in-memory window from disk so readers see today's track right after launch.
        let warm = readPoints(from: now.addingTimeInterval(-recentWindow), to: now.addingTimeInterval(3600))
        recent = warm
        _last = warm.last
    }

    public var settings: TrackSettings {
        get { lock.lock(); defer { lock.unlock() }; return _settings }
        set { lock.lock(); _settings = newValue; lock.unlock() }
    }

    /// The newest accepted point.
    public var last: TrackPoint? { lock.lock(); defer { lock.unlock() }; return _last }

    /// Adds a fix if it passes the filters (recording on, accurate enough, newer than the last one, and moved enough
    /// or enough time passed). Returns whether it was kept.
    @discardableResult
    public func append(_ p: TrackPoint) -> Bool {
        lock.lock()
        let s = _settings
        guard s.recording, p.lat.isFinite, p.lon.isFinite, abs(p.lat) <= 90, abs(p.lon) <= 180 else { lock.unlock(); return false }
        if let acc = p.accuracy, acc < 0 || acc > s.maxAccuracyMeters { lock.unlock(); return false }
        if let last = _last {
            let dt = p.time.timeIntervalSince(last.time)
            if dt <= 0 { lock.unlock(); return false }
            let moved = TrackMath.meters(last, p)
            let keep = (dt >= s.minSeconds && moved >= s.minMeters) || dt >= 60
            if !keep { lock.unlock(); return false }
        }
        _last = p
        recent.append(p)
        let cutoff = p.time.addingTimeInterval(-recentWindow)
        if let first = recent.first, first.time < cutoff { recent.removeAll { $0.time < cutoff } }
        write(p)
        let handlers = Array(observers.values)
        lock.unlock()
        for h in handlers { h(p) }
        return true
    }

    /// Points between two times, oldest first (from memory when possible, else from the day files).
    public func points(from start: Date, to end: Date) -> [TrackPoint] {
        lock.lock()
        if let first = recent.first, first.time <= start {
            let r = recent.filter { $0.time >= start && $0.time <= end }
            lock.unlock()
            return r
        }
        lock.unlock()
        return readPoints(from: start, to: end)
    }

    /// Calls `handler` for every new point. Keep the token; the observer is removed when you call `remove`.
    @discardableResult
    public func observe(_ handler: @escaping @Sendable (TrackPoint) -> Void) -> UUID {
        let id = UUID()
        lock.lock(); observers[id] = handler; lock.unlock()
        return id
    }

    public func removeObserver(_ id: UUID) {
        lock.lock(); observers[id] = nil; lock.unlock()
    }

    /// Days that have a track file ("yyyy-MM-dd", UTC), oldest first.
    public func days() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".jsonl") }.map { String($0.dropLast(6)) }.sorted()
    }

    /// Deletes day files older than `keepDays` (no-op when 0). Returns the days removed.
    @discardableResult
    public func prune(now: Date = Date()) -> [String] {
        let keep = settings.keepDays
        guard keep > 0 else { return [] }
        let oldest = Self.dayString(now.addingTimeInterval(-Double(keep) * 86400))
        var removed: [String] = []
        for d in days() where d < oldest {
            try? FileManager.default.removeItem(at: fileURL(day: d))
            removed.append(d)
        }
        return removed
    }

    /// Total size of the track files in bytes.
    public func sizeBytes() -> Int64 {
        days().reduce(Int64(0)) { sum, d in
            let size = (try? FileManager.default.attributesOfItem(atPath: fileURL(day: d).path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }

    // MARK: Files

    static func dayString(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func fileURL(day: String) -> URL { directory.appendingPathComponent("\(day).jsonl") }

    private func write(_ p: TrackPoint) {
        guard var line = try? JSONEncoder.chaseKitCompact.encode(p) else { return }
        line.append(0x0A)
        let url = fileURL(day: Self.dayString(p.time))
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
        } else {
            try? line.write(to: url)
        }
    }

    private func readPoints(from start: Date, to end: Date) -> [TrackPoint] {
        guard start <= end else { return [] }
        let first = Self.dayString(start), lastDay = Self.dayString(end)
        let dec = JSONDecoder.chaseKit
        var out: [TrackPoint] = []
        for d in days() where d >= first && d <= lastDay {
            guard let data = try? Data(contentsOf: fileURL(day: d)) else { continue }
            for line in data.split(separator: 0x0A) where !line.isEmpty {
                if let p = try? dec.decode(TrackPoint.self, from: Data(line)), p.time >= start, p.time <= end { out.append(p) }
            }
        }
        return out.sorted { $0.time < $1.time }
    }
}
