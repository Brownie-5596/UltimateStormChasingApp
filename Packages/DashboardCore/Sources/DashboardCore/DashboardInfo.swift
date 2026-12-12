import Foundation
import ChaseKit
import StormRadioCore

/// Module manifest (registered by `App/Features/Dashboard/DashboardModule.swift`).
public enum DashboardInfo {
    public static let moduleID = "dashboard"
    /// Replaces the foundation's "Panels" placeholder (same id).
    public static let wallSection = "dashboard.panels"
    public static let nightSection = "dashboard.night"
    public static let settingsPage = "dashboard.settings"
    /// Folder in the OfflineStore for cached panels.
    public static let cacheModule = "dashboard"

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Dashboard",
        sections: [
            ModuleSection(id: wallSection, tab: .dashboard, title: "Weather wall", systemImage: "rectangle.3.group", order: 100),
            ModuleSection(id: nightSection, tab: .dashboard, title: "Night & photo", systemImage: "moon.stars", order: 200),
        ],
        settingsPages: [SettingsPage(id: settingsPage, title: "Dashboard", systemImage: "rectangle.3.group", order: 50)],
        // Panels refresh only while they are on screen (no background downloads on the hotspot).
        jobs: [])
}

// MARK: - Settings

/// Planning (morning), On the road (few big tiles), Winter, Night, or Auto (picked from the time of day and season).
public enum DashboardMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, planning, road, winter, night

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .planning: return "Planning"
        case .road: return "On the road"
        case .winter: return "Winter"
        case .night: return "Night"
        }
    }

    public var systemImage: String {
        switch self {
        case .auto: return "wand.and.stars"
        case .planning: return "cup.and.saucer"
        case .road: return "car"
        case .winter: return "snowflake"
        case .night: return "moon.stars"
        }
    }
}

/// A named place the wall can center on instead of the GPS.
public struct RegionPreset: Codable, Hashable, Identifiable, Sendable {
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

/// A link shown on the Dashboard (aurora tools, model sites).
public struct DashboardLink: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var url: String

    public init(id: String = UUID().uuidString, title: String, url: String) {
        self.id = id
        self.title = title
        self.url = url
    }
}

/// Which satellite picture the satellite panel shows.
public enum SatelliteChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, visible, infrared, water

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .auto: return "Auto (visible by day, infrared at night)"
        case .visible: return "Visible"
        case .infrared: return "Infrared"
        case .water: return "Water vapor"
        }
    }
}

public struct DashboardSettings: ModuleSettings {
    public static let moduleID = DashboardInfo.moduleID
    public static let defaults = DashboardSettings()

    /// "gps" or a preset id.
    public var regionID: String
    /// City centers only (never home coordinates). Add your own targets in Settings › Chasing › Dashboard.
    public var presets: [RegionPreset]
    public var mode: DashboardMode
    /// Panel ids hidden from the wall.
    public var hiddenPanels: [String]
    /// SPC mesoanalysis parameter shown on the wall tile (e.g. "stpc").
    public var mesoParam: String
    public var satellite: SatelliteChoice
    /// Frames in the satellite loop (1 = still picture). Data Saver always shows a still picture.
    public var loopFrames: Int
    /// Refresh panels on screen at most this often.
    public var refreshMinutes: Int
    /// Backup targets (second-choice targets), ranked by drive time from where you are.
    public var targets: [RegionPreset]
    /// Straight-line miles × this ≈ road miles (until the routing module can give real drive times).
    public var roadFactor: Double
    public var averageMph: Double
    /// Lightning safety: minutes to wait after the last close strike.
    public var lightningMinutes: Int
    /// Night & photo: your aurora tools (links).
    public var auroraLinks: [DashboardLink]
    /// Extra links shown in the Models panel.
    public var modelLinks: [DashboardLink]
    /// Sprite finder distance window (miles from you to the storm).
    public var spriteMinMiles: Double
    public var spriteMaxMiles: Double

    public init(regionID: String = "gps",
                presets: [RegionPreset] = [RegionPreset(id: "grand-forks", name: "Grand Forks", lat: 47.925, lon: -97.033),
                                           RegionPreset(id: "omaha", name: "Omaha", lat: 41.257, lon: -95.934)],
                mode: DashboardMode = .auto, hiddenPanels: [String] = [], mesoParam: String = "stpc",
                satellite: SatelliteChoice = .auto, loopFrames: Int = 6, refreshMinutes: Int = 10,
                targets: [RegionPreset] = [], roadFactor: Double = 1.3, averageMph: Double = 55, lightningMinutes: Int = 30,
                auroraLinks: [DashboardLink] = DashboardSettings.defaultAuroraLinks,
                modelLinks: [DashboardLink] = DashboardSettings.defaultModelLinks,
                spriteMinMiles: Double = 100, spriteMaxMiles: Double = 300) {
        self.regionID = regionID
        self.presets = presets
        self.mode = mode
        self.hiddenPanels = hiddenPanels
        self.mesoParam = mesoParam
        self.satellite = satellite
        self.loopFrames = loopFrames
        self.refreshMinutes = refreshMinutes
        self.targets = targets
        self.roadFactor = roadFactor
        self.averageMph = averageMph
        self.lightningMinutes = lightningMinutes
        self.auroraLinks = auroraLinks
        self.modelLinks = modelLinks
        self.spriteMinMiles = spriteMinMiles
        self.spriteMaxMiles = spriteMaxMiles
    }

    public static let defaultAuroraLinks: [DashboardLink] = [
        DashboardLink(id: "swpc-aurora", title: "SWPC aurora dashboard",
                      url: "https://www.swpc.noaa.gov/communities/aurora-dashboard-experimental-products"),
        DashboardLink(id: "swpc-ovation", title: "Aurora 30-minute forecast",
                      url: "https://www.swpc.noaa.gov/products/aurora-30-minute-forecast"),
    ]

    public static let defaultModelLinks: [DashboardLink] = [
        DashboardLink(id: "spc-href", title: "SPC HREF ensemble", url: "https://www.spc.noaa.gov/exper/href/"),
        DashboardLink(id: "pivotal", title: "Pivotal Weather", url: "https://www.pivotalweather.com/model.php"),
        DashboardLink(id: "cod", title: "College of DuPage models", url: "https://weather.cod.edu/forecast/"),
        DashboardLink(id: "gsl-hrrr", title: "HRRR (NOAA GSL)", url: "https://rapidrefresh.noaa.gov/hrrr/HRRR/"),
    ]

    /// The preset (or nil for GPS / an unknown id).
    public var preset: RegionPreset? { (presets + targets).first { $0.id == regionID } }
}
