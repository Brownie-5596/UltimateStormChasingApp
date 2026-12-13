import Foundation
import ChaseKit
import StormRadioCore

/// Spec 12's settings, stored in chase settings under `modules["radioplus"]` (merged onto `defaults`, so new fields
/// are safe). Rules are per radio profile, like the radio's own warning rules.
public struct RadioPlusSettings: ModuleSettings {
    public static let moduleID = RadioPlusInfo.moduleID

    /// Radio profile id → kind (`RadioPlusKind.rawValue`) → rule. Missing entries use the kind's defaults.
    public var profileRules: [String: [String: ProductRule]]
    public var stormTrack: StormTrackOptions
    public var blowingSnow: BlowingSnowOptions
    public var firstStorm: FirstStormOptions
    public var lightning: LightningOptions
    public var quietHours: QuietHours
    /// Say "ahead and to your left" in the new announcements while you're driving.
    public var relativeDirections: Bool
    /// Keep the home screen widget's data up to date.
    public var widget: Bool
    /// Show a Live Activity (Lock Screen / Dynamic Island) while the radio is on.
    public var liveActivity: Bool

    public init(profileRules: [String: [String: ProductRule]] = [:], stormTrack: StormTrackOptions = StormTrackOptions(),
                blowingSnow: BlowingSnowOptions = BlowingSnowOptions(), firstStorm: FirstStormOptions = FirstStormOptions(),
                lightning: LightningOptions = LightningOptions(), quietHours: QuietHours = QuietHours(), relativeDirections: Bool = true,
                widget: Bool = true, liveActivity: Bool = true) {
        self.profileRules = profileRules
        self.stormTrack = stormTrack
        self.blowingSnow = blowingSnow
        self.firstStorm = firstStorm
        self.lightning = lightning
        self.quietHours = quietHours
        self.relativeDirections = relativeDirections
        self.widget = widget
        self.liveActivity = liveActivity
    }

    public static let defaults = RadioPlusSettings()

    public func rule(_ kind: RadioPlusKind, profileID: String) -> ProductRule {
        profileRules[profileID]?[kind.rawValue] ?? kind.defaultRule(profileID: profileID)
    }

    public mutating func setRule(_ rule: ProductRule, for kind: RadioPlusKind, profileID: String) {
        var r = rule
        r.priority = min(max(1, r.priority), kind.maxPriority)
        if !kind.canEverInterrupt { r.canInterrupt = false }
        profileRules[profileID, default: [:]][kind.rawValue] = r
    }

    /// Back to defaults for one profile.
    public mutating func resetRules(profileID: String) { profileRules[profileID] = nil }
}

/// Storm-track ETAs from radar storm cells.
public struct StormTrackOptions: Codable, Hashable, Sendable {
    /// A cell counts when any of these is reached.
    public var minProbSevere: Double
    public var minProbTor: Double
    /// Inches (MESH, the radar's hail size estimate).
    public var minHailInches: Double
    /// Announce when the arrival estimate first drops below each of these (minutes).
    public var leadTimesMinutes: [Int]
    /// How far either side of the cell's track counts as "in the path".
    public var pathHalfWidthMiles: Double
    /// Scans a cell must be seen in before it's trusted (radar cells are noisy).
    public var minScans: Int
    /// Leave storms that are inside a tornado or severe thunderstorm warning to the warning's own path alerts.
    public var skipWarnedStorms: Bool
    /// Minutes between checks (doubled while Data Saver is on).
    public var pollMinutes: Int

    public init(minProbSevere: Double = 30, minProbTor: Double = 10, minHailInches: Double = 1.0, leadTimesMinutes: [Int] = [30, 15, 5],
                pathHalfWidthMiles: Double = 5, minScans: Int = 2, skipWarnedStorms: Bool = true, pollMinutes: Int = 2) {
        self.minProbSevere = minProbSevere
        self.minProbTor = minProbTor
        self.minHailInches = minHailInches
        self.leadTimesMinutes = leadTimesMinutes
        self.pathHalfWidthMiles = pathHalfWidthMiles
        self.minScans = minScans
        self.skipWarnedStorms = skipWarnedStorms
        self.pollMinutes = pollMinutes
    }
}

public struct BlowingSnowOptions: Codable, Hashable, Sendable {
    /// Only check October through April.
    public var winterOnly: Bool
    /// A station counts when visibility is at or below this…
    public var maxVisibilityMiles: Double
    /// …and gusts (or sustained wind) reach this many miles per hour, or it reports blowing snow.
    public var minGustMPH: Double
    /// Also use the Winter Storm Severity Index (blowing snow, day 1) at your position and ahead of you.
    public var useWSSI: Bool
    /// Lowest WSSI impact that's announced.
    public var wssiMinImpact: WSSIImpact
    /// Include Minnesota road weather stations (ND and Kansas road stations aren't available).
    public var includeRoadStations: Bool
    /// Minutes between station checks (doubled while Data Saver is on). The WSSI is checked every 30 minutes.
    public var pollMinutes: Int

    public init(winterOnly: Bool = true, maxVisibilityMiles: Double = 1.0, minGustMPH: Double = 35, useWSSI: Bool = true,
                wssiMinImpact: WSSIImpact = .moderate, includeRoadStations: Bool = true, pollMinutes: Int = 10) {
        self.winterOnly = winterOnly
        self.maxVisibilityMiles = maxVisibilityMiles
        self.minGustMPH = minGustMPH
        self.useWSSI = useWSSI
        self.wssiMinImpact = wssiMinImpact
        self.includeRoadStations = includeRoadStations
        self.pollMinutes = pollMinutes
    }
}

public struct FirstStormOptions: Codable, Hashable, Sendable {
    /// Use the background engine's "first-storm" pings (spec 14's detector) when the engine is set up.
    public var useEngine: Bool
    /// Without the engine: the first radar storm object near the target after a quiet spell.
    public var radarStandIn: Bool
    /// How long there must be no storm near the target before a new one counts as "first".
    public var quietMinutes: Int
    /// Your target. nil = where you are.
    public var target: GeoPoint?
    public var targetName: String

    public init(useEngine: Bool = true, radarStandIn: Bool = true, quietMinutes: Int = 60, target: GeoPoint? = nil, targetName: String = "") {
        self.useEngine = useEngine
        self.radarStandIn = radarStandIn
        self.quietMinutes = quietMinutes
        self.target = target
        self.targetName = targetName
    }
}

public struct LightningOptions: Codable, Hashable, Sendable {
    /// The background engine's GOES lightning mapper feed.
    public var useEngine: Bool
    /// Without engine data: storms with lightning (ProbSevere flash rate).
    public var probSevereFallback: Bool
    /// Flashes per minute a storm needs for the fallback.
    public var minFlashRate: Double
    /// Don't repeat within this many minutes unless the lightning gets closer.
    public var repeatMinutes: Int
    /// Start the Dashboard's 30-minute lightning countdown when close lightning is announced.
    public var startCountdown: Bool

    public init(useEngine: Bool = true, probSevereFallback: Bool = true, minFlashRate: Double = 1, repeatMinutes: Int = 10,
                startCountdown: Bool = false) {
        self.useEngine = useEngine
        self.probSevereFallback = probSevereFallback
        self.minFlashRate = minFlashRate
        self.repeatMinutes = repeatMinutes
        self.startCountdown = startCountdown
    }
}
