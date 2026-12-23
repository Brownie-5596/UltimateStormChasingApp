import Foundation
import ChaseKit
import StormRadioCore

/// What you know about a gas station. Your marks beat the data.
public struct StationMark: Codable, Hashable, Sendable {
    public enum Tag: String, Codable, CaseIterable, Identifiable, Sendable {
        case payAtPump, insideOnly, oldPumps, closed
        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .payAtPump: return "Pay at pump"
            case .insideOnly: return "Pay inside only"
            case .oldPumps: return "Old pumps"
            case .closed: return "Closed for good"
            }
        }

        public var systemImage: String {
            switch self {
            case .payAtPump: return "creditcard"
            case .insideOnly: return "figure.walk"
            case .oldPumps: return "clock.arrow.circlepath"
            case .closed: return "xmark.octagon"
            }
        }
    }

    public var tags: Set<Tag>
    public var note: String
    public var updated: Date
    /// Kept with the mark so it still makes sense if the station drops out of the data.
    public var name: String
    public var lat: Double
    public var lon: Double

    public init(tags: Set<Tag> = [], note: String = "", updated: Date = Date(), name: String, point: GeoPoint) {
        self.tags = tags; self.note = note; self.updated = updated; self.name = name; lat = point.lat; lon = point.lon
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }

    /// Pay at pump and pay inside only can't both be true.
    public mutating func toggle(_ t: Tag) {
        if tags.contains(t) { tags.remove(t); return }
        if t == .payAtPump { tags.remove(.insideOnly) }
        if t == .insideOnly { tags.remove(.payAtPump) }
        tags.insert(t)
    }
}

/// A safe place to stop that you saved.
public struct PullOff: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case shoulder, approach, lot, other
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .shoulder: return "Wide shoulder"
            case .approach: return "Field approach"
            case .lot: return "Parking lot"
            case .other: return "Other"
            }
        }
    }

    public var id: String
    public var created: Date
    public var lat: Double
    public var lon: Double
    public var name: String
    public var kind: Kind
    public var note: String
    /// File names in the photos folder.
    public var photos: [String]

    public init(id: String = UUID().uuidString, created: Date = Date(), point: GeoPoint, name: String = "", kind: Kind = .shoulder,
                note: String = "", photos: [String] = []) {
        self.id = id; self.created = created; lat = point.lat; lon = point.lon; self.name = name; self.kind = kind
        self.note = note; self.photos = photos
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
    public var title: String { name.isEmpty ? kind.title : name }
}

/// Your station marks and pull-off spots, in one file on the iPad (`Application Support/Places/mine.json`).
public final class MyPlacesStore: @unchecked Sendable {
    public struct Contents: Codable, Hashable, Sendable {
        public var stations: [String: StationMark]
        public var pullOffs: [PullOff]
        /// When you last tapped "I just filled up".
        public var filledUp: Date?

        public init(stations: [String: StationMark] = [:], pullOffs: [PullOff] = [], filledUp: Date? = nil) {
            self.stations = stations; self.pullOffs = pullOffs; self.filledUp = filledUp
        }
    }

    private let url: URL?
    private let lock = NSLock()
    private var _contents = Contents()
    /// The file was there but couldn't be read; it was set aside, not overwritten.
    public private(set) var setAside: URL?

    public init(url: URL?) {
        self.url = url
        guard let url, let data = try? Data(contentsOf: url) else { return }
        if let c = try? JSONDecoder.chaseKit.decode(Contents.self, from: data) {
            _contents = c
        } else {
            let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            if (try? FileManager.default.moveItem(at: url, to: aside)) != nil { setAside = aside }
        }
    }

    public static func defaultFolder() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Places", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        return dir
    }

    public var contents: Contents { lock.lock(); defer { lock.unlock() }; return _contents }

    /// Changes and saves. Returns false when saving failed.
    @discardableResult
    public func change(_ body: (inout Contents) -> Void) -> Bool {
        lock.lock()
        body(&_contents)
        let copy = _contents
        lock.unlock()
        guard let url else { return true }
        do {
            try JSONEncoder.chaseKit.encode(copy).write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    public func mark(_ id: String) -> StationMark? { lock.lock(); defer { lock.unlock() }; return _contents.stations[id] }

    /// Everything here as a chase export file: pull-offs as marks, plus all of it under `extras["places"]`.
    public func export(now: Date = Date(), app: String) -> ChaseExport {
        let c = contents
        let marks = c.pullOffs.map { p in
            ExportMark(id: p.id, time: p.created, lat: p.lat, lon: p.lon, label: "Pull-off: \(p.title)", note: p.note.isEmpty ? nil : p.note)
        }
        return ChaseExport(title: "My places", start: now, end: now, exportedAt: now, app: app, track: [], marks: marks,
                           extras: [PlacesInfo.moduleID: (try? JSONValue.from(c)) ?? .null])
    }
}
