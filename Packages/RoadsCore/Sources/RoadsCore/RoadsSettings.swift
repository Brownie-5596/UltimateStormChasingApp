import Foundation
import ChaseKit

/// The kinds of roads driving alert, each with its own switch and distance.
public enum RoadAlertKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case stop, uncontrolled, tIntersection, pavementEnds, minimumMaintenance, deadEnd, gate, railroad, closed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stop: return "Stop sign ahead"
        case .uncontrolled: return "Uncontrolled intersection ahead"
        case .tIntersection: return "Road ends at a T"
        case .pavementEnds: return "Pavement ends"
        case .minimumMaintenance: return "Minimum maintenance or trail ahead"
        case .deadEnd: return "Dead end ahead"
        case .gate: return "Gate across the road"
        case .railroad: return "Railroad crossing ahead"
        case .closed: return "Closed or impassable-when-wet road ahead"
        }
    }

    public var systemImage: String {
        switch self {
        case .stop: return "octagon.fill"
        case .uncontrolled: return "exclamationmark.triangle.fill"
        case .tIntersection: return "t.square.fill"
        case .pavementEnds: return "road.lanes"
        case .minimumMaintenance: return "exclamationmark.octagon"
        case .deadEnd: return "arrow.uturn.backward"
        case .gate: return "lock.fill"
        case .railroad: return "tram.fill"
        case .closed: return "xmark.octagon.fill"
        }
    }

    /// The map layer whose visibility turns this alert on and off together with its own switch.
    public var layerID: String {
        switch self {
        case .stop, .uncontrolled, .tIntersection: return RoadsInfo.intersections
        case .railroad: return RoadsInfo.railroads
        case .closed: return RoadsInfo.corrections
        default: return RoadsInfo.surface
        }
    }

    public var defaultMiles: Double {
        switch self {
        case .stop, .tIntersection, .railroad: return 0.75
        case .uncontrolled, .gate: return 0.5
        case .pavementEnds, .minimumMaintenance, .deadEnd: return 1
        case .closed: return 2
        }
    }
}

public struct RoadAlertSetting: Codable, Hashable, Sendable {
    public var on: Bool
    /// How far ahead to warn (miles).
    public var miles: Double

    public init(on: Bool = true, miles: Double) {
        self.on = on
        self.miles = miles
    }
}

/// Spec 03's settings (stored in chase settings under "roads"; merged onto these defaults when read).
public struct RoadsSettings: ModuleSettings {
    public static let moduleID = RoadsInfo.moduleID
    public static let defaults = RoadsSettings()

    /// Per alert kind (keyed by `RoadAlertKind.rawValue`; missing kinds use their defaults).
    public var alerts: [String: RoadAlertSetting]
    /// Intersection alerts (stop, uncontrolled, T) only when driving at least this fast.
    public var intersectionMinMPH: Double
    /// Also warn about uncontrolled intersections where both roads are gravel or dirt (there's one every mile).
    public var uncontrolledOnGravel: Bool
    /// Warn about stop signs assumed from road classes, not only mapped ones.
    public var assumedStops: Bool
    /// A railroad is "busy" (long trains may block the road) at this many trains a day or more.
    public var busyTrainsPerDay: Int
    /// "Roads I've driven" shows this many days back.
    public var drivenDays: Int
    /// Guess paved vs. gravel from the iPad's motion while driving, and offer the differences as fixes.
    public var surfaceDetection: Bool
    /// 0.5 (fewer guesses) … 2 (more).
    public var surfaceSensitivity: Double

    public init(alerts: [String: RoadAlertSetting] = RoadsSettings.defaultAlerts, intersectionMinMPH: Double = 35,
                uncontrolledOnGravel: Bool = false, assumedStops: Bool = true, busyTrainsPerDay: Int = 20,
                drivenDays: Int = 3650, surfaceDetection: Bool = false, surfaceSensitivity: Double = 1) {
        self.alerts = alerts
        self.intersectionMinMPH = intersectionMinMPH
        self.uncontrolledOnGravel = uncontrolledOnGravel
        self.assumedStops = assumedStops
        self.busyTrainsPerDay = busyTrainsPerDay
        self.drivenDays = drivenDays
        self.surfaceDetection = surfaceDetection
        self.surfaceSensitivity = surfaceSensitivity
    }

    public static let defaultAlerts: [String: RoadAlertSetting] =
        Dictionary(uniqueKeysWithValues: RoadAlertKind.allCases.map { ($0.rawValue, RoadAlertSetting(miles: $0.defaultMiles)) })

    public func alert(_ kind: RoadAlertKind) -> RoadAlertSetting {
        alerts[kind.rawValue] ?? RoadAlertSetting(miles: kind.defaultMiles)
    }

    public mutating func setAlert(_ kind: RoadAlertKind, _ value: RoadAlertSetting) {
        alerts[kind.rawValue] = value
    }

    /// The farthest any switched-on alert looks.
    public var farthestMiles: Double {
        RoadAlertKind.allCases.map { alert($0) }.filter(\.on).map(\.miles).max() ?? 0
    }
}
