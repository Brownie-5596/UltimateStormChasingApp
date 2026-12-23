import Foundation
import ChaseKit
import MapCore

/// Module manifest and ids (registered by `App/Features/MapHazards/HazardsModule.swift`).
public enum HazardsInfo {
    public static let moduleID = "hazards"
    public static let settingsPage = "hazards.settings"
    public static let roadsJob = "hazards.roads"
    public static let weatherJob = "hazards.weather"
    /// Where the last good road reports are kept for when there is no signal.
    public static let cacheModule = "hazards-cache"

    // Map layers (ids start with the module id).
    public static let closures = "hazards.closures"
    public static let conditions = "hazards.conditions"
    public static let incidents = "hazards.incidents"
    public static let stuck = "hazards.stuck"
    public static let ice = "hazards.ice"
    public static let whiteout = "hazards.whiteout"
    public static let drifting = "hazards.drifting"
    public static let cameras = "hazards.cameras"
    public static let plows = "hazards.plows"
    public static let plowed = "hazards.plowed"
    public static let mud = "hazards.mud"
    public static let water = "hazards.water"
    public static let hydro = "hazards.hydro"
    public static let deer = "hazards.deer"

    public static let layers: [MapLayerInfo] = [
        MapLayerInfo(id: closures, title: "Road closures & no travel (511)", group: .hazards, systemImage: "nosign", defaultVisible: true, order: 10),
        MapLayerInfo(id: conditions, title: "Winter road conditions (511)", group: .hazards, systemImage: "road.lanes", defaultVisible: true, order: 20),
        MapLayerInfo(id: incidents, title: "Crashes & incidents (511)", group: .hazards, systemImage: "car.side.rear.and.collision.and.car.side.front",
                     defaultVisible: true, order: 30),
        MapLayerInfo(id: stuck, title: "Stuck drivers (best effort)", group: .hazards, systemImage: "car.side.rear.and.exclamationmark",
                     defaultVisible: true, order: 40),
        MapLayerInfo(id: ice, title: "Black ice likely (bridges first)", group: .hazards, systemImage: "thermometer.snowflake", defaultVisible: true, order: 50),
        MapLayerInfo(id: whiteout, title: "Whiteout escape", group: .hazards, systemImage: "eye.slash", defaultVisible: true, order: 60),
        MapLayerInfo(id: drifting, title: "Blowing & drifting snow", group: .hazards, systemImage: "wind.snow", order: 70),
        MapLayerInfo(id: cameras, title: "Road cameras (511)", group: .hazards, systemImage: "video", order: 80),
        MapLayerInfo(id: plows, title: "Snow plows", group: .hazards, systemImage: "truck.box", order: 82),
        MapLayerInfo(id: plowed, title: "Last plowed (as seen)", group: .hazards, systemImage: "clock.arrow.circlepath", order: 84),
        MapLayerInfo(id: mud, title: "Mud risk (estimate)", group: .hazards, systemImage: "drop.triangle", defaultVisible: true, order: 90),
        MapLayerInfo(id: water, title: "Flooding & low-water crossings", group: .hazards, systemImage: "water.waves", defaultVisible: true, order: 100),
        MapLayerInfo(id: hydro, title: "Hydroplaning risk (radar)", group: .hazards, systemImage: "cloud.heavyrain", defaultVisible: true, order: 110),
        MapLayerInfo(id: deer, title: "Deer more likely (estimate)", group: .hazards, systemImage: "hare", defaultVisible: true, offline: true, order: 120),
    ]

    public static func layer(_ id: String) -> MapLayerInfo { layers.first { $0.id == id }! }

    /// The download manager's entry (GitHub release `layers-hazards`).
    public static let package = LayerPackage(
        id: moduleID, title: "Mud, low water & deer",
        detail: "Soil, fords and possible low-water crossings, and highway stretches where deer are more likely, for the map and the driving alerts. Possible crossings in Nebraska, Kansas and South Dakota are far from complete.")

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Road hazards",
        settingsPages: [SettingsPage(id: settingsPage, title: "Road hazards & 511", systemImage: "exclamationmark.octagon", order: 40)],
        mapLayers: layers,
        jobs: [
            // Looks every minute at which states are due; the center decides (closures near you are a safety alert, so
            // Data Saver doesn't slow them while you drive).
            BackgroundJob(id: roadsJob, title: "Check 511 road closures", everySeconds: 60, dataUse: .alert, onlyWhileMonitoring: false),
            // Station readings, blowing snow forecast, rest areas, shelters and camera lists; each has its own pace.
            BackgroundJob(id: weatherJob, title: "Check road temperatures and visibility", everySeconds: 60, dataUse: .alert, onlyWhileMonitoring: false),
        ])
}

/// How a driving alert reaches you.
public enum AlertVoice: String, Codable, CaseIterable, Sendable {
    case off, banner, spoken
    public var title: String { ["Off", "Banner only", "Banner and voice"][Self.allCases.firstIndex(of: self)!] }
}

public struct HazardsSettings: ModuleSettings {
    public static let moduleID = HazardsInfo.moduleID
    public static let defaults = HazardsSettings()

    /// Check all six states, not only the ones near you and in the map view.
    public var allStates = false
    /// States you never want checked.
    public var statesOff: Set<HazardState> = []
    /// Also draw roads reported normal or dry (thin green), so "reported fine" and "not reported" look different.
    public var showNormal = false
    /// "Road closed ahead".
    public var closedAhead = true
    /// "No travel advised ahead".
    public var noTravelAhead = true
    /// How far to look along the highway you're on (miles).
    public var sameRoadMiles: Double = 10
    /// How far to look straight ahead when the highway isn't known (miles).
    public var straightMiles: Double = 5

    /// "Black ice likely on the bridge ahead".
    public var iceAhead = true
    /// Low visibility near you: say the nearest place to stop.
    public var whiteoutAlert = true
    /// What counts as low visibility (miles).
    public var whiteoutMiles: Double = 0.5

    public var mudAhead = AlertVoice.spoken
    public var waterAhead = AlertVoice.spoken
    public var hydroAhead = AlertVoice.spoken
    public var deerAhead = AlertVoice.spoken

    public init() {}
}

/// When to check each state again.
public enum HazardPolling {
    /// Seconds between checks. While you drive or look at the map it's 5 minutes, with or without Data Saver: a road
    /// that closed is a safety alert. Otherwise 15 minutes, or 30 while saving data.
    public static func interval(driving: Bool, mapOpen: Bool, monitoring: Bool, saving: Bool) -> TimeInterval? {
        if driving { return 300 }
        if mapOpen { return saving ? 600 : 300 }
        guard monitoring else { return nil }
        return saving ? 1800 : 900
    }

    /// Station readings (they only change every 5 to 60 minutes): ice and whiteout warnings need them, so Data Saver
    /// doesn't slow them while you drive.
    public static func stationInterval(driving: Bool, mapOpen: Bool, monitoring: Bool, saving: Bool) -> TimeInterval? {
        if driving { return 600 }
        guard mapOpen || monitoring else { return nil }
        return saving ? 1800 : 900
    }

    /// After a failure, sooner than the normal wait, but not hammering the server.
    public static func isDue(_ s: RoadFeedStatus, every: TimeInterval, now: Date) -> Bool {
        guard let last = s.lastTry else { return true }
        return now.timeIntervalSince(last) >= (s.error == nil ? every : min(every, 120)) - 5
    }
}
