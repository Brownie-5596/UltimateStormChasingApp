import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// Shared bits of the roads layers: the downloaded files and the per-file helpers.
enum RoadsStyle {
    static let package = RoadsInfo.moduleID

    static func files(_ env: MapEnvironment) -> [OfflineLayerFile] { env.files(for: package) }

    static func sources(_ layerID: String, _ env: MapEnvironment) -> [MapSource] {
        MapLayerKit.perFileSources(layerID: layerID, files: files(env),
                                   attribution: "© OpenStreetMap contributors; state DOTs; FRA; NBI")
    }

    static func layers(_ layerID: String, _ env: MapEnvironment, _ templates: [MapStyleLayer]) -> [MapStyleLayer] {
        MapLayerKit.perFileLayers(layerID: layerID, files: files(env), templates: templates)
    }

    /// Strips the per-file suffix: "roads.surface.line.nd" → "roads.surface.line" ("….chase" for the six-state file).
    static func template(_ styleLayerID: String) -> String {
        let parts = styleLayerID.split(separator: ".")
        guard parts.count > 3 else { return styleLayerID }
        return parts.dropLast().joined(separator: ".")
    }

    static func classColor() -> JSONValue {
        var m: [JSONValue] = ["match", ["get", "c"]]
        for c in RoadClass.allCases where c != .unknown {
            m.append(.string(c.rawValue))
            m.append(.string(c.color))
        }
        m.append(.string(RoadClass.unknown.color))
        return .array(m)
    }

    static func icon(_ name: String, _ size: Double, _ env: MapEnvironment, minzoomText: Double? = nil) -> [String: JSONValue] {
        ["icon-image": .string(name), "icon-size": .num(size * env.scale), "icon-allow-overlap": true, "icon-ignore-placement": true]
    }

    static func halo(_ env: MapEnvironment) -> [String: JSONValue] {
        ["text-color": env.pick(onImagery: "#FFFFFF", onMap: "#1C1C1E"),
         "text-halo-color": .string(env.overImagery ? "rgba(0,0,0,0.8)" : "rgba(255,255,255,0.9)"), "text-halo-width": 1.2]
    }

    static func width(_ base: Double) -> JSONValue {
        ["interpolate", ["linear"], ["zoom"], 7, .num(base * 0.4), 10, .num(base), 13, .num(base * 2), 16, .num(base * 4)]
    }
}

// MARK: - Road surface

/// Paved / gravel / dirt / trail / minimum maintenance, with the places the surface changes, dead ends and gates.
/// Driving alerts: pavement ends, minimum maintenance or trail ahead, dead end, gate.
public final class RoadSurfaceLayer: MapLayerModule {
    let store: RoadsAheadStore
    let overrides: () -> [(edge: Int, way: Int64, cls: RoadClass)]

    public init(store: RoadsAheadStore = .shared, overrides: @escaping () -> [(edge: Int, way: Int64, cls: RoadClass)] = { [] }) {
        self.store = store
        self.overrides = overrides
    }

    public var info: MapLayerInfo { RoadsInfo.layer(RoadsInfo.surface) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        RoadClass.allCases.map { MapLegendItem($0.title, color: $0.color, swatch: $0.dashed ? .dashed : .line) } + [
            MapLegendItem("Surface changes", color: RoadClass.gravel.color, swatch: .icon, systemName: "road.lanes"),
            MapLegendItem("Dead end", color: "#FF9500", swatch: .icon, systemName: "arrow.uturn.backward"),
            MapLegendItem("Gate", color: "#A2845E", swatch: .icon, systemName: "lock.fill"),
        ]
    }

    public var images: [MapImage] {
        [MapImage(name: "roads.surface.change", systemName: "road.lanes", background: RoadClass.gravel.color, size: 22),
         MapImage(name: "roads.surface.deadend", systemName: "arrow.uturn.backward", background: "#FF9500", size: 20),
         MapImage(name: "roads.surface.gate", systemName: "lock.fill", background: "#A2845E", size: 20)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { RoadsStyle.sources(info.id, env) }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let id = info.id
        var t: [MapStyleLayer] = [
            // Wide and nearly invisible, so a tap near a road finds it.
            MapStyleLayer(id: "\(id).hit", kind: .line, source: nil, sourceLayer: "roads", minzoom: 9,
                          paint: ["line-color": "#000000", "line-opacity": 0.01, "line-width": 18]),
            MapStyleLayer(id: "\(id).casing", kind: .line, source: nil, sourceLayer: "roads", minzoom: 8,
                          filter: ["!=", ["get", "c"], "paved"],
                          layout: ["line-cap": "round", "line-join": "round"],
                          paint: ["line-color": .string(env.overImagery ? "#000000" : "#FFFFFF"), "line-opacity": 0.45,
                                  "line-width": RoadsStyle.width(3.2)]),
            MapStyleLayer(id: "\(id).line", kind: .line, source: nil, sourceLayer: "roads", minzoom: 7,
                          filter: ["all", ["match", ["get", "c"], ["trail", "minmaint"], false, true], ["!", ["has", "seas"]]],
                          layout: ["line-cap": "round", "line-join": "round"],
                          paint: ["line-color": RoadsStyle.classColor(),
                                  "line-opacity": ["match", ["get", "c"], "paved", 0.55, "unknown", 0.6, 0.95],
                                  "line-width": ["match", ["get", "c"], "paved", RoadsStyle.width(1.2), RoadsStyle.width(1.8)]]),
            MapStyleLayer(id: "\(id).dash", kind: .line, source: nil, sourceLayer: "roads", minzoom: 9,
                          filter: ["any", ["match", ["get", "c"], ["trail", "minmaint"], true, false], ["has", "seas"]],
                          paint: ["line-color": RoadsStyle.classColor(), "line-width": RoadsStyle.width(1.8),
                                  "line-dasharray": [2, 1.5]]),
        ]
        let fixes = overrides()
        if !fixes.isEmpty {
            var color: [JSONValue] = ["case"]
            var any: [JSONValue] = ["any"]
            for f in fixes.prefix(500) {
                let match: JSONValue = ["all", ["==", ["id"], .int(f.edge)], ["==", ["get", "osm"], .int(Int(f.way))]]
                color.append(match)
                color.append(.string(f.cls.color))
                any.append(match)
            }
            color.append("#34C759")
            t.append(MapStyleLayer(id: "\(id).fixed", kind: .line, source: nil, sourceLayer: "roads", minzoom: 7,
                                   filter: .array(any), layout: ["line-cap": "round"],
                                   paint: ["line-color": .array(color), "line-width": RoadsStyle.width(2.4)]))
        }
        t += [
            MapStyleLayer(id: "\(id).changes", kind: .symbol, source: nil, sourceLayer: "changes", minzoom: 11,
                          layout: RoadsStyle.icon("roads.surface.change", 0.9, env).merging([
                              "text-field": ["step", ["zoom"], "", 13, ["get", "label"]], "text-font": MapFonts.bold,
                              "text-size": .num(11 * env.scale), "text-offset": [0, 1.4], "text-anchor": "top",
                              "text-optional": true]) { a, _ in a },
                          paint: RoadsStyle.halo(env)),
            MapStyleLayer(id: "\(id).deadends", kind: .symbol, source: nil, sourceLayer: "deadends", minzoom: 11,
                          layout: RoadsStyle.icon("roads.surface.deadend", 0.85, env)),
            MapStyleLayer(id: "\(id).gates", kind: .symbol, source: nil, sourceLayer: "gates", minzoom: 12,
                          layout: RoadsStyle.icon("roads.surface.gate", 0.85, env)),
        ]
        return RoadsStyle.layers(id, env, t)
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        switch RoadsStyle.template(f.styleLayerID) {
        case "\(info.id).changes": return RoadCards.change(f, layerID: info.id)
        case "\(info.id).deadends": return RoadCards.deadEnd(f, layerID: info.id)
        case "\(info.id).gates": return RoadCards.gate(f, layerID: info.id)
        default: return RoadCards.road(f, layerID: info.id, overrides: overrides())
        }
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] {
        store.alerts(ahead, kinds: [.pavementEnds, .minimumMaintenance, .deadEnd, .gate], layerID: info.id)
    }
}

// MARK: - Intersections

/// Stop signs (mapped or assumed), T intersections and uncontrolled intersections on rural roads.
/// Driving alerts: stop sign, road ends at a T, uncontrolled intersection.
public final class RoadIntersectionsLayer: MapLayerModule {
    let store: RoadsAheadStore
    public init(store: RoadsAheadStore = .shared) { self.store = store }

    public var info: MapLayerInfo { RoadsInfo.layer(RoadsInfo.intersections) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    static let looks: [(kind: String, image: String, symbol: String, color: String, label: String)] = [
        ("stop", "roads.intersections.stop", "hand.raised.fill", "#FF3B30", "Stop sign (mapped)"),
        ("all_way_stop", "roads.intersections.allway", "hand.raised.fill", "#C9342B", "All-way stop"),
        ("yield", "roads.intersections.yield", "arrowtriangle.down.fill", "#FF9500", "Yield"),
        ("stop_assumed", "roads.intersections.assumed", "hand.raised", "#FF9500", "Probable stop (assumed)"),
        ("t_end", "roads.intersections.t", "arrow.triangle.branch", "#FF9500", "Road ends at a T"),
        ("uncontrolled", "roads.intersections.uncontrolled", "exclamationmark", "#D4A600", "Uncontrolled"),
    ]

    public var legend: [MapLegendItem] { Self.looks.map { MapLegendItem($0.label, color: $0.color, swatch: .icon, systemName: $0.symbol) } }
    public var images: [MapImage] { Self.looks.map { MapImage(name: $0.image, systemName: $0.symbol, background: $0.color, size: 22) } }

    public func sources(in env: MapEnvironment) -> [MapSource] { RoadsStyle.sources(info.id, env) }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        var image: [JSONValue] = ["match", ["get", "kind"]]
        for l in Self.looks.dropLast() {
            image.append(.string(l.kind))
            image.append(.string(l.image))
        }
        image.append(.string(Self.looks.last!.image))
        let t = MapStyleLayer(id: "\(info.id).points", kind: .symbol, source: nil, sourceLayer: "junctions", minzoom: 12,
                              layout: ["icon-image": .array(image), "icon-size": .num(0.8 * env.scale),
                                       "icon-allow-overlap": true, "icon-ignore-placement": true,
                                       "symbol-sort-key": ["match", ["get", "kind"], "stop", 0, "all_way_stop", 0, 5]])
        return RoadsStyle.layers(info.id, env, [t])
    }

    public func card(for f: MapFeature) -> MapDetailCard? { RoadCards.junction(f, layerID: info.id) }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] {
        store.alerts(ahead, kinds: [.stop, .tIntersection, .uncontrolled], layerID: info.id)
    }
}

// MARK: - Railroads

public final class RailroadsLayer: MapLayerModule {
    let store: RoadsAheadStore
    public init(store: RoadsAheadStore = .shared) { self.store = store }

    public var info: MapLayerInfo { RoadsInfo.layer(RoadsInfo.railroads) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Main line", color: "#6E6E73", swatch: .dashed), MapLegendItem("Other track", color: "#9A9AA0", swatch: .dashed),
         MapLegendItem("Crossing with gates or lights", color: "#FF3B30", swatch: .icon, systemName: "tram.fill"),
         MapLegendItem("Crossing with signs only", color: "#FFCC00", swatch: .icon, systemName: "tram.fill"),
         MapLegendItem("Crossing with no signs", color: "#8E8E93", swatch: .icon, systemName: "tram.fill")]
    }

    public var images: [MapImage] {
        [MapImage(name: "roads.railroads.active", systemName: "tram.fill", background: "#FF3B30", size: 20),
         MapImage(name: "roads.railroads.signs", systemName: "tram.fill", color: "#1C1C1E", background: "#FFCC00", size: 20),
         MapImage(name: "roads.railroads.none", systemName: "tram.fill", background: "#8E8E93", size: 20)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { RoadsStyle.sources(info.id, env) }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let id = info.id
        let t = [
            MapStyleLayer(id: "\(id).line", kind: .line, source: nil, sourceLayer: "railroads", minzoom: 6,
                          paint: ["line-color": env.pick(onImagery: "#F2F2F7", onMap: "#6E6E73"),
                                  "line-opacity": ["match", ["get", "main"], 1, 0.9, 0.6],
                                  "line-width": ["match", ["get", "main"], 1, RoadsStyle.width(1.8), RoadsStyle.width(1.1)],
                                  "line-dasharray": [3, 1.5]]),
            MapStyleLayer(id: "\(id).crossings", kind: .symbol, source: nil, sourceLayer: "crossings", minzoom: 11,
                          layout: ["icon-image": ["step", ["get", "warn"], "roads.railroads.none", 1, "roads.railroads.signs",
                                                  2, "roads.railroads.active"],
                                   "icon-size": .num(0.8 * env.scale), "icon-allow-overlap": true]),
        ]
        return RoadsStyle.layers(id, env, t)
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        if RoadsStyle.template(f.styleLayerID).hasSuffix(".crossings") {
            return RoadCards.crossing(f, layerID: info.id, busyTrains: store.settings.busyTrainsPerDay)
        }
        return RoadCards.railLine(f, layerID: info.id)
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] {
        store.alerts(ahead, kinds: [.railroad], layerID: info.id)
    }
}

// MARK: - Bridges

/// National Bridge Inventory bridges: overpasses (with clearance underneath) and river/creek bridges.
public struct BridgesLayer: MapLayerModule {
    public init() {}
    public var info: MapLayerInfo { RoadsInfo.layer(RoadsInfo.bridges) }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Overpass", color: "#636366", swatch: .icon, systemName: "road.lanes"),
         MapLegendItem("River or creek bridge", color: "#32ADE6", swatch: .icon, systemName: "water.waves"),
         MapLegendItem("Over a railroad", color: "#8E8E93", swatch: .icon, systemName: "tram")]
    }

    public var images: [MapImage] {
        [MapImage(name: "roads.bridges.overpass", systemName: "road.lanes", background: "#636366", size: 20),
         MapImage(name: "roads.bridges.water", systemName: "water.waves", background: "#32ADE6", size: 18),
         MapImage(name: "roads.bridges.rail", systemName: "tram", background: "#8E8E93", size: 18)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { RoadsStyle.sources(info.id, env) }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let t = MapStyleLayer(id: "\(info.id).points", kind: .symbol, source: nil, sourceLayer: "bridges", minzoom: 10,
                              layout: ["icon-image": ["match", ["get", "kind"], "overpass", "roads.bridges.overpass",
                                                      "water", "roads.bridges.water", "roads.bridges.rail"],
                                       "icon-size": .num(0.75 * env.scale), "icon-allow-overlap": false,
                                       "text-field": ["step", ["zoom"], "", 14, ["coalesce", ["get", "crosses"], ""]],
                                       "text-font": MapFonts.regular, "text-size": .num(10 * env.scale),
                                       "text-offset": [0, 1.3], "text-anchor": "top", "text-optional": true],
                              paint: RoadsStyle.halo(env))
        return RoadsStyle.layers(info.id, env, [t])
    }

    public func card(for f: MapFeature) -> MapDetailCard? { RoadCards.bridge(f, layerID: info.id) }
}

// MARK: - Rivers

/// Big rivers with few crossings; each piece knows the nearest crossing upstream and downstream.
public struct RiversLayer: MapLayerModule {
    public init() {}
    public var info: MapLayerInfo { RoadsInfo.layer(RoadsInfo.rivers) }
    public var presets: Set<String> { [MapPreset.chaseID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Big river (tap: nearest crossings)", color: "#32ADE6", swatch: .line),
         MapLegendItem("Crossing", color: "#32ADE6", swatch: .icon, systemName: "arrow.left.and.right")]
    }

    public var images: [MapImage] {
        [MapImage(name: "roads.rivers.crossing", systemName: "arrow.left.and.right", background: "#0A84FF", size: 20)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { RoadsStyle.sources(info.id, env) }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let id = info.id
        let t = [
            MapStyleLayer(id: "\(id).casing", kind: .line, source: nil, sourceLayer: "rivers", minzoom: 5,
                          layout: ["line-cap": "round"],
                          paint: ["line-color": .string(env.overImagery ? "#000000" : "#FFFFFF"), "line-opacity": 0.5,
                                  "line-width": ["interpolate", ["linear"], ["zoom"], 5, 3, 10, 7, 14, 12]]),
            MapStyleLayer(id: "\(id).line", kind: .line, source: nil, sourceLayer: "rivers", minzoom: 5,
                          layout: ["line-cap": "round"],
                          paint: ["line-color": "#32ADE6", "line-opacity": 0.85,
                                  "line-width": ["interpolate", ["linear"], ["zoom"], 5, 1.5, 10, 4, 14, 8]]),
            MapStyleLayer(id: "\(id).crossings", kind: .symbol, source: nil, sourceLayer: "river_crossings", minzoom: 7,
                          layout: ["icon-image": "roads.rivers.crossing", "icon-size": .num(0.8 * env.scale),
                                   "icon-allow-overlap": true,
                                   "text-field": ["step", ["zoom"], "", 10, ["get", "road"]], "text-font": MapFonts.bold,
                                   "text-size": .num(11 * env.scale), "text-offset": [0, 1.3], "text-anchor": "top",
                                   "text-optional": true],
                          paint: RoadsStyle.halo(env)),
        ]
        return RoadsStyle.layers(id, env, t)
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        RoadsStyle.template(f.styleLayerID).hasSuffix(".crossings") ? RoadCards.riverCrossing(f, layerID: info.id)
                                                                     : RoadCards.river(f, layerID: info.id)
    }
}

// MARK: - Speed limits

/// Posted speed limits along the roads; "55?" where nothing is posted and the state default applies.
public struct SpeedLimitsLayer: MapLayerModule {
    public init() {}
    public var info: MapLayerInfo { RoadsInfo.layer(RoadsInfo.speeds) }

    public var legend: [MapLegendItem] {
        [MapLegendItem("55  posted limit", color: "#FFFFFF", swatch: .fill),
         MapLegendItem("55?  nothing posted: state default", color: "#AEAEB2", swatch: .fill)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { RoadsStyle.sources(info.id, env) }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let t = MapStyleLayer(id: "\(info.id).labels", kind: .symbol, source: nil, sourceLayer: "roads", minzoom: 11,
                              layout: ["symbol-placement": "line", "symbol-spacing": 350,
                                       "text-field": ["case", ["has", "spd"], ["to-string", ["get", "spd"]],
                                                      ["has", "spdd"], ["concat", ["to-string", ["get", "spdd"]], "?"], "?"],
                                       "text-font": MapFonts.bold, "text-size": .num(12 * env.scale),
                                       "text-rotation-alignment": "viewport", "text-keep-upright": true],
                              paint: ["text-color": ["case", ["has", "spd"], "#FFFFFF", "#AEAEB2"],
                                      "text-halo-color": ["case", ["has", "spd"], "#0A84FF", "rgba(0,0,0,0.75)"],
                                      "text-halo-width": 2.5])
        return RoadsStyle.layers(info.id, env, [t])
    }

    public func card(for f: MapFeature) -> MapDetailCard? { RoadCards.road(f, layerID: info.id) }
}

// MARK: - Roads I've driven

public struct DrivenRoadsLayer: MapLayerModule {
    public static let source = "roads.driven"
    public init() {}
    public var info: MapLayerInfo { RoadsInfo.layer(RoadsInfo.driven) }

    public var legend: [MapLegendItem] {
        zip(DrivenRoads.ageTitles, DrivenRoads.ageColors).map { MapLegendItem($0.0, color: $0.1, swatch: .line) }
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        var color: [JSONValue] = ["match", ["get", "age"]]
        for (i, c) in DrivenRoads.ageColors.enumerated().dropLast() {
            color.append(.int(i))
            color.append(.string(c))
        }
        color.append(.string(DrivenRoads.ageColors.last!))
        return [MapStyleLayer(id: "\(info.id).line", kind: .line, source: Self.source,
                              layout: ["line-cap": "round", "line-join": "round", "line-sort-key": ["-", 10, ["get", "age"]]],
                              paint: ["line-color": .array(color), "line-opacity": 0.8,
                                      "line-width": ["interpolate", ["linear"], ["zoom"], 6, 2, 12, 4, 16, 7]])]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        let day = f.string("day") ?? "?"
        let age = Int(f.double("age") ?? 4)
        return MapDetailCard(id: "driven:\(day)", title: "You drove here", subtitle: day,
                             systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                             color: DrivenRoads.ageColors[max(0, min(4, age))],
                             rows: [.init("Day (UTC)", day), .init("How recent", DrivenRoads.ageTitles[max(0, min(4, age))])],
                             layerID: info.id)
    }
}

// MARK: - My road fixes

/// Your corrections (and the iPad's suggested ones, drawn faint). Driving alerts for roads you marked closed,
/// impassable when wet or minimum maintenance, and for closed roads in the downloaded data.
public final class RoadCorrectionsLayer: MapLayerModule {
    public static let source = "roads.corrections"
    let store: RoadsAheadStore
    let marks: () -> [AheadItem]

    public init(store: RoadsAheadStore = .shared, marks: @escaping () -> [AheadItem] = { [] }) {
        self.store = store
        self.marks = marks
    }

    public var info: MapLayerInfo { RoadsInfo.layer(RoadsInfo.corrections) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Your fix (color = what you marked)", color: "#34C759", swatch: .dot),
         MapLegendItem("Suggested by the iPad's motion (faint)", color: "#8E8E93", swatch: .dot)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).dot", kind: .circle, source: Self.source,
                       paint: ["circle-color": ["get", "color"], "circle-radius": .num(7 * env.scale),
                               "circle-opacity": ["case", ["get", "suggested"], 0.25, 0.95],
                               "circle-stroke-color": "#FFFFFF", "circle-stroke-width": 2]),
         MapStyleLayer(id: "\(info.id).label", kind: .symbol, source: Self.source, minzoom: 11,
                       layout: ["text-field": ["case", ["get", "suggested"], ["concat", ["get", "title"], "?"], ["get", "title"]],
                                "text-font": MapFonts.bold, "text-size": .num(11 * env.scale), "text-offset": [0, 1.2],
                                "text-anchor": "top", "text-optional": true],
                       paint: RoadsStyle.halo(env))]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        let id = f.string("id") ?? f.featureID ?? ""
        let suggested = f.bool("suggested") == true
        var rows: [MapDetailCard.Row] = [.init("Marked", f.string("title") ?? "?")]
        if let road = f.string("road"), !road.isEmpty { rows.append(.init("Road", road)) }
        if let note = f.string("note"), !note.isEmpty { rows.append(.init("Note", note)) }
        let edit = RoadFixRequest(point: f.location ?? f.tap, correctionID: id)
        return MapDetailCard(id: "fix:\(id)", title: suggested ? "Suggested fix" : "Your road fix",
                             subtitle: suggested ? "From the iPad's motion while driving: check it" : nil,
                             systemImage: "pencil.and.outline", color: "#34C759", rows: rows,
                             actions: [.init(suggested ? "Review" : "Change or remove", systemImage: "pencil", .route(edit.route))],
                             layerID: info.id)
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] {
        let s = store.settings
        var out = store.alerts(ahead, kinds: [.closed], layerID: info.id)
        let own = marks()
        guard !own.isEmpty else { return out }
        let miles = max(s.alert(.closed).miles, s.alert(.minimumMaintenance).miles)
        var c = ahead
        c.lookaheadMiles = miles
        for hit in AheadOfMe.points(own, ctx: c, location: { $0.point }) {
            let k = hit.item.kind.alertKind
            guard s.alert(k).on, hit.miles <= s.alert(k).miles,
                  var a = RoadsWording.alert(hit.item, miles: hit.miles, speedMPH: ahead.speedMPH, settings: s, layerID: info.id)
            else { continue }
            a.title = "Your mark: " + a.title
            out.append(a)
        }
        return out
    }
}
