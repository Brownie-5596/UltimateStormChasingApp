import Foundation
import ChaseKit
import MapCore

/// Module manifest and ids (registered by `App/Features/MapPlaces/PlacesModule.swift`).
public enum PlacesInfo {
    public static let moduleID = "places"
    public static let section = "chase.places"
    public static let settingsPage = "places.settings"
    public static let refreshJob = "places.refresh"

    // Map layers (ids start with the module id).
    public static let gas = "places.gas"
    public static let shelter = "places.shelter"
    public static let overpasses = "places.overpasses"
    public static let pullOffs = "places.pulloffs"
    public static let viewpoints = "places.viewpoints"
    public static let chaseability = "places.chaseability"

    public static let layers: [MapLayerInfo] = [
        MapLayerInfo(id: chaseability, title: "Chaseability", group: .places, systemImage: "hexagon", offline: true, order: 5),
        MapLayerInfo(id: gas, title: "Gas stations", group: .places, systemImage: "fuelpump", defaultVisible: true,
                     offline: true, order: 40),
        MapLayerInfo(id: shelter, title: "Hail cover & sturdy buildings", group: .places, systemImage: "house.lodge", offline: true, order: 30),
        MapLayerInfo(id: overpasses, title: "Overpasses (check for people)", group: .places, systemImage: "person.2.wave.2",
                     offline: true, order: 25),
        MapLayerInfo(id: pullOffs, title: "Pull-off spots", group: .places, systemImage: "parkingsign", defaultVisible: true,
                     offline: true, order: 50),
        MapLayerInfo(id: viewpoints, title: "Viewpoints", group: .places, systemImage: "binoculars", offline: true, order: 20),
    ]

    public static func layer(_ id: String) -> MapLayerInfo { layers.first { $0.id == id }! }

    /// The download manager's entry (GitHub release `layers-places`).
    public static let package = LayerPackage(
        id: moduleID, title: "Places",
        detail: "Gas stations and the last-gas warning, hail cover, sturdy buildings, viewpoints and the chaseability map.")

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Map places",
        sections: [ModuleSection(id: section, tab: .chase, title: "Places", systemImage: "fuelpump", order: 25)],
        settingsPages: [SettingsPage(id: settingsPage, title: "Gas, hail cover & viewpoints", systemImage: "fuelpump", order: 31)],
        mapLayers: layers,
        jobs: [
            // Open and closed change with the clock (local work, no network).
            BackgroundJob(id: refreshJob, title: "Update open and closed places", everySeconds: 300, dataUse: .none,
                          onlyWhileMonitoring: false),
        ])

    /// On every hail cover card and list.
    public static let overpassNote = "Never park under an overpass: it blocks the road for people behind you, and in a tornado the wind under it is stronger."
}
