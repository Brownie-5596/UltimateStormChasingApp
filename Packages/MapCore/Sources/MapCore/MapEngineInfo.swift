import Foundation
import ChaseKit

/// The map engine's own module (spec 01): the old map's overlays as layers, the sample county-lines layer, the
/// download test layer, the Map settings page and the daily "map files have an update" check.
public enum MapEngineInfo {
    public static let moduleID = "map"

    // Layer ids (group Weather unless noted).
    /// NWS warnings on the map, every type (spec 20). Kept as "map.warnings" so the old switch's setting carries over.
    public static let warnings = "map.warnings"
    public static let watches = "map.watches"
    public static let advisories = "map.advisories"
    public static let statements = "map.statements"
    /// The NWS alert switches besides Warnings.
    public static let alertLayers: Set<String> = [watches, advisories, statements]
    public static let mds = "map.mds"
    public static let reports = "map.reports"
    public static let chasers = "map.chasers"
    public static let area = "map.area"
    /// County lines from the bundled Census file (group Places): the sample layer that proves the layer protocol.
    public static let counties = "map.counties"
    /// State lines, country lines and NWS office areas (spec 23), shown with county lines in Layers › Borders.
    public static let states = "map.states"
    public static let country = "map.country"
    public static let cwa = "map.cwa"
    /// The Borders section of Layers, in order. Presets never turn these off.
    public static let borderLayers: [String] = [states, counties, country, cwa]
    /// Draws the downloaded test PMTiles file (group Tools): proves the download manager.
    public static let downloadTest = "map.download-test"

    public static let settingsPage = "map.settings"
    public static let updateJob = "map.check-updates"

    public static let layers: [MapLayerInfo] = [
        MapLayerInfo(id: warnings, title: "Warnings", group: .weather, systemImage: "exclamationmark.triangle.fill",
                     defaultVisible: true, order: 0),
        MapLayerInfo(id: watches, title: "Watches", group: .weather, systemImage: "exclamationmark.triangle",
                     defaultVisible: true, order: 1),
        MapLayerInfo(id: advisories, title: "Advisories", group: .weather, systemImage: "exclamationmark.circle",
                     defaultVisible: true, order: 2),
        MapLayerInfo(id: statements, title: "Statements and other", group: .weather, systemImage: "text.bubble",
                     defaultVisible: true, order: 3),
        MapLayerInfo(id: mds, title: "Mesoscale discussions", group: .weather, systemImage: "doc.text.magnifyingglass",
                     defaultVisible: true, order: 10),
        MapLayerInfo(id: reports, title: "Storm reports", group: .weather, systemImage: "exclamationmark.bubble",
                     defaultVisible: true, order: 20),
        MapLayerInfo(id: chasers, title: "Chasers and spotters", group: .weather, systemImage: "person.2.wave.2",
                     defaultVisible: true, order: 30),
        MapLayerInfo(id: area, title: "My monitoring area", group: .weather, systemImage: "scope",
                     defaultVisible: true, order: 40),
        MapLayerInfo(id: counties, title: "County lines", group: .places, systemImage: "square.dashed",
                     defaultVisible: false, offline: true, order: 0),
        MapLayerInfo(id: cwa, title: "N W S office areas", group: .places, systemImage: "building.columns",
                     defaultVisible: false, offline: true, order: 1),
        MapLayerInfo(id: states, title: "State lines", group: .places, systemImage: "square.split.2x1",
                     defaultVisible: true, offline: true, order: 2),
        MapLayerInfo(id: country, title: "Country lines", group: .places, systemImage: "flag",
                     defaultVisible: true, offline: true, order: 3),
        MapLayerInfo(id: downloadTest, title: "Download test (ND and NE counties)", group: .tools,
                     systemImage: "arrow.down.circle", defaultVisible: false, offline: true, order: 900),
    ]

    public static func layer(_ id: String) -> MapLayerInfo {
        layers.first { $0.id == id } ?? MapLayerInfo(id: id, title: id, group: .tools, systemImage: "square")
    }

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Map",
        settingsPages: [SettingsPage(id: settingsPage, title: "Map", systemImage: "map", order: 100)],
        mapLayers: layers,
        jobs: [BackgroundJob(id: updateJob, title: "Check for map file updates", everySeconds: 12 * 3600, dataUse: .light,
                             onlyWhileMonitoring: false)])
}
