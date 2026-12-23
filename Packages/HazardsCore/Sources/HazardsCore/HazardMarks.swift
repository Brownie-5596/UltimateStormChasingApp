import Foundation
import StormRadioCore

/// "Muddy here" or "water over the road here", marked by you.
public struct HazardMark: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case muddy, flooded
        public var title: String { self == .muddy ? "Muddy here" : "Water over the road here" }
        public var symbol: String { self == .muddy ? "circle.dotted" : "water.waves" }
    }

    public var id: String
    public var kind: Kind
    public var point: GeoPoint
    public var at: Date

    public init(id: String = UUID().uuidString, kind: Kind, point: GeoPoint, at: Date) { self.id = id; self.kind = kind; self.point = point; self.at = at }
}

/// Your marks, in one file on the iPad only.
public final class HazardMarks: @unchecked Sendable {
    private let url: URL?
    private let lock = NSLock()
    private var list: [HazardMark] = []

    public init(url: URL?) {
        self.url = url
        if let url, let d = try? Data(contentsOf: url), let l = try? JSONDecoder().decode([HazardMark].self, from: d) { list = l }
    }

    public var all: [HazardMark] { lock.lock(); defer { lock.unlock() }; return list }

    /// False when it couldn't be saved.
    @discardableResult public func add(_ m: HazardMark) -> Bool { change { $0.removeAll { $0.id == m.id }; $0.append(m) } }
    @discardableResult public func remove(_ id: String) -> Bool { change { $0.removeAll { $0.id == id } } }

    private func change(_ f: (inout [HazardMark]) -> Void) -> Bool {
        lock.lock(); defer { lock.unlock() }
        f(&list)
        guard let url else { return true }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(list).write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    /// Hours since the newest mark of a kind within `miles`.
    public func hours(_ kind: HazardMark.Kind, near p: GeoPoint, miles: Double, now: Date) -> Double? {
        all.filter { $0.kind == kind && $0.at <= now && Geo.distanceMiles($0.point, p) <= miles }.map { now.timeIntervalSince($0.at) / 3600 }.min()
    }
}
