import Foundation
import StormRadioCore

/// The six chase states with a 511 feed.
public enum HazardState: String, Codable, CaseIterable, Sendable, Identifiable {
    case nd = "ND", ne = "NE", sd = "SD", mn = "MN", ia = "IA", ks = "KS"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .nd: return "North Dakota"
        case .ne: return "Nebraska"
        case .sd: return "South Dakota"
        case .mn: return "Minnesota"
        case .ia: return "Iowa"
        case .ks: return "Kansas"
        }
    }

    /// Rough outline box, only for "is this state in the map view".
    public var box: (south: Double, west: Double, north: Double, east: Double) {
        switch self {
        case .nd: return (45.93, -104.05, 49.0, -96.55)
        case .ne: return (39.99, -104.06, 43.01, -95.3)
        case .sd: return (42.48, -104.06, 45.95, -96.43)
        case .mn: return (43.49, -97.24, 49.39, -89.48)
        case .ia: return (40.37, -96.64, 43.51, -90.14)
        case .ks: return (36.99, -102.06, 40.01, -94.58)
        }
    }

    /// The state's own road report page.
    public var website: URL {
        switch self {
        case .nd: return URL(string: "https://travel.dot.nd.gov/")!
        case .ne: return URL(string: "https://511.nebraska.gov/")!
        case .sd: return URL(string: "https://www.sd511.org/")!
        case .mn: return URL(string: "https://511mn.org/")!
        case .ia: return URL(string: "https://511ia.org/")!
        case .ks: return URL(string: "https://www.kandrive.gov/")!
        }
    }

    /// States in a map view.
    public static func inView(south: Double, west: Double, north: Double, east: Double) -> [HazardState] {
        allCases.filter { $0.box.south < north && $0.box.north > south && $0.box.west < east && $0.box.east > west }
    }

    /// States within `miles` of a point (from the county centers, so a little generous at borders).
    public static func near(_ p: GeoPoint, miles: Double) -> [HazardState] {
        let found = Set(CountyDirectory.within(miles: miles + 20, of: p).map(\.county.state))
        return allCases.filter { found.contains($0.rawValue) }
    }
}

/// How the road surface is reported, best to worst.
public enum RoadCondition: Int, Codable, Comparable, Sendable, CaseIterable {
    case unknown = -1
    case normal = 0, wet, partlyCovered, covered, ice, noTravel, closed

    public static func < (a: RoadCondition, b: RoadCondition) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .unknown: return "Not reported"
        case .normal: return "Normal"
        case .wet: return "Wet"
        case .partlyCovered: return "Partly covered (snow or slush)"
        case .covered: return "Snow covered"
        case .ice: return "Ice or slick spots"
        case .noTravel: return "No travel advised"
        case .closed: return "Closed"
        }
    }

    public var color: String {
        switch self {
        case .unknown: return "#8E8E93"
        case .normal: return "#34C759"
        case .wet: return "#5AC8FA"
        case .partlyCovered: return "#0A84FF"
        case .covered: return "#AF52DE"
        case .ice: return "#FF4FA3"
        case .noTravel: return "#B00020"
        case .closed: return "#FF3B30"
        }
    }
}

public enum RoadReportKind: String, Codable, Sendable {
    /// Closed, blocked or impassable.
    case closed
    /// "No travel advised" on a road, or over an area.
    case noTravel
    /// Only a ramp is closed.
    case ramp
    case crash
    /// Stalled, slid off, in the ditch, jackknifed.
    case stuck
    /// Any other incident worth knowing (debris, severe weather…).
    case incident
    /// A stretch of road with its surface condition.
    case condition
}

/// One thing a state's 511 says about a road.
public struct RoadReport: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var state: HazardState
    public var kind: RoadReportKind
    public var condition: RoadCondition
    /// The report mentions ice, frost or slippery spots.
    public var ice: Bool
    /// The report mentions blowing snow or poor visibility.
    public var lowVisibility: Bool
    /// "US 77", "I-29".
    public var route: String?
    /// Direction the report applies to (degrees), nil = both or not said.
    public var direction: Double?
    public var title: String
    /// "Between US 275 (near Winslow) and NE 32 (near Oakland)".
    public var place: String?
    public var detail: String?
    /// When the state last changed this report (nil = the feed doesn't say).
    public var updated: Date?
    /// When it begins, if that's given.
    public var starts: Date?
    public var lines: [[GeoPoint]]
    /// Outlines, for "no travel advised" areas.
    public var areas: [GeoPolygon]
    public var point: GeoPoint?

    public init(id: String, state: HazardState, kind: RoadReportKind, condition: RoadCondition = .unknown, ice: Bool = false,
                lowVisibility: Bool = false, route: String? = nil, direction: Double? = nil, title: String, place: String? = nil,
                detail: String? = nil, updated: Date? = nil, starts: Date? = nil, lines: [[GeoPoint]] = [],
                areas: [GeoPolygon] = [], point: GeoPoint? = nil) {
        self.id = id
        self.state = state
        self.kind = kind
        self.condition = condition
        self.ice = ice
        self.lowVisibility = lowVisibility
        self.route = route
        self.direction = direction
        self.title = title
        self.place = place
        self.detail = detail
        self.updated = updated
        self.starts = starts
        self.lines = lines
        self.areas = areas
        self.point = point
    }

    public var routeKey: String? { route.flatMap { RoadText.routeKey($0, state: state) } }

    /// Announced but not in effect yet.
    public func isPlanned(now: Date) -> Bool { starts.map { $0 > now.addingTimeInterval(300) } ?? false }

    /// A spot to put an icon on: its own point, else the middle of its longest line, else the middle of its area.
    public var marker: GeoPoint? {
        if let point { return point }
        if let l = lines.max(by: { $0.count < $1.count }), !l.isEmpty { return l[l.count / 2] }
        return areas.isEmpty ? nil : Geo.centroid(GeoShape(polygons: areas))
    }
}

/// What one state's feed gave us, kept (and saved) until the next good download.
public struct StateRoads: Codable, Hashable, Sendable {
    public var state: HazardState
    public var reports: [RoadReport]
    /// When we last downloaded it successfully.
    public var checked: Date
    /// When the state's own files were last written, if it says.
    public var sourceTime: Date?
    /// From Iowa DOT's copy because the state's own feed failed: conditions only, so closures may be missing.
    public var backup: Bool
    /// Part of the feed failed ("crash list didn't load").
    public var missing: [String]
    /// "No travel advised: Rosebud Reservation": in the feed, but with no place the map can draw.
    public var undrawn: [String]?
    /// Rest areas the state's alerts call closed.
    public var closedStops: [GeoPoint]?

    public init(state: HazardState, reports: [RoadReport], checked: Date, sourceTime: Date? = nil, backup: Bool = false,
                missing: [String] = [], undrawn: [String] = [], closedStops: [GeoPoint] = []) {
        self.state = state
        self.reports = reports
        self.checked = checked
        self.sourceTime = sourceTime
        self.backup = backup
        self.missing = missing
        self.undrawn = undrawn.isEmpty ? nil : undrawn
        self.closedStops = closedStops.isEmpty ? nil : closedStops
    }
}

/// Is what we show for a state current? "No closures" is only ever said when this is `.current`.
public enum RoadFreshness: Equatable, Sendable {
    /// Never downloaded: we know nothing.
    case never
    case current(age: TimeInterval)
    case old(age: TimeInterval)

    public var isCurrent: Bool { if case .current = self { return true } else { return false } }
}

public struct RoadFeedStatus: Hashable, Sendable {
    public var state: HazardState
    public var roads: StateRoads?
    public var lastTry: Date?
    /// Why the last try failed (nil = it worked).
    public var error: String?

    public init(state: HazardState, roads: StateRoads? = nil, lastTry: Date? = nil, error: String? = nil) {
        self.state = state
        self.roads = roads
        self.lastTry = lastTry
        self.error = error
    }

    /// Older than this and it's no longer called current.
    public static let currentFor: TimeInterval = 20 * 60
    /// Older than this and it's taken off the map (the status still says so).
    public static let dropAfter: TimeInterval = 12 * 3600

    /// The age of the information: since our last good download, or since the state wrote its files if that's older
    /// than its files are ever left alone.
    public func age(now: Date) -> TimeInterval? {
        guard let roads else { return nil }
        let ours = max(0, now.timeIntervalSince(roads.checked))
        guard let src = roads.sourceTime else { return ours }
        let theirs = max(0, now.timeIntervalSince(src))
        // South Dakota rewrites its files every few minutes, and so does Iowa for its copies; North Dakota only when
        // something changes, which can be hours apart on a quiet evening (the status says how long ago).
        let normal: TimeInterval = state == .nd && !roads.backup ? 6 * 3600 : 40 * 60
        return theirs > normal ? max(ours, theirs) : ours
    }

    /// Downloaded recently enough to still draw and warn about. It goes by our download, not the state's own time: a
    /// closure in a file the state hasn't touched since yesterday is still what the state says now.
    public func isKept(now: Date) -> Bool { roads.map { now.timeIntervalSince($0.checked) <= Self.dropAfter } ?? false }

    public func freshness(now: Date) -> RoadFreshness {
        guard let age = age(now: now) else { return .never }
        return age <= Self.currentFor ? .current(age: age) : .old(age: age)
    }

    /// Complete and current: safe to say "none reported".
    public func isTrustworthy(now: Date) -> Bool {
        guard let roads else { return false }
        return freshness(now: now).isCurrent && !roads.backup && roads.missing.isEmpty && roads.undrawn == nil
    }

    public var closures: Int { roads?.reports.filter { $0.kind == .closed }.count ?? 0 }
    public var noTravel: Int { roads?.reports.filter { $0.kind == .noTravel }.count ?? 0 }

    /// One line in plain words. Never says "no closures" unless a complete, current download said so.
    public func summary(now: Date) -> String {
        guard let roads, let age = age(now: now) else {
            return lastTry == nil ? "Not checked yet. Roads may be closed." : "Couldn't check. Roads may be closed."
        }
        let ago = HazardWords.ago(age)
        var found: [String] = []
        if closures > 0 { found.append(closures == 1 ? "1 closure" : "\(closures) closures") }
        if noTravel > 0 { found.append("\(noTravel) no travel advised") }
        if let u = roads.undrawn { found.append("not on the map: \(u.joined(separator: ", "))") }
        if !freshness(now: now).isCurrent {
            let had = found.isEmpty ? "" : " It showed \(found.joined(separator: ", "))."
            return "Old: from \(ago). Couldn't get a newer one.\(had) Roads may have closed since."
        }
        if roads.backup { return "Backup source, \(ago). Surface conditions only; closures may be missing." }
        if !roads.missing.isEmpty {
            return "Checked \(ago), but \(roads.missing.joined(separator: " and ")) didn't load. "
                + (found.isEmpty ? "Closures may be missing." : found.joined(separator: ", ") + ".")
        }
        let theirs = roads.sourceTime.map { now.timeIntervalSince($0) } ?? 0
        return (found.isEmpty ? "No closures reported" : Spoken.capitalizeFirst(found.joined(separator: ", "))) + ". Checked \(ago)."
            + (theirs > 3600 ? " The state last changed its road list \(HazardWords.ago(theirs))." : "")
    }
}

public enum HazardWords {
    /// "just now", "4 min ago", "2 hr 10 min ago", "3 days ago".
    public static func ago(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return "just now" }
        if m < 60 { return "\(m) min ago" }
        if m < 48 * 60 { return m % 60 == 0 ? "\(m / 60) hr ago" : "\(m / 60) hr \(m % 60) min ago" }
        return "\(m / 1440) days ago"
    }

    /// "40 minutes", "3 hours" (spoken).
    public static func spokenAge(_ seconds: TimeInterval) -> String {
        let m = max(1, Int(seconds / 60))
        if m < 90 { return Spoken.plural(m, "minute") }
        return Spoken.plural(Int((Double(m) / 60).rounded()), "hour")
    }
}
