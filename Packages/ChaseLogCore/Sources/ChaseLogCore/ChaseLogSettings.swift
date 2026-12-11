import Foundation
import ChaseKit
import StormRadioCore

/// A home base (e.g. "Grand Forks", "Omaha"). Typed in on the device; never committed.
public struct HomePlace: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var lat: Double
    public var lon: Double

    public init(id: String = UUID().uuidString, name: String, lat: Double, lon: Double) {
        self.id = id
        self.name = name
        self.lat = lat
        self.lon = lon
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
}

/// Spec 06's settings, stored in `chase-settings.json` under `modules["chaselog"]` (merged onto `defaults`, so fields
/// added later get their default value).
public struct ChaseLogSettings: ModuleSettings {
    public static let moduleID = ChaseLogInfo.moduleID

    // Home and automatic chases
    public var homes: [HomePlace]
    /// "Home area": within this many miles of a home.
    public var homeRadiusMiles: Double
    /// Start a chase by itself when you leave the home area with monitoring on (and the profile below, if set).
    public var autoStart: Bool
    /// Only auto-start when the active radio profile's name contains this (case ignored). Empty = any profile.
    public var autoStartProfileContains: String
    /// End an automatically started chase after this many minutes back in the home area (0 = never).
    public var autoStopMinutes: Int

    // Marks
    /// Hardware keys (Return, Enter, space, Page Down, arrow keys) mark while the app is on screen.
    public var keyboardMarks: Bool
    /// Any volume change marks (a shutter remote's volume-up). It really changes the volume by one step.
    public var volumeMarks: Bool
    /// Say "Marked" through the radio's voice after a mark.
    public var speakMarks: Bool
    /// Ask for a label right after an on-screen mark.
    public var askLabelAfterMark: Bool

    // Chase log
    /// Storm reports within this many miles of your route go into the log.
    public var reportRadiusMiles: Double

    // Fatigue
    public var fatigueReminders: Bool
    /// Remind when you've been up this long.
    public var awakeWarnHours: Double
    /// Remind to take a break after this long driving without a stop.
    public var breakEveryHours: Double
    /// Average road speed for "drive home is about X hours".
    public var driveHomeMph: Double

    // Winter
    /// Remind you to warm up after this many minutes outside when frostbite isn't likely yet.
    public var outsideReminderMinutes: Int

    // Cell signal
    public var signalLogging: Bool
    /// About how often to test the connection while driving (miles). Doubles while Data Saver is on.
    public var signalEveryMiles: Double
    /// …and at least this often while parked (minutes).
    public var signalEveryMinutes: Double

    // Exports
    public var exportIncludeSignal: Bool

    public init(homes: [HomePlace] = [], homeRadiusMiles: Double = 15, autoStart: Bool = false, autoStartProfileContains: String = "chas",
                autoStopMinutes: Int = 20, keyboardMarks: Bool = true, volumeMarks: Bool = false, speakMarks: Bool = false,
                askLabelAfterMark: Bool = true, reportRadiusMiles: Double = 10, fatigueReminders: Bool = true, awakeWarnHours: Double = 16,
                breakEveryHours: Double = 2, driveHomeMph: Double = 55, outsideReminderMinutes: Int = 20, signalLogging: Bool = true,
                signalEveryMiles: Double = 0.4, signalEveryMinutes: Double = 5, exportIncludeSignal: Bool = true) {
        self.homes = homes
        self.homeRadiusMiles = homeRadiusMiles
        self.autoStart = autoStart
        self.autoStartProfileContains = autoStartProfileContains
        self.autoStopMinutes = autoStopMinutes
        self.keyboardMarks = keyboardMarks
        self.volumeMarks = volumeMarks
        self.speakMarks = speakMarks
        self.askLabelAfterMark = askLabelAfterMark
        self.reportRadiusMiles = reportRadiusMiles
        self.fatigueReminders = fatigueReminders
        self.awakeWarnHours = awakeWarnHours
        self.breakEveryHours = breakEveryHours
        self.driveHomeMph = driveHomeMph
        self.outsideReminderMinutes = outsideReminderMinutes
        self.signalLogging = signalLogging
        self.signalEveryMiles = signalEveryMiles
        self.signalEveryMinutes = signalEveryMinutes
        self.exportIncludeSignal = exportIncludeSignal
    }

    public static let defaults = ChaseLogSettings()

    /// The nearest home and its distance, if any homes are set.
    public func nearestHome(to p: GeoPoint) -> (home: HomePlace, miles: Double)? {
        homes.map { ($0, Geo.distanceMiles($0.point, p)) }.min { $0.1 < $1.1 }
    }

    public func isHome(_ p: GeoPoint) -> Bool {
        guard let n = nearestHome(to: p) else { return false }
        return n.miles <= homeRadiusMiles
    }
}
