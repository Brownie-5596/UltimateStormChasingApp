import Foundation
import StormRadioCore

/// One core you drove into or stood under: what really fell, and what radar thought.
public struct CoreSample: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var time: Date
    public var point: GeoPoint?
    /// "3 E Ames", typed or looked up.
    public var place: String
    /// Largest hail measured, inches. 0 = no hail.
    public var hailInches: Double
    /// Measured with a ruler or calipers, not judged by eye.
    public var measured: Bool
    public var damage: String
    public var notes: String
    /// Photo file names.
    public var photos: [String]
    /// Radar's largest estimate (MESH) for the storm over you from 10 minutes before to 5 after. Nil until it's looked up,
    /// or when no storm was over you.
    public var radarInches: Double?
    public var radarTime: Date?
    /// The lookup was done (radarInches nil then means radar had no storm there).
    public var radarChecked: Bool

    public init(id: String = UUID().uuidString, time: Date, point: GeoPoint?, place: String = "", hailInches: Double, measured: Bool = true,
                damage: String = "", notes: String = "", photos: [String] = [], radarInches: Double? = nil, radarTime: Date? = nil,
                radarChecked: Bool = false) {
        self.id = id
        self.time = time
        self.point = point
        self.place = place
        self.hailInches = hailInches
        self.measured = measured
        self.damage = damage
        self.notes = notes
        self.photos = photos
        self.radarInches = radarInches
        self.radarTime = radarTime
        self.radarChecked = radarChecked
    }

    // MARK: Radar at that time and place

    static let before: TimeInterval = 10 * 60, after: TimeInterval = 5 * 60

    /// Fills in the radar estimate from scans. Only counts as checked when they cover the time: at least one within 3
    /// minutes of it.
    public mutating func compare(with scans: [CoreScan]) {
        guard let point else { return }
        let used = scans.filter { $0.time >= time.addingTimeInterval(-Self.before) && $0.time <= time.addingTimeInterval(Self.after) }
        guard used.contains(where: { abs($0.time.timeIntervalSince(time)) <= 180 }) else { return }
        var best: (inches: Double, time: Date)?
        for s in used {
            for c in s.storms where c.miles(to: point, at: s.time) <= 1 {
                if let m = c.mesh, m > best?.inches ?? -1 { best = (m, s.time) }
            }
        }
        radarInches = best?.inches
        radarTime = best?.time
        radarChecked = true
    }

    /// NOAA keeps every scan since 2020 here, by UTC day. One address per 10 minutes needed.
    public func archiveListings() -> [URL] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        var out: [URL] = []
        var t = time.addingTimeInterval(-Self.before)
        while t <= time.addingTimeInterval(Self.after + 599) {
            f.dateFormat = "yyyyMMdd"
            let day = f.string(from: t)
            f.dateFormat = "HHmm"
            let u = URL(string: "\(Self.archive)?list-type=2&prefix=ProbSevere/\(day)/MRMS_PROBSEVERE_\(day)_\(f.string(from: t).prefix(3))")!
            if !out.contains(u) { out.append(u) }
            t += 600
        }
        return out
    }

    static let archive = "https://noaa-mrms-pds.s3.amazonaws.com/"

    /// The archive files to download: about every 5 minutes around the time.
    public func archiveFiles(listings: [Data]) -> [URL] {
        var all: [(key: String, time: Date)] = []
        for d in listings {
            for part in (String(data: d, encoding: .utf8) ?? "").components(separatedBy: "<Key>").dropFirst() {
                let key = String(part.prefix { $0 != "<" })
                if let r = key.range(of: "MRMS_PROBSEVERE_", options: .backwards), key.hasSuffix(".json"), let t = CoreFeed.date(String(key[r.upperBound...])) { all.append((key, t)) }
            }
        }
        var out: [URL] = []
        for off in [-10.0, -5, 0, 5] {
            let at = time.addingTimeInterval(off * 60)
            if let f = all.min(by: { abs($0.time.timeIntervalSince(at)) < abs($1.time.timeIntervalSince(at)) }), abs(f.time.timeIntervalSince(at)) <= 180,
               let u = URL(string: Self.archive + f.key), !out.contains(u) { out.append(u) }
        }
        return out
    }
}

/// How far off radar's hail size has been where you've sampled. For information only: it never lowers a verdict.
public struct SampleSummary: Hashable, Sendable {
    /// Samples with both a hail size and a radar estimate.
    public var count: Int
    /// Radar minus measured, inches: the middle one.
    public var middleMiss: Double
    public var ranHigh: Int
    public var ranLow: Int
    /// Biggest hail that radar called much smaller.
    public var worstLow: CoreSample?

    public init?(_ samples: [CoreSample]) {
        let both = samples.compactMap { s in s.radarInches.map { (s, $0 - s.hailInches) } }
        guard !both.isEmpty else { return nil }
        count = both.count
        let d = both.map(\.1).sorted()
        middleMiss = d.count % 2 == 1 ? d[d.count / 2] : (d[d.count / 2 - 1] + d[d.count / 2]) / 2
        // Within a quarter inch counts as right.
        ranHigh = d.filter { $0 > 0.25 }.count
        ranLow = d.filter { $0 < -0.25 }.count
        worstLow = both.filter { $0.1 < -0.25 }.min { $0.1 < $1.1 }?.0
    }

    public var lines: [String] {
        var l = ["\(count) \(count == 1 ? "sample" : "samples") with a radar estimate: it ran high in \(ranHigh), low in \(ranLow), and was within a quarter inch in \(count - ranHigh - ranLow)."]
        if count >= 5 {
            l.append(abs(middleMiss) < 0.13 ? "Typically about right." : "Typically \(HailWords.inches(abs(middleMiss))) too \(middleMiss > 0 ? "big" : "small").")
        } else { l.append("Too few to say what's typical. Five or more will show it.") }
        if let w = worstLow, let r = w.radarInches { l.append("Worst surprise: \(HailWords.inches(w.hailInches)) hail when radar said \(HailWords.inches(r)).") }
        return l
    }
}

/// The sample log on disk: `samples.json` and a `photos` folder.
public final class SampleStore: @unchecked Sendable {
    public let root: URL
    private let lock = NSLock()

    public init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("photos"), withIntermediateDirectories: true)
    }

    private var file: URL { root.appendingPathComponent("samples.json") }
    public func photoURL(_ name: String) -> URL { root.appendingPathComponent("photos").appendingPathComponent(name) }

    public struct Loaded: Sendable {
        /// Newest first.
        public var samples: [CoreSample] = []
        /// What went wrong, to show. Nil when everything was read.
        public var problem: String?
    }
    public struct NotRead: LocalizedError { public var errorDescription: String? { "The samples you already have couldn't be read, so nothing was written over them. Close the app and open it again." } }

    /// False while there's a file that couldn't be read: writing would lose it.
    private var canSave = true

    /// One bad sample doesn't hide the others, and what can't be read is kept, never overwritten.
    public func load() -> Loaded {
        lock.lock(); defer { lock.unlock() }
        canSave = true
        guard FileManager.default.fileExists(atPath: file.path) else { return Loaded() }
        guard let d = try? Data(contentsOf: file) else {
            canSave = false
            return Loaded(problem: "Your sample log couldn't be read right now. Nothing was deleted. Close the app and open it again.")
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let s = try? dec.decode([CoreSample].self, from: d) { return Loaded(samples: s.sorted { $0.time > $1.time }) }
        let all = (try? JSONSerialization.jsonObject(with: d) as? [Any]) ?? []
        let good = all.compactMap { x -> CoreSample? in
            guard JSONSerialization.isValidJSONObject(x), let one = try? JSONSerialization.data(withJSONObject: x) else { return nil }
            return try? dec.decode(CoreSample.self, from: one)
        }.sorted { $0.time > $1.time }
        // Keep the original beside it, then go on with the readable ones.
        let copy = root.appendingPathComponent("samples-unreadable-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4)).json")
        do { try d.write(to: copy, options: .atomic); try write(good) } catch { canSave = false }
        return Loaded(samples: good, problem: all.isEmpty ? "Your sample log was damaged and couldn't be read. The file was kept as \(copy.lastPathComponent)."
                      : "\(all.count - good.count) of \(all.count) samples couldn't be read. The original file was kept as \(copy.lastPathComponent).")
    }

    public func save(_ s: [CoreSample]) throws {
        lock.lock(); defer { lock.unlock() }
        guard canSave else { throw NotRead() }
        try write(s)
    }

    private func write(_ s: [CoreSample]) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(s).write(to: file, options: .atomic)
    }

    public func savePhoto(_ d: Data) -> String? {
        let name = UUID().uuidString + ".jpg"
        return (try? d.write(to: photoURL(name), options: .atomic)) == nil ? nil : name
    }

    public func deletePhoto(_ name: String) { try? FileManager.default.removeItem(at: photoURL(name)) }
}
