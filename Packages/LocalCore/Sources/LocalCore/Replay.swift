import Foundation
import ChaseKit
import StormRadioCore

/// Every report the app has seen, kept on disk one file per day (`<yyyy-MM-dd UTC>.jsonl`, one report per line) so a
/// chase can be replayed afterwards. Not thread-safe: use it from one actor (the app uses it on the main actor).
public final class LocalHistory {
    public let directory: URL
    private var known: [String: Set<String>] = [:]

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func url(day: String) -> URL { directory.appendingPathComponent("\(day).jsonl") }

    private func ids(day: String) -> Set<String> {
        if let k = known[day] { return k }
        let s = Set(read(day: day).map(\.id))
        known[day] = s
        return s
    }

    /// Adds reports not saved yet (by id, on the day they were posted). Returns how many were new.
    @discardableResult
    public func append(_ reports: [LocalReport]) -> Int {
        var added = 0
        let enc = JSONEncoder.chaseKitCompact
        for (day, list) in Dictionary(grouping: reports, by: { Self.dayFormatter.string(from: $0.postedAt) }) {
            var have = ids(day: day)
            var lines = Data()
            for r in list where !have.contains(r.id) {
                guard var line = try? enc.encode(r) else { continue }
                line.append(0x0A)
                lines.append(line)
                have.insert(r.id)
                added += 1
            }
            known[day] = have
            guard !lines.isEmpty else { continue }
            let u = url(day: day)
            if let h = try? FileHandle(forWritingTo: u) {
                h.seekToEndOfFile()
                h.write(lines)
                try? h.close()
            } else {
                try? lines.write(to: u, options: .atomic)
            }
        }
        return added
    }

    func read(day: String) -> [LocalReport] {
        guard let data = try? Data(contentsOf: url(day: day)) else { return [] }
        let dec = JSONDecoder.chaseKit
        return data.split(separator: 0x0A).compactMap { try? dec.decode(LocalReport.self, from: Data($0)) }
    }

    /// Reports posted between two times, oldest first.
    public func reports(from: Date, to: Date) -> [LocalReport] {
        guard from <= to else { return [] }
        var out: [LocalReport] = []
        var day = from
        let cal: Calendar = {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = TimeZone(identifier: "UTC")!
            return c
        }()
        while day <= to.addingTimeInterval(86_400) {
            out += read(day: Self.dayFormatter.string(from: day))
            guard let next = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day)) else { break }
            day = next
        }
        var seen = Set<String>()
        return out.filter { $0.postedAt >= from && $0.postedAt <= to && seen.insert($0.id).inserted }.sorted { $0.postedAt < $1.postedAt }
    }

    /// Days with saved reports, newest first ("2026-05-14").
    public func days() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".jsonl") }.map { String($0.dropLast(6)) }.sorted(by: >)
    }

    /// Deletes days older than `keepDays` (0 = keep everything).
    public func prune(keepDays: Int, now: Date = Date()) {
        guard keepDays > 0 else { return }
        let cutoff = Self.dayFormatter.string(from: now.addingTimeInterval(-Double(keepDays) * 86_400))
        for d in days() where d < cutoff {
            try? FileManager.default.removeItem(at: url(day: d))
            known[d] = nil
        }
    }

    public func sizeBytes() -> Int {
        days().reduce(0) { sum, d in
            sum + ((try? FileManager.default.attributesOfItem(atPath: url(day: d).path)[.size] as? Int) ?? 0)
        }
    }
}

/// Scrubbing through what was reported during a chase.
public struct LocalReplay: Sendable {
    public var start: Date
    public var end: Date
    /// Groups (merged the same way as the live feed), oldest first.
    public var clusters: [LocalCluster]

    public init(reports: [LocalReport], start: Date, end: Date, merger: LocalMerger = LocalMerger()) {
        self.start = start
        self.end = max(start, end)
        clusters = merger.merge(reports.filter { $0.postedAt >= start && $0.postedAt <= end }).sorted { $0.firstAt < $1.firstAt }
    }

    /// The time at a slider position 0…1.
    public func time(at fraction: Double) -> Date {
        start.addingTimeInterval(end.timeIntervalSince(start) * min(1, max(0, fraction)))
    }

    /// Groups reported by `time`. With `trailMinutes` > 0 only those first reported in the last that many minutes.
    public func visible(at time: Date, trailMinutes: Double = 0) -> [LocalCluster] {
        clusters.filter { c in
            c.firstAt <= time && (trailMinutes <= 0 || time.timeIntervalSince(c.firstAt) <= trailMinutes * 60)
        }
    }

    /// How many groups were first reported in each of `buckets` equal slices (for the bar under the slider), with the
    /// highest urgency in each slice.
    public func histogram(buckets: Int) -> [(count: Int, urgency: LocalUrgency)] {
        let n = max(1, buckets)
        var out = Array(repeating: (count: 0, urgency: LocalUrgency.low), count: n)
        let span = max(1, end.timeIntervalSince(start))
        for c in clusters {
            let i = min(n - 1, max(0, Int(c.firstAt.timeIntervalSince(start) / span * Double(n))))
            out[i].count += 1
            out[i].urgency = max(out[i].urgency, c.urgency.level)
        }
        return out
    }
}
