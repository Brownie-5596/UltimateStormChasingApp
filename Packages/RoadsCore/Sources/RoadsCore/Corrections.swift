import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// A road the owner marked ("this is gravel", "closed"), or a surface the iPad's motion suggested.
public struct RoadCorrection: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable, Identifiable {
        case paved, gravel, dirt, minmaint, trail, wet, closed, open

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .paved: return "Paved"
            case .gravel: return "Gravel"
            case .dirt: return "Dirt"
            case .minmaint: return "Minimum maintenance"
            case .trail: return "4WD trail"
            case .wet: return "Impassable when wet"
            case .closed: return "Closed"
            case .open: return "Open again (not closed)"
            }
        }

        public var systemImage: String {
            switch self {
            case .paved: return "road.lanes"
            case .gravel, .dirt: return "circle.grid.3x3.fill"
            case .minmaint, .trail: return "exclamationmark.octagon"
            case .wet: return "drop.fill"
            case .closed: return "xmark.octagon.fill"
            case .open: return "checkmark.circle.fill"
            }
        }

        /// The surface it sets, for surface kinds.
        public var roadClass: RoadClass? {
            switch self {
            case .paved: return .paved
            case .gravel: return .gravel
            case .dirt: return .dirt
            case .minmaint: return .minmaint
            case .trail: return .trail
            default: return nil
            }
        }

        public var color: String {
            if let c = roadClass { return c.color }
            switch self {
            case .wet: return "#A2845E"
            case .closed: return "#FF3B30"
            default: return "#34C759"
            }
        }
    }

    public enum Source: String, Codable, Sendable {
        /// Marked by hand on the map.
        case you
        /// Guessed from the iPad's motion while driving (a suggestion until accepted).
        case sensor
    }

    public var id: String
    public var created: Date
    public var point: GeoPoint
    public var kind: Kind
    /// OpenStreetMap way id of the tapped road (from the roads layer), if known.
    public var wayID: Int64?
    /// The tapped road piece's id in the downloaded file (to recolor it on the map).
    public var edgeID: Int?
    public var roadName: String?
    /// What the map said before.
    public var mapClass: RoadClass?
    public var note: String
    public var state: String?
    public var source: Source
    /// Suggestions from the sensor start not accepted; your own marks are accepted.
    public var accepted: Bool
    /// Sensor suggestions: how long the stretch was (miles).
    public var lengthMiles: Double?

    public init(id: String = UUID().uuidString, created: Date = Date(), point: GeoPoint, kind: Kind, wayID: Int64? = nil,
                edgeID: Int? = nil, roadName: String? = nil, mapClass: RoadClass? = nil, note: String = "",
                state: String? = nil, source: Source = .you, accepted: Bool = true, lengthMiles: Double? = nil) {
        self.id = id
        self.created = created
        self.point = point
        self.kind = kind
        self.wayID = wayID
        self.edgeID = edgeID
        self.roadName = roadName
        self.mapClass = mapClass
        self.note = note
        self.state = state
        self.source = source
        self.accepted = accepted
        self.lengthMiles = lengthMiles
    }

    public var isSuggestion: Bool { source == .sensor && !accepted }
}

/// The owner's corrections, kept in one JSON file (works offline), exported as GeoJSON for the data factory
/// (data/pipelines/roads/corrections/).
public final class RoadCorrectionStore: @unchecked Sendable {
    private let url: URL?
    private let lock = NSLock()
    private var items: [RoadCorrection] = []

    public init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder.chaseKit.decode([RoadCorrection].self, from: data) {
            items = list
        }
    }

    /// `Application Support/Roads/corrections.json`.
    public static func defaultURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Roads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("corrections.json")
    }

    public var all: [RoadCorrection] { lock.lock(); defer { lock.unlock() }; return items.sorted { $0.created > $1.created } }
    public var marks: [RoadCorrection] { all.filter { !$0.isSuggestion } }
    public var suggestions: [RoadCorrection] { all.filter(\.isSuggestion) }

    public func add(_ c: RoadCorrection) {
        lock.lock()
        items.removeAll { $0.id == c.id }
        items.append(c)
        lock.unlock()
        save()
    }

    public func remove(_ id: String) {
        lock.lock()
        items.removeAll { $0.id == id }
        lock.unlock()
        save()
    }

    public func removeAll(where match: (RoadCorrection) -> Bool) {
        lock.lock()
        items.removeAll(where: match)
        lock.unlock()
        save()
    }

    public func accept(_ id: String, as kind: RoadCorrection.Kind? = nil) {
        lock.lock()
        if let i = items.firstIndex(where: { $0.id == id }) {
            items[i].accepted = true
            if let kind { items[i].kind = kind }
        }
        lock.unlock()
        save()
    }

    private func save() {
        guard let url else { return }
        let list = all
        if let data = try? JSONEncoder.chaseKit.encode(list) { try? data.write(to: url, options: .atomic) }
    }

    // MARK: Map, alerts, export

    /// Points for the "My road fixes" layer (suggestions drawn hollow).
    public func geoJSON() -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        for c in all {
            b.point(c.point, id: c.id, properties: [
                "id": .string(c.id), "kind": .string(c.kind.rawValue), "title": .string(c.kind.title),
                "color": .string(c.kind.color), "suggested": .bool(c.isSuggestion), "note": .string(c.note),
                "road": .string(c.roadName ?? ""),
            ])
        }
        return b
    }

    /// Corrected road pieces for recoloring: (edge id, way id, class).
    public func overrides() -> [(edge: Int, way: Int64, cls: RoadClass)] {
        marks.compactMap { c in
            guard let e = c.edgeID, let w = c.wayID, let cls = c.kind.roadClass else { return nil }
            return (e, w, cls)
        }
    }

    /// Your closed / impassable-when-wet / minimum-maintenance marks as things on the road ahead.
    public func aheadItems() -> [AheadItem] {
        marks.compactMap { c in
            switch c.kind {
            case .closed: return AheadItem(kind: .closed, point: c.point, bearing: nil, flags: AheadItem.bothWays, text: c.roadName)
            case .wet: return AheadItem(kind: .wet, point: c.point, bearing: nil, flags: AheadItem.bothWays, text: c.roadName)
            case .minmaint, .trail:
                return AheadItem(kind: .minmaint, point: c.point, bearing: nil, flags: AheadItem.bothWays,
                                 value: RoadClass.pipelineOrder.firstIndex(of: c.kind.roadClass ?? .minmaint) ?? 4, text: c.roadName)
            default: return nil
            }
        }
    }

    /// The file for data/pipelines/roads/corrections/ (accepted marks only).
    public func exportGeoJSON(now: Date = Date()) -> Data {
        var features: [JSONValue] = []
        for c in marks {
            var props: [String: JSONValue] = [
                "kind": .string(c.kind.rawValue), "created": .string(ISO8601.string(c.created)), "note": .string(c.note),
                "source": .string(c.source.rawValue),
            ]
            if let w = c.wayID { props["way"] = .int(Int(w)) }
            if let s = c.state { props["state"] = .string(s) }
            if let n = c.roadName { props["road"] = .string(n) }
            if let m = c.mapClass { props["was"] = .string(m.rawValue) }
            features.append(["type": "Feature", "properties": .object(props),
                             "geometry": ["type": "Point", "coordinates": [.number(c.point.lon), .number(c.point.lat)]]])
        }
        let fc: JSONValue = ["type": "FeatureCollection", "exported": .string(ISO8601.string(now)), "features": .array(features)]
        return (try? JSONEncoder.chaseKit.encode(fc)) ?? Data()
    }
}
