import Foundation
import StormRadioCore

/// What the hazard layers (spec 08: closures, mud, flooding, winter road conditions) tell the router. Spec 08's module
/// fills one in through `RoadHazardProviding`; until it does, every kind is "not checked" and each route says so.
public struct RoadHazards: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case closures, mud, flooding, winter

        /// "road closures", as in "Couldn't check road closures".
        public var words: String {
            switch self {
            case .closures: return "road closures"
            case .mud: return "mud on dirt roads"
            case .flooding: return "flooded roads"
            case .winter: return "snow and ice on roads"
            }
        }
    }

    /// How much one kind of hazard can be trusted right now.
    public enum Check: Hashable, Sendable {
        /// Complete and current for the whole area asked about.
        case current(asOf: Date)
        /// Known, but from an old download: things may have changed.
        case old(asOf: Date)
        /// Part of it is missing ("South Dakota didn't load").
        case partial(asOf: Date, missing: String)
        case notChecked(why: String?)

        public var isCurrent: Bool { if case .current = self { return true } else { return false } }
    }

    /// One bad stretch, place or area.
    public struct Item: Hashable, Sendable, Identifiable {
        public enum Effect: Hashable, Sendable {
            /// Never routed over.
            case blocks
            /// Drive time multiplied by this (at least 1).
            case slows(Double)
            /// Only mentioned.
            case mention
        }

        public var id: String
        public var kind: Kind
        public var effect: Effect
        /// "Closed: US 81 near Grafton".
        public var title: String
        /// The stretch of road, along the road itself.
        public var lines: [[GeoPoint]]
        /// Areas: every road with a part inside.
        public var areas: [GeoPolygon]
        /// A single spot: the nearest road.
        public var point: GeoPoint?
        /// OpenStreetMap way, when known (your own marks).
        public var wayID: Int64?
        /// Which road the report is about, when it says. With it, only that road is touched. Nil = whatever road is at
        /// the place.
        public var road: Road?

        public init(id: String, kind: Kind, effect: Effect, title: String, lines: [[GeoPoint]] = [], areas: [GeoPolygon] = [],
                    point: GeoPoint? = nil, wayID: Int64? = nil, road: Road? = nil) {
            self.id = id
            self.kind = kind
            self.effect = effect
            self.title = title
            self.lines = lines
            self.areas = areas
            self.point = point
            self.wayID = wayID
            self.road = road
        }
    }

    /// The road a report names.
    public struct Road: Hashable, Sendable {
        /// "US77", "NE32" (see `RoadKeys`); nil for streets, county roads and reports without a road.
        public var key: String?
        /// As the report writes it.
        public var name: String?
        /// The one direction it's about, degrees; nil = both, or not said.
        public var direction: Double?

        public init(key: String? = nil, name: String? = nil, direction: Double? = nil) {
            self.key = key
            self.name = name
            self.direction = direction
        }
    }

    public var checks: [Kind: Check]
    public var items: [Item]
    /// Where was looked. Past it nothing is known, and a route that goes there says so. Nil = the source didn't say.
    public var area: Area?

    public struct Area: Hashable, Sendable {
        public var center: GeoPoint
        public var miles: Double
        public init(center: GeoPoint, miles: Double) { self.center = center; self.miles = miles }
    }

    public init(checks: [Kind: Check] = [:], items: [Item] = [], area: Area? = nil) {
        self.checks = checks
        self.items = items
        self.area = area
    }

    /// Nothing is known (spec 08 isn't there, or nothing downloaded).
    public static let unknown = RoadHazards()

    public func check(_ kind: Kind) -> Check { checks[kind] ?? .notChecked(why: nil) }

    /// Several sources together. For one kind, the least trustworthy check wins.
    public func merged(with other: RoadHazards) -> RoadHazards {
        func rank(_ c: Check) -> Int {
            switch c {
            case .current: return 0
            case .old: return 1
            case .partial: return 2
            case .notChecked: return 3
            }
        }
        return RoadHazards(checks: checks.merging(other.checks) { rank($0) >= rank($1) ? $0 : $1 }, items: items + other.items,
                           area: area.flatMap { a in other.area.map { a.miles <= $0.miles ? a : $0 } } ?? area ?? other.area)
    }

    /// Plain sentences about what couldn't be checked or is old, for the screen. Empty only when everything asked about
    /// was checked and current.
    public func gaps(now: Date, kinds: [Kind]) -> [String] {
        kinds.compactMap { k in
            switch check(k) {
            case .current: return nil
            case .old(let d): return "Old information about \(k.words): \(RouteWords.ago(now.timeIntervalSince(d)))."
            case .partial(_, let missing): return "Only part of the information about \(k.words): \(missing)."
            case .notChecked(let why): return "Not checked: \(k.words)" + (why.map { " (\($0))" } ?? "") + "."
            }
        }
    }
}

/// Spec 08's module (or anything else that knows about bad roads) implements this, and registers it with the app's
/// `MapToolsCenter.shared.hazardSources`.
public protocol RoadHazardProviding: Sendable {
    func roadHazards(near point: GeoPoint, miles: Double, now: Date) async -> RoadHazards
}

/// Which roads you're willing to drive and how fast you drive them.
public struct RoadRules: Codable, Hashable, Sendable {
    public enum Dirt: String, Codable, CaseIterable, Sendable {
        /// Only when a current check says it isn't muddy. Unknown = last resort, and it's said.
        case whenDry
        case always, never
    }

    public var dirt: Dirt
    public var minimumMaintenance: Bool
    public var gravelMPH: Double
    public var dirtMPH: Double
    /// Roads whose surface nobody recorded.
    public var unknownMPH: Double
    /// Extra seconds at a busy railroad crossing (a train may be on it).
    public var busyRailSeconds: Double

    public init(dirt: Dirt = .whenDry, minimumMaintenance: Bool = false, gravelMPH: Double = 40, dirtMPH: Double = 25,
                unknownMPH: Double = 30, busyRailSeconds: Double = 120) {
        self.dirt = dirt
        self.minimumMaintenance = minimumMaintenance
        self.gravelMPH = gravelMPH
        self.dirtMPH = dirtMPH
        self.unknownMPH = unknownMPH
        self.busyRailSeconds = busyRailSeconds
    }
}

public enum RouteWords {
    public static func ago(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "at an unknown time" }
        let m = Int(max(0, seconds) / 60)
        if m < 1 { return "just now" }
        if m < 60 { return "\(m) min ago" }
        if m < 48 * 60 { return "\(m / 60) hr \(m % 60) min ago" }
        return "\(m / 1440) days ago"
    }

    /// "0.4 mi", "12 mi".
    public static func miles(_ m: Double) -> String { !m.isFinite ? "an unknown distance" : m < 9.95 ? String(format: "%.1f mi", m) : "\(Int(m.rounded())) mi" }

    public static func minutes(_ s: Double) -> String {
        guard s.isFinite else { return "an unknown time" }
        let m = max(1, Int((s / 60).rounded(.up)))
        return m < 60 ? "\(m) min" : "\(m / 60) hr \(m % 60) min"
    }
}
