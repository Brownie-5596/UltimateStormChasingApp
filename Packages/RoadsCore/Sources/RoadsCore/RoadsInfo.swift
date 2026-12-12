import Foundation
import ChaseKit
import MapCore

/// Module manifest and ids (registered by `App/Features/MapRoads/RoadsModule.swift`).
public enum RoadsInfo {
    public static let moduleID = "roads"
    public static let settingsPage = "roads.settings"
    public static let drivenJob = "roads.driven"

    // Map layers (ids start with the module id).
    public static let surface = "roads.surface"
    public static let speeds = "roads.speeds"
    public static let intersections = "roads.intersections"
    public static let railroads = "roads.railroads"
    public static let bridges = "roads.bridges"
    public static let rivers = "roads.rivers"
    public static let driven = "roads.driven"
    public static let corrections = "roads.corrections"

    public static let layers: [MapLayerInfo] = [
        MapLayerInfo(id: surface, title: "Road surface", group: .roads, systemImage: "road.lanes", defaultVisible: true,
                     offline: true, order: 10),
        MapLayerInfo(id: intersections, title: "Stop signs & intersections", group: .roads, systemImage: "octagon",
                     defaultVisible: true, offline: true, order: 20),
        MapLayerInfo(id: railroads, title: "Railroads & crossings", group: .roads, systemImage: "tram", defaultVisible: true,
                     offline: true, order: 30),
        MapLayerInfo(id: rivers, title: "Big rivers & crossings", group: .roads, systemImage: "water.waves",
                     defaultVisible: false, offline: true, order: 40),
        MapLayerInfo(id: bridges, title: "Bridges & overpasses", group: .roads, systemImage: "road.lanes.curved.right",
                     defaultVisible: false, offline: true, order: 50),
        MapLayerInfo(id: speeds, title: "Speed limits", group: .roads, systemImage: "gauge.with.dots.needle.50percent",
                     defaultVisible: false, offline: true, order: 60),
        MapLayerInfo(id: driven, title: "Roads I've driven", group: .roads, systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                     defaultVisible: false, order: 70),
        MapLayerInfo(id: corrections, title: "My road fixes", group: .roads, systemImage: "pencil.and.outline",
                     defaultVisible: true, order: 80),
    ]

    public static func layer(_ id: String) -> MapLayerInfo { layers.first { $0.id == id }! }

    /// The download manager's entry (GitHub release `layers-roads`).
    public static let package = LayerPackage(
        id: moduleID, title: "Roads",
        detail: "Road surface (paved, gravel, dirt, minimum maintenance), stop signs, railroad crossings, bridges, big-river crossings and the driving alerts.")

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Map roads",
        settingsPages: [SettingsPage(id: settingsPage, title: "Roads & driving alerts", systemImage: "road.lanes", order: 30)],
        mapLayers: layers,
        jobs: [
            // Adds the newest GPS track to "Roads I've driven" (local work, no network).
            BackgroundJob(id: drivenJob, title: "Update roads I've driven", everySeconds: 600, dataUse: .none,
                          onlyWhileMonitoring: false),
        ])
}
