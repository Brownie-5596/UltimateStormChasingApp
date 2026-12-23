import Foundation
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore

enum PlacesStyle {
    static let attribution = "© OpenStreetMap contributors; All the Places; USGS; canopy height © Meta and World Resources Institute"

    static func halo(_ env: MapEnvironment) -> [String: JSONValue] {
        ["text-color": env.pick(onImagery: "#FFFFFF", onMap: env.darkMap || env.night ? "#FFFFFF" : "#1C1C1E"),
         "text-halo-color": .string(env.lightBackground ? "rgba(255,255,255,0.9)" : "rgba(0,0,0,0.8)"), "text-halo-width": 1.2]
    }

    static func symbols(_ env: MapEnvironment, size: Double = 0.85, textFrom zoom: Double, text: String = "name") -> [String: JSONValue] {
        ["icon-image": ["get", "icon"], "icon-size": .num(size * env.scale), "icon-allow-overlap": false,
         "symbol-sort-key": ["coalesce", ["get", "sort"], 5],
         "text-field": ["step", ["zoom"], "", .num(zoom), ["coalesce", ["get", .string(text)], ""]], "text-font": MapFonts.bold,
         "text-size": .num(11 * env.scale), "text-offset": [0, 1.4], "text-anchor": "top", "text-optional": true]
    }
}

// MARK: - Gas

public final class GasLayer: MapLayerModule {
    let store: PlacesStore
    let milesSinceFill: @Sendable () -> Double?

    public init(store: PlacesStore = .shared, milesSinceFill: @escaping @Sendable () -> Double? = { nil }) {
        self.store = store
        self.milesSinceFill = milesSinceFill
    }

    public var info: MapLayerInfo { PlacesInfo.layer(PlacesInfo.gas) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    static let looks: [(key: String, color: String, label: String)] = [
        ("open", MapColors.green, "Open now"), ("unknown", MapColors.gray, "Hours unknown"),
        ("closed", MapColors.red, "Closed now, or marked closed by you"),
    ]
    public var legend: [MapLegendItem] { Self.looks.map { MapLegendItem($0.label, color: $0.color, swatch: .icon, systemName: "fuelpump.fill") } }
    public var images: [MapImage] {
        Self.looks.map { MapImage(name: "places.gas.\($0.key)", systemName: "fuelpump.fill", background: $0.color, size: 24) }
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(PlacesInfo.gas)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).points", kind: .symbol, source: info.id, minzoom: 8, layout: PlacesStyle.symbols(env, textFrom: 11),
                       paint: PlacesStyle.halo(env))]
    }

    public static func geoJSON(_ store: PlacesStore, now: Date = Date()) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        let s = store.settings
        for p in store.items where p.kind == .gas && store.shows(p, now: now, settings: s) {
            let mark = store.mine.mark(p.id)
            let open = mark?.tags.contains(.closed) == true ? "closed" : p.openState(at: now).map { $0.isOpen ? "open" : "closed" } ?? "unknown"
            b.point(p.point, properties: ["pid": .string(p.id), "icon": .string("places.gas.\(open)"), "name": .string(p.b ?? p.title),
                                          "sort": .int(open == "open" ? 1 : open == "unknown" ? 2 : 3)])
        }
        return b
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        f.string("pid").flatMap(store.item).map { PlaceCards.gas($0, mark: store.mine.mark($0.id)) }
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { store.lastGasAlerts(ahead, milesSinceFill: milesSinceFill) }
}

// MARK: - Hail cover

public final class HailCoverLayer: MapLayerModule {
    let store: PlacesStore
    public init(store: PlacesStore = .shared) { self.store = store }

    public var info: MapLayerInfo { PlacesInfo.layer(PlacesInfo.shelter) }

    static let kinds: [(kind: PlaceItem.Kind, label: String)] = [
        (.garage, "Parking garage"), (.carwash, "Car wash"), (.covered, "Covered parking"), (.roof, "Big roof or overhang"), (.gas, "Gas station canopy"),
    ]
    static let fits: [(key: String, color: String)] = [("fits", MapColors.green), ("tight", MapColors.orange), ("low", MapColors.red), ("unknown", MapColors.gray)]

    public var legend: [MapLegendItem] {
        Self.kinds.map { MapLegendItem($0.label, color: MapColors.gray, swatch: .icon, systemName: PlaceCards.coverSymbol($0.kind)) } + [
            MapLegendItem("Your truck fits", color: MapColors.green, swatch: .dot), MapLegendItem("Very tight", color: MapColors.orange, swatch: .dot),
            MapLegendItem("Too low", color: MapColors.red, swatch: .dot), MapLegendItem("Clearance unknown", color: MapColors.gray, swatch: .dot),
            MapLegendItem("Sturdy building (tornado, last choice)", color: MapColors.purple, swatch: .icon, systemName: "building.2.fill"),
        ]
    }

    public var images: [MapImage] {
        Self.kinds.flatMap { k in
            Self.fits.map { MapImage(name: "places.shelter.\(k.kind.rawValue).\($0.key)", systemName: PlaceCards.coverSymbol(k.kind), background: $0.color, size: 24) }
        } + [MapImage(name: "places.shelter.sturdy", systemName: "building.2.fill", background: MapColors.purple, size: 20),
             MapImage(name: "places.shelter.storm", systemName: "tornado", background: MapColors.purple, size: 24)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(info.id)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).sturdy", kind: .symbol, source: info.id, minzoom: 10.5, filter: ["==", ["get", "sturdy"], 1],
                       layout: PlacesStyle.symbols(env, size: 0.75, textFrom: 13), paint: PlacesStyle.halo(env)),
         MapStyleLayer(id: "\(info.id).cover", kind: .symbol, source: info.id, minzoom: 8, filter: ["!=", ["get", "sturdy"], 1],
                       layout: PlacesStyle.symbols(env, textFrom: 12), paint: PlacesStyle.halo(env))]
    }

    public static func geoJSON(_ store: PlacesStore, now: Date = Date()) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        let s = store.settings
        for p in store.items {
            guard let kind = p.kind else { continue }
            if kind.isSturdy {
                b.point(p.point, properties: ["pid": .string(p.id), "sturdy": 1, "name": .string(p.title), "sort": .int(kind == .storm ? 1 : 6),
                                              "icon": .string(kind == .storm ? "places.shelter.storm" : "places.shelter.sturdy")])
            } else if store.showsAsCover(p, now: now, settings: s) {
                let key: String, sort: Int
                switch Clearance.check(p.clearanceFeet, truckInches: s.truckHeightInches) {
                case .fits: key = "fits"; sort = 1
                case .tight: key = "tight"; sort = 3
                case .tooLow: key = "low"; sort = 5
                case .unknown: key = "unknown"; sort = kind == .gas ? 4 : 2
                }
                b.point(p.point, properties: ["pid": .string(p.id), "sturdy": 0, "name": .string(p.title), "sort": .int(sort),
                                              "icon": .string("places.shelter.\(kind.rawValue).\(key)")])
            }
        }
        return b
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let p = f.string("pid").flatMap(store.item), let kind = p.kind else { return nil }
        if kind.isSturdy { return PlaceCards.sturdy(p) }
        let s = store.nearest(to: p.point, count: 1, within: 30) { $0.kind?.isSturdy == true }.first
        return PlaceCards.cover(p, truckInches: store.settings.truckHeightInches, sturdy: s.map { ($0.item, $0.miles, $0.bearing) })
    }
}

// MARK: - Overpasses

/// The highway overpasses from the Roads files (spec 03), to check for people sheltering under them.
public struct OverpassesLayer: MapLayerModule {
    public init() {}
    public var info: MapLayerInfo { PlacesInfo.layer(PlacesInfo.overpasses) }
    public var legend: [MapLegendItem] {
        [MapLegendItem("Overpass (needs the Roads download)", color: MapColors.orange, swatch: .icon, systemName: "person.2.wave.2")]
    }
    public var images: [MapImage] { [MapImage(name: "places.overpasses.icon", systemName: "person.2.wave.2", background: MapColors.orange, size: 22)] }

    private func files(_ env: MapEnvironment) -> [OfflineLayerFile] { env.files(for: RoadsInfo.moduleID) }

    public func sources(in env: MapEnvironment) -> [MapSource] {
        MapLayerKit.perFileSources(layerID: info.id, files: files(env), attribution: "National Bridge Inventory")
    }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let t = MapStyleLayer(id: "\(info.id).points", kind: .symbol, source: nil, sourceLayer: "bridges", minzoom: 10,
                              filter: ["==", ["get", "kind"], "overpass"],
                              layout: ["icon-image": "places.overpasses.icon", "icon-size": .num(0.85 * env.scale), "icon-allow-overlap": false,
                                       "text-field": ["step", ["zoom"], "", 13, ["coalesce", ["get", "crosses"], ""]], "text-font": MapFonts.regular,
                                       "text-size": .num(11 * env.scale), "text-offset": [0, 1.4], "text-anchor": "top", "text-optional": true],
                              paint: PlacesStyle.halo(env))
        return MapLayerKit.perFileLayers(layerID: info.id, files: files(env), templates: [t])
    }

    public func card(for f: MapFeature) -> MapDetailCard? { PlaceCards.overpass(f) }
}

// MARK: - Pull-offs

/// Your saved pull-off spots, and the mapped rest areas.
public final class PullOffsLayer: MapLayerModule {
    let store: PlacesStore
    public init(store: PlacesStore = .shared) { self.store = store }

    public var info: MapLayerInfo { PlacesInfo.layer(PlacesInfo.pullOffs) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }
    public var legend: [MapLegendItem] {
        [MapLegendItem("Your pull-off spot", color: MapColors.blue, swatch: .icon, systemName: "parkingsign"),
         MapLegendItem("Rest area", color: MapColors.teal, swatch: .icon, systemName: "bed.double.fill")]
    }
    public var images: [MapImage] {
        [MapImage(name: "places.pulloffs.mine", systemName: "parkingsign", background: MapColors.blue, size: 26),
         MapImage(name: "places.pulloffs.rest", systemName: "bed.double.fill", background: MapColors.teal, size: 22)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(info.id)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).points", kind: .symbol, source: info.id, minzoom: 7, layout: PlacesStyle.symbols(env, textFrom: 11),
                       paint: PlacesStyle.halo(env))]
    }

    public static func geoJSON(_ store: PlacesStore) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        for p in store.items where p.kind == .rest {
            b.point(p.point, properties: ["pid": .string(p.id), "icon": "places.pulloffs.rest", "name": .string(p.title), "sort": 4])
        }
        for p in store.mine.contents.pullOffs {
            b.point(p.point, properties: ["mine": .string(p.id), "icon": "places.pulloffs.mine", "name": .string(p.title), "sort": 1])
        }
        return b
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        if let id = f.string("mine") { return store.mine.contents.pullOffs.first { $0.id == id }.map { PlaceCards.pullOff($0) } }
        return f.string("pid").flatMap(store.item).map { PlaceCards.rest($0) }
    }
}

// MARK: - Viewpoints

public final class ViewpointsLayer: MapLayerModule {
    let store: PlacesStore
    public init(store: PlacesStore = .shared) { self.store = store }

    public var info: MapLayerInfo { PlacesInfo.layer(PlacesInfo.viewpoints) }

    static let looks: [(from: Int, key: String, label: String)] = [
        (15, "great", "Great view, 15 miles or more"), (8, "good", "Good view, 8 to 15 miles"), (4, "fair", "Fair view, 4 to 8 miles"), (0, "short", "Shorter"),
    ]
    public var legend: [MapLegendItem] {
        Self.looks.map { MapLegendItem($0.label, color: PlaceCards.viewColor($0.from), swatch: .icon, systemName: "binoculars.fill") }
    }
    public var images: [MapImage] {
        Self.looks.map { MapImage(name: "places.viewpoints.\($0.key)", systemName: "binoculars.fill", background: PlaceCards.viewColor($0.from), size: 24) }
    }

    private func files(_ env: MapEnvironment) -> [OfflineLayerFile] { env.files(for: PlacesInfo.moduleID) }

    public func sources(in env: MapEnvironment) -> [MapSource] {
        MapLayerKit.perFileSources(layerID: info.id, files: files(env), attribution: PlacesStyle.attribution)
    }

    /// Miles toward the picked direction (the same average as `ViewSpot.toward`), or the best direction.
    static func miles(_ direction: Int) -> JSONValue {
        func toward(_ k: Int) -> JSONValue {
            let v: (Int) -> JSONValue = { ["coalesce", ["get", .string("v\(($0 + 16) % 16)")], 0] }
            return ["round", ["/", ["+", v(k - 1), ["*", 2, v(k)], v(k + 1)], 4]]
        }
        if direction >= 0 { return toward(direction) }
        return .array(["max"] + (0..<8).map { toward($0 * 2) })
    }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let s = store.settings
        let mi = Self.miles(s.viewDirection)
        let t = MapStyleLayer(id: "\(info.id).points", kind: .symbol, source: nil, sourceLayer: "viewpoints", minzoom: 7,
                              filter: [">=", mi, .int(s.viewMinMiles)],
                              layout: ["icon-image": ["step", mi, "places.viewpoints.short", 4, "places.viewpoints.fair", 8, "places.viewpoints.good",
                                                      15, "places.viewpoints.great"],
                                       "icon-size": .num(0.8 * env.scale), "icon-allow-overlap": false, "symbol-sort-key": ["-", 0, mi],
                                       "text-field": ["step", ["zoom"], "", 10, ["concat", ["to-string", mi], " mi"]], "text-font": MapFonts.bold,
                                       "text-size": .num(11 * env.scale), "text-offset": [0, 1.4], "text-anchor": "top", "text-optional": true],
                              paint: PlacesStyle.halo(env))
        return MapLayerKit.perFileLayers(layerID: info.id, files: files(env), templates: [t])
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        let miles = (0..<16).map { Int(f.double("v\($0)") ?? 0) }
        return PlaceCards.viewpoint(ViewSpot(point: f.location ?? f.tap, road: f.string("road") ?? "", surface: f.string("sf") ?? "",
                                             riseFeet: Int(f.double("rise") ?? 0), miles: miles), toward: store.settings.viewDirection)
    }
}

// MARK: - Chaseability

public final class ChaseabilityLayer: MapLayerModule {
    let score: ChaseScore
    public init(score: ChaseScore) { self.score = score }

    public var info: MapLayerInfo { PlacesInfo.layer(PlacesInfo.chaseability) }
    public var legend: [MapLegendItem] { ChaseScore.stops.map { MapLegendItem("\($0.label) (about \($0.score))", color: $0.color, swatch: .fill) } }

    private func files(_ env: MapEnvironment) -> [OfflineLayerFile] { env.files(for: PlacesInfo.moduleID) }

    public func sources(in env: MapEnvironment) -> [MapSource] {
        MapLayerKit.perFileSources(layerID: info.id, files: files(env), attribution: PlacesStyle.attribution)
    }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        var color: [JSONValue] = ["interpolate", ["linear"], score.expression]
        for s in ChaseScore.stops { color += [.int(s.score), .string(s.color)] }
        let fill = MapStyleLayer(id: "\(info.id).fill", kind: .fill, source: nil, sourceLayer: "hexes", minzoom: 4,
                                 paint: ["fill-color": .array(color), "fill-opacity": ["interpolate", ["linear"], ["zoom"], 6, 0.55, 11, 0.35, 14, 0.15],
                                         "fill-antialias": false])
        let edge = MapStyleLayer(id: "\(info.id).edge", kind: .line, source: nil, sourceLayer: "hexes", minzoom: 9,
                                 paint: ["line-color": env.pick(onImagery: "#FFFFFF", onMap: "#636366"), "line-opacity": 0.35, "line-width": 0.5])
        return MapLayerKit.perFileLayers(layerID: info.id, files: files(env), templates: [fill, edge])
    }

    public func card(for f: MapFeature) -> MapDetailCard? { PlaceCards.hexagon(f, score: score) }
}
