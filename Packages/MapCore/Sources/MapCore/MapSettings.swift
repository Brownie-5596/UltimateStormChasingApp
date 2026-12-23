import Foundation
import ChaseKit

/// How the map follows you.
public enum MapFollowMode: String, Codable, CaseIterable, Sendable {
    /// The map stays where you put it.
    case off
    /// Keeps you in the middle, north up.
    case follow
    /// Keeps you in the middle and turns the map so the road ahead is up (GPS course).
    case headingUp

    public var title: String {
        switch self {
        case .off: return "Free"
        case .follow: return "Follow, north up"
        case .headingUp: return "Follow, heading up"
        }
    }

    public var systemImage: String {
        switch self {
        case .off: return "location"
        case .follow: return "location.fill"
        case .headingUp: return "location.north.line.fill"
        }
    }

    /// The next mode when the follow button is tapped.
    public var next: MapFollowMode {
        switch self {
        case .off: return .follow
        case .follow: return .headingUp
        case .headingUp: return .off
        }
    }
}

/// The map's settings (stored in chase settings under "map", so they're in exports and merge onto defaults).
/// API keys are not here: they're in the Keychain.
public struct MapSettings: ModuleSettings {
    public static let moduleID = MapEngineInfo.moduleID
    public static let defaults = MapSettings()

    public var imageryID: String
    public var baseMode: BaseMode
    public var baseStyle: BaseMapStyle
    /// Dark base map and dimmed imagery.
    public var night: Bool
    public var imageryOpacity: Double
    /// Load sharper NAIP photos on top of USGS imagery when zoomed in close.
    public var sharperImagery: Bool
    public var hillshade: Bool
    public var hillshadeSource: String
    /// Layer on/off by radio profile id, then layer id. Missing = the layer's default.
    public var layersByProfile: [String: [String: Bool]]
    public var lastPreset: String
    public var followMode: MapFollowMode
    /// Weather: show alerts outside your announcement distances too.
    public var showOutOfRangeAlerts: Bool
    /// Tapping the map shows the county and its scanners.
    public var tapForScanners: Bool
    /// Ahead-of-me alerts while driving.
    public var drivingAlerts: Bool
    public var speakDrivingAlerts: Bool
    public var aheadMiles: Double
    /// States picked in the download manager.
    public var downloadStates: [String]
    /// NWS alerts on the map for the whole country (off: the chase states, their neighbors and where the map looks).
    public var alertsWholeUS: Bool
    /// How state, county, country and NWS office lines look (spec 23).
    public var borders: BorderSettings
    /// Fill opacity and outline thickness of the NWS alert layers (spec 23).
    public var alertLook: MapAlertLook
    /// How far back storm reports go on the map.
    public var reportHours: Int

    public init(imageryID: String = ImageryCatalog.usgsID, baseMode: BaseMode = .hybrid, baseStyle: BaseMapStyle = .liberty,
                night: Bool = false, imageryOpacity: Double = 1, sharperImagery: Bool = true, hillshade: Bool = false,
                hillshadeSource: String = HillshadeSource.awsTerrain.id, layersByProfile: [String: [String: Bool]] = [:],
                lastPreset: String = "", followMode: MapFollowMode = .follow, showOutOfRangeAlerts: Bool = true,
                tapForScanners: Bool = true, drivingAlerts: Bool = true, speakDrivingAlerts: Bool = true, aheadMiles: Double = 1.5,
                downloadStates: [String] = ["ND", "NE"], alertsWholeUS: Bool = false,
                borders: BorderSettings = BorderSettings(), alertLook: MapAlertLook = MapAlertLook(), reportHours: Int = 24) {
        self.imageryID = imageryID
        self.baseMode = baseMode
        self.baseStyle = baseStyle
        self.night = night
        self.imageryOpacity = imageryOpacity
        self.sharperImagery = sharperImagery
        self.hillshade = hillshade
        self.hillshadeSource = hillshadeSource
        self.layersByProfile = layersByProfile
        self.lastPreset = lastPreset
        self.followMode = followMode
        self.showOutOfRangeAlerts = showOutOfRangeAlerts
        self.tapForScanners = tapForScanners
        self.drivingAlerts = drivingAlerts
        self.speakDrivingAlerts = speakDrivingAlerts
        self.aheadMiles = aheadMiles
        self.downloadStates = downloadStates
        self.alertsWholeUS = alertsWholeUS
        self.borders = borders
        self.alertLook = alertLook
        self.reportHours = reportHours
    }

    /// Is a layer on for this profile?
    public func isVisible(_ layer: MapLayerInfo, profile: String) -> Bool {
        layersByProfile[profile]?[layer.id] ?? layer.defaultVisible
    }

    public mutating func setVisible(_ on: Bool, layer id: String, profile: String) {
        var p = layersByProfile[profile] ?? [:]
        p[id] = on
        layersByProfile[profile] = p
    }

    /// Applies a preset: its look, and exactly its layers on (everything else off) for this profile. Borders (state,
    /// county, country and office lines) are a look you choose, so a preset can turn them on but never off.
    public mutating func apply(_ preset: MapPreset, layers: [MapLayerInfo], members: [String: Set<String>], profile: String) {
        if let m = preset.baseMode { baseMode = m }
        if let s = preset.baseStyle { baseStyle = s }
        if let n = preset.night { night = n }
        if let h = preset.hillshade { hillshade = h }
        var p: [String: Bool] = [:]
        for l in layers {
            let member = preset.layers.contains(l.id) || (members[l.id]?.contains(preset.id) ?? false)
            p[l.id] = MapEngineInfo.borderLayers.contains(l.id) ? (member || isVisible(l, profile: profile)) : member
        }
        layersByProfile[profile] = p
        lastPreset = preset.id
    }
}

/// One-tap layer sets. Modules join a preset by listing its id in `MapLayerModule.presets`.
public struct MapPreset: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var systemImage: String
    public var baseMode: BaseMode?
    public var baseStyle: BaseMapStyle?
    public var night: Bool?
    public var hillshade: Bool?
    /// Layer ids this preset turns on (besides the layers that list the preset).
    public var layers: Set<String>

    public init(id: String, title: String, systemImage: String, baseMode: BaseMode? = nil, baseStyle: BaseMapStyle? = nil,
                night: Bool? = nil, hillshade: Bool? = nil, layers: Set<String>) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.baseMode = baseMode
        self.baseStyle = baseStyle
        self.night = night
        self.hillshade = hillshade
        self.layers = layers
    }

    public static let chaseID = "chase"
    public static let winterID = "winter"
    public static let nightID = "night"

    public static let chase = MapPreset(
        id: chaseID, title: "Chase", systemImage: "tornado", baseMode: .hybrid, night: false, hillshade: false,
        layers: [MapEngineInfo.warnings, MapEngineInfo.reports, MapEngineInfo.mds, MapEngineInfo.chasers, MapEngineInfo.area])

    public static let winter = MapPreset(
        id: winterID, title: "Winter", systemImage: "snowflake", baseMode: .map, baseStyle: .liberty, night: false,
        layers: [MapEngineInfo.warnings, MapEngineInfo.reports, MapEngineInfo.area, MapEngineInfo.counties])

    public static let nightPhoto = MapPreset(
        id: nightID, title: "Night photo", systemImage: "moon.stars", baseMode: .map, baseStyle: .dark, night: true,
        hillshade: true, layers: [MapEngineInfo.warnings, MapEngineInfo.reports])

    public static let all: [MapPreset] = [chase, winter, nightPhoto]
}
