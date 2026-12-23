import Foundation
import ChaseKit

/// Small state the chase log keeps between launches (timers, reminders, auto start).
public struct ChaseLogState: Codable, Equatable, Sendable {
    /// When the track came back inside the home area (for auto stop).
    public var backHomeSince: Date?
    /// After you end a chase by hand away from home, don't auto-start again until you've been home.
    public var suppressAutoStart: Bool
    public var fatigue: FatigueAdvisor
    /// "I'm outside" timer for the wind chill countdown.
    public var outsideSince: Date?
    public var outsideWindChillF: Double?
    public var outsideWindMph: Double?
    /// Last connection check (cell signal logger).
    public var lastSignalTime: Date?

    public init() {
        suppressAutoStart = false
        fatigue = FatigueAdvisor()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backHomeSince = c.value(.backHomeSince, nil)
        suppressAutoStart = c.value(.suppressAutoStart, false)
        fatigue = c.value(.fatigue, FatigueAdvisor())
        outsideSince = c.value(.outsideSince, nil)
        outsideWindChillF = c.value(.outsideWindChillF, nil)
        outsideWindMph = c.value(.outsideWindMph, nil)
        lastSignalTime = c.value(.lastSignalTime, nil)
    }
}

/// Where the chase log lives on disk (the app uses Documents/Chase Log, so it shows in the Files app):
/// `chases/<id>.json`, `marks.json`, `recoveries.json`, `gear.json`, `state.json`, `signal/<yyyy-MM-dd>.jsonl`, `photos/`.
public final class ChaseLogStore {
    public let root: URL
    private let fm = FileManager.default
    /// Files that exist but couldn't be read in full. They're set aside, never overwritten.
    private var damaged: Set<String> = []

    public init(root: URL) {
        self.root = root
        for d in [root, chasesDir, signalDir, photosDir] { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
    }

    public var chasesDir: URL { root.appendingPathComponent("chases", isDirectory: true) }
    public var signalDir: URL { root.appendingPathComponent("signal", isDirectory: true) }
    public var photosDir: URL { root.appendingPathComponent("photos", isDirectory: true) }
    var marksURL: URL { root.appendingPathComponent("marks.json") }
    var recoveriesURL: URL { root.appendingPathComponent("recoveries.json") }
    var gearURL: URL { root.appendingPathComponent("gear.json") }
    var stateURL: URL { root.appendingPathComponent("state.json") }

    // MARK: Chases

    public func loadChases() -> [ChaseRecord] {
        let files = (try? fm.contentsOfDirectory(at: chasesDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder.chaseKit.decode(ChaseRecord.self, from: $0) }
        }.sorted { $0.start > $1.start }
    }

    public func save(_ chase: ChaseRecord) {
        write(chase, to: chasesDir.appendingPathComponent("\(safe(chase.id)).json"))
    }

    public func delete(_ chase: ChaseRecord) {
        try? fm.removeItem(at: chasesDir.appendingPathComponent("\(safe(chase.id)).json"))
        for p in chase.photos { deletePhoto(p.fileName) }
    }

    // MARK: Marks, recoveries, gear, state

    public func loadMarks() -> [ChaseMark] { readList(ChaseMark.self, from: marksURL) ?? [] }
    public func saveMarks(_ marks: [ChaseMark]) { write(marks.sorted { $0.time < $1.time }, to: marksURL) }

    public func loadRecoveries() -> [RecoveryRecord] { readList(RecoveryRecord.self, from: recoveriesURL) ?? [] }
    public func saveRecoveries(_ list: [RecoveryRecord]) { write(list.sorted { $0.start > $1.start }, to: recoveriesURL) }

    /// The gear list (the starter kit the first time).
    public func loadGear() -> [GearItem] { readList(GearItem.self, from: gearURL) ?? GearItem.starterKit }
    public func saveGear(_ list: [GearItem]) { write(list, to: gearURL) }

    public func loadState() -> ChaseLogState { read(ChaseLogState.self, from: stateURL) ?? ChaseLogState() }
    public func saveState(_ s: ChaseLogState) { write(s, to: stateURL) }

    // MARK: Signal log

    public func append(_ s: SignalSample) {
        guard var line = try? JSONEncoder.chaseKitCompact.encode(s) else { return }
        line.append(0x0A)
        let url = signalDir.appendingPathComponent("\(Self.dayString(s.time)).jsonl")
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
        } else if !fm.fileExists(atPath: url.path) {
            try? line.write(to: url)
        }
    }

    public func signal(from start: Date, to end: Date) -> [SignalSample] {
        let first = Self.dayString(start), last = Self.dayString(end)
        let files = ((try? fm.contentsOfDirectory(atPath: signalDir.path)) ?? []).filter { $0.hasSuffix(".jsonl") }.sorted()
        var out: [SignalSample] = []
        for f in files {
            let day = String(f.dropLast(6))
            guard day >= first, day <= last, let data = try? Data(contentsOf: signalDir.appendingPathComponent(f)) else { continue }
            for line in data.split(separator: 0x0A) where !line.isEmpty {
                if let s = try? JSONDecoder.chaseKit.decode(SignalSample.self, from: Data(line)), s.time >= start, s.time <= end { out.append(s) }
            }
        }
        return out.sorted { $0.time < $1.time }
    }

    /// Adds samples from another device (skips ones already there).
    @discardableResult
    public func importSignal(_ samples: [SignalSample]) -> Int {
        guard let first = samples.map(\.time).min(), let last = samples.map(\.time).max() else { return 0 }
        let existing = signal(from: first, to: last)
        let merged = SignalLog.merge(samples, into: existing)
        let added = merged.count - existing.count
        guard added > 0 else { return 0 }
        // Rewrite the affected day files.
        for (day, list) in Dictionary(grouping: merged, by: { Self.dayString($0.time) }) {
            let url = signalDir.appendingPathComponent("\(day).jsonl")
            let others = (try? Data(contentsOf: url)).map { data in
                data.split(separator: 0x0A).compactMap { try? JSONDecoder.chaseKit.decode(SignalSample.self, from: Data($0)) }
                    .filter { $0.time < first || $0.time > last }
            } ?? []
            let all = (others + list).sorted { $0.time < $1.time }
            var data = Data()
            for s in all { if let l = try? JSONEncoder.chaseKitCompact.encode(s) { data.append(l); data.append(0x0A) } }
            try? data.write(to: url, options: .atomic)
        }
        return added
    }

    public func signalSizeBytes() -> Int64 {
        ((try? fm.contentsOfDirectory(at: signalDir, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: Photos

    public func photoURL(_ fileName: String) -> URL { photosDir.appendingPathComponent(safe(fileName)) }

    /// Saves photo data and returns its file name.
    public func savePhoto(_ data: Data, time: Date = Date(), ext: String = "jpg") -> String? {
        let name = "photo-\(Self.dayString(time))-\(UUID().uuidString.prefix(8)).\(ext)"
        do { try data.write(to: photoURL(name), options: .atomic); return name } catch { return nil }
    }

    public func deletePhoto(_ fileName: String) { try? fm.removeItem(at: photoURL(fileName)) }

    // MARK: Helpers

    static func dayString(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func safe(_ name: String) -> String {
        String(name.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." ? $0 : "_" })
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard fm.fileExists(atPath: url.path) else { return nil }
        if let data = try? Data(contentsOf: url), let v = try? JSONDecoder.chaseKit.decode(T.self, from: data) { return v }
        damaged.insert(url.path)
        return nil
    }

    /// One entry of a list; nil when that entry can't be read.
    private struct Entry<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// Reads a list entry by entry: one bad entry doesn't lose the rest.
    private func readList<T: Decodable>(_ type: T.Type, from url: URL) -> [T]? {
        guard let entries = read([Entry<T>].self, from: url) else { return nil }
        let good = entries.compactMap(\.value)
        if good.count < entries.count { damaged.insert(url.path) }
        return good
    }

    /// Before the first save over a file that couldn't be read in full, moves the old one aside
    /// ("marks.unreadable-20261223-013000-7F3A.json") so nothing is ever lost. False = it couldn't be moved: don't save over it.
    private func setAside(_ url: URL) -> Bool {
        guard damaged.contains(url.path) else { return true }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(url.deletingPathExtension().lastPathComponent).unreadable-\(f.string(from: Date()))-\(UUID().uuidString.prefix(4)).json"
        do { try fm.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(name)) } catch { return false }
        damaged.remove(url.path)
        return true
    }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder.chaseKit.encode(value), setAside(url) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
