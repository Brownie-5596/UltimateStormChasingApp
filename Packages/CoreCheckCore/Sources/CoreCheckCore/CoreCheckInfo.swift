import Foundation
import ChaseKit
import MapCore
import StormRadioCore
import MapToolsCore

/// Module manifest and ids (registered by `App/Features/CoreCheck/CoreCheckModule.swift`).
public enum CoreCheckInfo {
    public static let moduleID = "corecheck"
    public static let section = "chase.corecheck"
    public static let settingsPage = "corecheck.settings"
    public static let job = "corecheck.watch"

    public static let cores = "corecheck.cores"
    public static let tops = "corecheck.tops"

    public static let layers: [MapLayerInfo] = [
        MapLayerInfo(id: cores, title: "Storm cores", group: .weather, systemImage: "cloud.hail", defaultVisible: true, order: 60),
        MapLayerInfo(id: tops, title: "Echo tops", group: .weather, systemImage: "arrow.up.to.line", order: 61),
    ]

    public static func layer(_ id: String) -> MapLayerInfo { layers.first { $0.id == id }! }

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Core check",
        sections: [ModuleSection(id: section, tab: .chase, title: "Core check", systemImage: "cloud.hail", order: 6)],
        settingsPages: [SettingsPage(id: settingsPage, title: "Core check", systemImage: "cloud.hail", order: 36)],
        mapLayers: layers,
        // An alert: Data Saver never slows it. It only downloads with a storm near you.
        jobs: [BackgroundJob(id: job, title: "Storm core next to you", everySeconds: 60, dataUse: .alert)])
}

/// What the storm cores layer reads. The app's `CoreCheckCenter` fills it.
public final class CoreStore: @unchecked Sendable {
    private let lock = NSLock()
    private var _scan: CoreScan?
    public init() {}
    public var scan: CoreScan? {
        get { lock.lock(); defer { lock.unlock() }; return _scan }
        set { lock.lock(); defer { lock.unlock() }; _scan = newValue }
    }
}

/// Outlines of the radar's storm cores. Tap one for its core check.
public struct StormCoresLayer: MapLayerModule {
    public static let source = CoreCheckInfo.cores
    /// Taken off the map when the scan is older than this.
    public static let goneAfter: TimeInterval = 15 * 60
    public let info = CoreCheckInfo.layer(CoreCheckInfo.cores)
    public let presets: Set<String> = [MapPreset.chaseID]
    public let legend = [MapLegendItem("Radar shows rotation, or hail 1.75 in or bigger", color: "#FF3B30", swatch: .fill),
                         MapLegendItem("Other storm cores (not a sign that they're safe)", color: "#FF9F0A", swatch: .fill),
                         MapLegendItem("Radar data over 5 minutes old", color: "#8E8E93", swatch: .dashed)]
    let store: CoreStore

    public init(store: CoreStore) { self.store = store }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let width = JSONValue.num(2.5 * env.scale)
        return [
            MapStyleLayer(id: "\(info.id).fill", kind: .fill, source: Self.source, paint: ["fill-color": ["get", "color"], "fill-opacity": 0.12]),
            MapStyleLayer(id: "\(info.id).line", kind: .line, source: Self.source, filter: ["==", ["get", "old"], 0],
                          layout: ["line-join": "round"], paint: ["line-color": ["get", "color"], "line-width": width]),
            MapStyleLayer(id: "\(info.id).old", kind: .line, source: Self.source, filter: ["==", ["get", "old"], 1],
                          paint: ["line-color": ["get", "color"], "line-width": width, "line-dasharray": [2, 2]]),
        ]
    }

    /// Storm outlines within 250 miles of `near`, where radar last saw them.
    public static func geoJSON(_ scan: CoreScan?, near: GeoPoint?, limits: CoreLimits, now: Date) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        guard let scan, now.timeIntervalSince(scan.time) <= goneAfter else { return b }
        let old = now.timeIntervalSince(scan.time) > limits.oldMinutes * 60
        for c in scan.storms where near.map({ Geo.distanceMiles($0, c.center) <= 250 }) ?? true {
            let bad = (c.mesh ?? 0) >= limits.hail || CoreVerdict.rotation(c, limits).level == .stayOut
            b.shape(GeoShape(ring: c.outline), id: c.id, properties: ["id": .string(c.id), "old": .int(old ? 1 : 0),
                                                                      "color": .string(old ? "#8E8E93" : bad ? "#FF3B30" : "#FF9F0A")])
        }
        return b
    }

    public func card(for f: MapFeature) -> MapDetailCard? { f.string("id").flatMap { card(id: $0, now: Date()) } }

    func card(id: String, now: Date) -> MapDetailCard? {
        guard let scan = store.scan, let c = scan.storms.first(where: { $0.id == id }) else { return nil }
        return MapDetailCard(id: "corecheck.\(id)", title: "Storm core", subtitle: "Radar from \(RouteWords.ago(now.timeIntervalSince(scan.time)))",
                             systemImage: "cloud.hail", color: "#FF9F0A",
                             rows: [.init("Hail (radar estimate)", c.mesh.map(HailWords.estimate) ?? "Not known"),
                                    .init("Tornado chance", c.probTor.map { "\(Int($0.rounded()))%" } ?? "Not known")],
                             text: "This isn't the verdict. Open the core check for that.",
                             actions: [.init("Core check", systemImage: "cloud.hail", .route("\(CoreCheckInfo.moduleID):\(id)"))])
    }
}

/// NOAA's national echo tops picture (18 dBZ), about 10 to 50 KB a tile. For looking only: the verdict doesn't use it.
public struct EchoTopsLayer: MapLayerModule {
    public let info = CoreCheckInfo.layer(CoreCheckInfo.tops)
    public let legend = [MapLegendItem("Top of the storm 10,000 to 19,000 ft", color: "#7FD6D6", swatch: .fill),
                         MapLegendItem("20,000s", color: "#1A1AE6", swatch: .fill), MapLegendItem("30,000s", color: "#5BB030", swatch: .fill),
                         MapLegendItem("40,000s", color: "#D9D930", swatch: .fill), MapLegendItem("50,000s", color: "#C01515", swatch: .fill),
                         MapLegendItem("60,000 ft and up", color: "#E0E0E0", swatch: .fill),
                         MapLegendItem("The picture has no time on it: with a bad signal it can be old", color: "#8E8E93", swatch: .fill)]

    public init() {}

    static let tiles = "https://opengeo.ncep.noaa.gov/geoserver/conus/conus_neet_v18/ows?service=WMS&version=1.1.1&request=GetMap&layers=conus_neet_v18&styles=&format=image/png&transparent=true&width=256&height=256&srs=EPSG:3857&bbox={bbox-epsg-3857}"

    public func sources(in env: MapEnvironment) -> [MapSource] {
        [.raster("\(info.id).src", tiles: [Self.tiles], tileSize: 256, minzoom: 3, maxzoom: 9, attribution: "NOAA/NWS")]
    }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).raster", kind: .raster, source: "\(info.id).src", paint: ["raster-opacity": 0.55])]
    }
}
