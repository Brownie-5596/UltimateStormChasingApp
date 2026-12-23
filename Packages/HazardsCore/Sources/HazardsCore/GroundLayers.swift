import Foundation
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore

enum MarkRoute {
    /// Opens the page that saves a mark at this spot.
    static func add(_ k: HazardMark.Kind, _ p: GeoPoint) -> MapDetailCard.Action {
        .init(k.title, systemImage: k.symbol, .route(String(format: "\(HazardsInfo.moduleID):mark:\(k.rawValue):%.5f:%.5f", p.lat, p.lon)))
    }
    static let all = MapDetailCard.Action("My mud and water marks", systemImage: "list.bullet", .route("\(HazardsInfo.moduleID):marks"))

    static func card(_ m: HazardMark, now: Date, layerID: String) -> MapDetailCard {
        MapDetailCard(id: m.id, title: m.kind == .muddy ? "You marked this muddy" : "You marked water over the road", subtitle: HazardWords.ago(now.timeIntervalSince(m.at)),
                      systemImage: m.kind.symbol, color: m.kind == .muddy ? "#8B5E34" : "#0A84FF",
                      rows: [.init("Counts as current for", m.kind == .muddy ? "3 days, whatever the estimate says, then it raises the estimate after rain" : "2 days, then it lowers the rain needed for a warning")], actions: [all], layerID: layerID)
    }
}

/// How muddy unpaved roads probably are, from radar rain, soil and whether the ground is frozen.
public final class MudLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.mud).live"
    static func color(_ l: MudCall.Level) -> String { l == .likely ? "#8B4513" : "#D2A56D" }
    let store: GroundStore
    let now: () -> Date
    public init(store: GroundStore = .shared, now: @escaping () -> Date = { Date() }) { self.store = store; self.now = now }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.mud) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Dirt roads likely muddy (estimate)", color: Self.color(.likely), swatch: .fill), MapLegendItem("Dirt roads could be muddy (estimate)", color: Self.color(.possible), swatch: .fill),
         MapLegendItem("Couldn't be checked", color: "#8E8E93", swatch: .fill), MapLegendItem("Edge of the area checked. Outside it, not checked", color: "#A2845E", swatch: .dashed),
         MapLegendItem("You marked it muddy", color: "#8B5E34", swatch: .icon, systemName: HazardMark.Kind.muddy.symbol),
         MapLegendItem("Tap an unpaved road for its own estimate. Rain: NOAA radar. Soil: USDA. Ground temperature: Open-Meteo", color: "#A2845E", swatch: .line)]
    }

    public var images: [MapImage] { [MapImage(name: "\(info.id).mark", systemName: HazardMark.Kind.muddy.symbol, background: "#8B5E34", size: 24)] }
    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let edge: JSONValue = ["has", "edge"]
        return [
            MapStyleLayer(id: "\(info.id).area", kind: .fill, source: Self.source, filter: HazardStyle.isArea,
                          paint: ["fill-color": ["match", ["get", "level"], 2, .string(Self.color(.likely)), 1, .string(Self.color(.possible)), "#8E8E93"],
                                  "fill-opacity": ["match", ["get", "level"], 2, 0.38, 1, 0.3, 0.22], "fill-antialias": false]),
            MapStyleLayer(id: "\(info.id).edge", kind: .line, source: Self.source, filter: edge, paint: ["line-color": "#A2845E", "line-width": 1.5, "line-dasharray": [3, 3]]),
            MapStyleLayer(id: "\(info.id).edgetext", kind: .symbol, source: Self.source, minzoom: 6, filter: edge,
                          layout: ["symbol-placement": "line", "text-field": ["get", "label"], "text-font": MapFonts.regular, "text-size": .num(12 * env.scale), "text-offset": [0, 0.9]],
                          paint: HazardStyle.halo(env)),
            MapStyleLayer(id: "\(info.id).marks", kind: .symbol, source: Self.source, filter: ["has", "mark"],
                          layout: ["icon-image": .string("\(info.id).mark"), "icon-size": .num(0.9 * env.scale), "icon-allow-overlap": true], paint: ["icon-opacity": HazardStyle.fade(1)]),
        ]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let id = f.string("mark"), let m = store.marks.first(where: { $0.id == id }) else { return nil }
        return MarkRoute.card(m, now: now(), layerID: info.id)
    }

    /// Any unpaved road under the finger.
    public func cards(at p: GeoPoint, zoom: Double) -> [MapDetailCard] {
        guard zoom >= 10 else { return [] }
        // About a finger's width.
        let meters = min(250, 25 * 156_543 * cos(p.lat * .pi / 180) / pow(2, zoom + 1))
        guard case .listed(let c) = store.surface(p, store.surfaceIndex(near: p, now: now()), meters: max(15, meters)) else { return [] }
        let call = store.mud(at: p, surface: c, now: now())
        return [MapDetailCard(id: "\(info.id).here", title: call.title, subtitle: "\(c.title) road. An estimate, not a report", systemImage: "drop.triangle.fill",
                              color: call.level == .none ? "#8E8E93" : Self.color(call.level), rows: call.reasons.enumerated().map { .init($0.offset == 0 ? "Why" : "", $0.element) },
                              text: call.unsure ? "Something needed for this is missing or old, so don't take it as clear." : "Nobody has checked this road. Ruts, shade and traffic change it.",
                              actions: [MarkRoute.add(.muddy, p), MarkRoute.add(.flooded, p)], layerID: info.id)]
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { store.mudAlerts(ahead, now: now(), layerID: info.id) }
    public func alertSpoken(_ alert: DrivingAlert) { store.spoken(alert.id, now: now()) }
}

/// River gauges above action stage, streams forecast to flood, and crossings that may be under water.
public final class WaterLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.water).live"
    static let inundation = "\(HazardsInfo.water).inundation"
    static func color(_ l: WaterCall.Level) -> String { l == .likely ? "#FF3B30" : "#FF9500" }
    static let attribution = "© OpenStreetMap contributors; National Bridge Inventory"
    let store: GroundStore
    let now: () -> Date
    public init(store: GroundStore = .shared, now: @escaping () -> Date = { Date() }) { self.store = store; self.now = now }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.water) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Crossing could well be under water (estimate, within 25 miles)", color: Self.color(.likely), swatch: .icon, systemName: "water.waves"),
         MapLegendItem("Crossing could be under water (estimate)", color: Self.color(.possible), swatch: .icon, systemName: "water.waves"),
         MapLegendItem("Ford or low-water crossing on the map (zoom in)", color: "#0A84FF", swatch: .icon, systemName: "water.waves"),
         MapLegendItem("Possible crossing: a stream with no bridge listed, often a culvert (zoom in)", color: "#64D2FF", swatch: .dot),
         MapLegendItem("Possible crossings in Nebraska, Kansas and South Dakota are far from complete: their map data has few of the small streams", color: "#64D2FF", swatch: .dot),
         MapLegendItem("Stream forecast to flood within 18 hours", color: "#FF2D55", swatch: .line),
         MapLegendItem("Estimated water on land now (National Water Model, zoom in)", color: "#0A84FF", swatch: .fill)]
            + RiverGauge.Stage.allCases.map { MapLegendItem("River gauge: \($0.label.lowercased())", color: $0.color, swatch: .dot) }
    }

    public var images: [MapImage] {
        [("likely", Self.color(.likely), 28.0), ("possible", Self.color(.possible), 24), ("ford", "#0A84FF", 20), ("mark", "#5E5CE6", 24)].map {
            MapImage(name: "\(info.id).\($0.0)", systemName: "water.waves", background: $0.1, size: $0.2)
        }
    }

    public func sources(in env: MapEnvironment) -> [MapSource] {
        [.liveGeoJSON(Self.source),
         .raster(Self.inundation, tiles: ["https://maps.water.noaa.gov/server/rest/services/nwm/ana_inundation_extent/MapServer/export?bbox={bbox-epsg-3857}&bboxSR=3857&imageSR=3857&size=512,512&format=png32&transparent=true&layers=show:0&f=image"],
                 tileSize: 512, minzoom: 10, maxzoom: 15, attribution: "NOAA National Water Model")]
            + MapLayerKit.perFileSources(layerID: info.id, files: env.files(for: HazardsInfo.moduleID), attribution: Self.attribution)
    }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let id = info.id
        var stage: [JSONValue] = ["match", ["get", "kind"]]
        for s in RiverGauge.Stage.allCases { stage += [.string(s.rawValue), .string(s.color)] }
        stage.append("#8E8E93")
        let own: JSONValue = ["match", ["get", "kind"], ["likely", "possible", "mark"], true, false]
        // There can be thousands of these, most of them culverts: only when zoomed in.
        let maybe: JSONValue = ["==", ["coalesce", ["get", "ford"], 1], 0]
        let templates = [
            MapStyleLayer(id: "\(id).possible", kind: .circle, source: nil, sourceLayer: "crossings", minzoom: 12, filter: ["==", ["get", "kind"], "possible"],
                          paint: ["circle-color": "#64D2FF", "circle-radius": .num(4.5 * env.scale), "circle-stroke-color": "#1C1C1E", "circle-stroke-width": 1]),
            MapStyleLayer(id: "\(id).fords", kind: .symbol, source: nil, sourceLayer: "crossings", minzoom: 9, filter: ["==", ["get", "kind"], "ford"],
                          layout: ["icon-image": .string("\(id).ford"), "icon-size": .num(0.85 * env.scale)]),
        ]
        return [MapStyleLayer(id: "\(id).extent", kind: .raster, source: Self.inundation, minzoom: 10, paint: ["raster-opacity": 0.55]),
                MapStyleLayer(id: "\(id).rising", kind: .line, source: Self.source, filter: ["has", "rising"], paint: ["line-color": "#FF2D55", "line-width": HazardStyle.width(2.5, env)])]
            + MapLayerKit.perFileLayers(layerID: id, files: env.files(for: HazardsInfo.moduleID), templates: templates)
            + [MapStyleLayer(id: "\(id).maybe", kind: .symbol, source: Self.source, minzoom: 11, filter: ["all", own, maybe],
                             layout: ["icon-image": ["concat", .string("\(id)."), ["get", "kind"]], "icon-size": .num(0.75 * env.scale)]),
               MapStyleLayer(id: "\(id).gauges", kind: .circle, source: Self.source, filter: ["has", "gauge"],
                             paint: ["circle-color": .array(stage), "circle-radius": .num(7 * env.scale), "circle-opacity": HazardStyle.fade(1), "circle-stroke-color": "#FFFFFF", "circle-stroke-width": 1.5]),
               MapStyleLayer(id: "\(id).icons", kind: .symbol, source: Self.source, minzoom: 7, filter: ["all", own, ["!", maybe]],
                             layout: ["icon-image": ["concat", .string("\(id)."), ["get", "kind"]], "icon-size": .num(0.9 * env.scale), "icon-allow-overlap": ["step", ["zoom"], false, 10, true],
                                      "symbol-sort-key": ["match", ["get", "kind"], "likely", 0, "mark", 1, 2]],
                             paint: ["icon-opacity": HazardStyle.fade(1)])]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        let now = now()
        if let id = f.string("mark") { return store.marks.first { $0.id == id }.map { MarkRoute.card($0, now: now, layerID: info.id) } }
        if let id = f.string("gauge"), let all = store.gauges, let g = all.value.first(where: { $0.id == id }) {
            var rows: [MapDetailCard.Row] = [.init("Water level", g.observed)]
            if let s = g.floodStage { rows.append(.init("Flood stage", s)) }
            rows += [.init("Measured", HazardWords.ago(now.timeIntervalSince(g.time))), .init("Downloaded", HazardWords.ago(now.timeIntervalSince(all.at)))]
            return MapDetailCard(id: "\(info.id).\(id)", title: "\(g.river): \(g.stage.label.lowercased())", subtitle: g.place.isEmpty ? nil : g.place, systemImage: "water.waves", color: g.stage.color, rows: rows,
                                 text: g.isFresh(now) ? "In winter, ice at the gauge can read as flooding." : "This is an old reading. Don't rely on it.", layerID: info.id)
        }
        if let id = f.string("rising"), let all = store.rising, let s = all.value.first(where: { $0.id == id }) {
            var rows: [MapDetailCard.Row] = [.init("Starts", RoadCard.stamp(s.starts, now: now))]
            if let e = s.ends { rows.append(.init("Ends", RoadCard.stamp(e, now: now))) }
            rows.append(.init("Downloaded", HazardWords.ago(now.timeIntervalSince(all.at))))
            return MapDetailCard(id: "\(info.id).\(id)", title: "\(s.name) forecast to flood", subtitle: "A computer forecast, not a warning", systemImage: "water.waves", color: "#FF2D55", rows: rows, layerID: info.id)
        }
        // A crossing: from the downloaded file or one of the highlighted ones.
        guard let p = f.location, let c = store.files.lazy.flatMap({ $0.crossings(near: p, miles: 0.05) }).min(by: { Geo.distanceMiles($0.point, p) < Geo.distanceMiles($1.point, p) }) else { return nil }
        let call = store.water(c, now: now)
        var rows: [MapDetailCard.Row] = []
        if !c.road.isEmpty { rows.append(.init("Road", c.road)) }
        if let s = c.surface { rows.append(.init("Surface", s.title)) }
        if !c.stream.isEmpty || c.intermittent { rows.append(.init("Stream", (c.stream.isEmpty ? "No name" : c.stream) + (c.intermittent ? ", dry part of the year" : ""))) }
        rows += call.reasons.enumerated().map { .init($0.offset == 0 ? "Why" : "", $0.element) }
        return MapDetailCard(id: "\(info.id).\(c.key)", title: c.ford ? "Ford or low-water crossing" : "Possible low-water crossing", subtitle: "\(call.title). An estimate, not a report",
                             systemImage: "water.waves", color: call.level == .none ? "#0A84FF" : Self.color(call.level), rows: rows,
                             text: (c.ford ? "" : "No bridge is listed here, but it may be a culvert. ") + (c.ford ? "" : store.files.first { GroundFile.fewStreams.contains($0.state) && $0.crossings(near: c.point, miles: 0.01).contains { $0.key == c.key } }.map { "The list of possible crossings for \(StateNames.spoken($0.state)) is far from complete. " } ?? "") + (call.unsure ? "Something needed for this is missing or old, so don't take it as clear." : "Nobody has checked it. Look before you drive in."),
                             actions: [MarkRoute.add(.flooded, c.point)], layerID: info.id)
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { store.waterAlerts(ahead, now: now(), layerID: info.id) }
    public func alertSpoken(_ alert: DrivingAlert) { store.spoken(alert.id, now: now()) }
}

/// Rain heavy enough on radar for tires to ride up on the water.
public final class HydroLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.hydro).live"
    static let colors = ["#BF5AF2", "#FF2D92"]
    let store: GroundStore
    let now: () -> Date
    public init(store: GroundStore = .shared, now: @escaping () -> Date = { Date() }) { self.store = store; self.now = now }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.hydro) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }
    public var legend: [MapLegendItem] {
        [MapLegendItem("About an inch of rain an hour (radar estimate)", color: Self.colors[0], swatch: .fill), MapLegendItem("2 inches an hour or more", color: Self.colors[1], swatch: .fill),
         MapLegendItem("Radar couldn't be read here", color: "#8E8E93", swatch: .fill),
         MapLegendItem("Checked within about 60 miles of you. Radar can miss rain far from its sites", color: "#8E8E93", swatch: .dashed)]
    }
    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }
    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).area", kind: .fill, source: Self.source, filter: HazardStyle.isArea,
                       paint: ["fill-color": ["match", ["get", "heavy"], 1, .string(Self.colors[1]), 2, "#8E8E93", .string(Self.colors[0])], "fill-opacity": 0.4, "fill-antialias": false])]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let r = store.radar else { return nil }
        let now = now(), rate = r.rate(at: f.tap)
        guard rate > 0 else { return nil }
        return MapDetailCard(id: "\(info.id).here", title: "Hydroplaning risk", subtitle: "An estimate from radar", systemImage: "cloud.heavyrain.fill", color: Self.colors[rate >= 2 ? 1 : 0],
                             rows: [.init("Rain", rate >= 2 ? "2 inches an hour or more" : "About \(String(format: "%.1f", rate)) inches an hour"), .init("Radar from", HazardWords.ago(now.timeIntervalSince(r.at)))],
                             text: "On pavement at highway speed. Ruts and worn tires make it worse.", layerID: info.id)
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { store.hydroAlerts(ahead, now: now(), layerID: info.id) }
    public func alertSpoken(_ alert: DrivingAlert) { store.spoken(alert.id, now: now()) }
}

/// Highway stretches next to woods, shelterbelts and rivers.
public final class DeerLayer: MapLayerModule {
    /// By level: some cover, most cover.
    static let colors = ["#C7B299", "#E0A030"]
    let store: GroundStore
    let now: () -> Date
    public init(store: GroundStore = .shared, now: @escaping () -> Date = { Date() }) { self.store = store; self.now = now }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.deer) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }
    public var legend: [MapLegendItem] {
        [MapLegendItem("Most cover for deer: about twice as many hit per mile (estimate from Iowa records)", color: Self.colors[1], swatch: .dashed),
         MapLegendItem("Some cover (estimate)", color: Self.colors[0], swatch: .dashed),
         MapLegendItem("Deer can be anywhere, most of all at dawn and dusk from October to December", color: "#8E8E93", swatch: .line)]
    }
    public func sources(in env: MapEnvironment) -> [MapSource] {
        MapLayerKit.perFileSources(layerID: info.id, files: env.files(for: HazardsInfo.moduleID), attribution: "© OpenStreetMap contributors; © ESA WorldCover 2021, contains modified Copernicus Sentinel data")
    }
    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        // Beside the road, so it doesn't hide the road's own colors.
        MapLayerKit.perFileLayers(layerID: info.id, files: env.files(for: HazardsInfo.moduleID), templates: [
            MapStyleLayer(id: "\(info.id).road", kind: .line, source: nil, sourceLayer: "deer", minzoom: 9,
                          paint: ["line-color": ["match", ["get", "level"], 2, .string(Self.colors[1]), .string(Self.colors[0])], "line-width": .num(2.5 * env.scale), "line-offset": 5,
                                  "line-opacity": 0.85, "line-dasharray": [1, 1.5]]),
        ])
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let level = f.double("level").map({ Int($0) }) else { return nil }
        var rows: [MapDetailCard.Row] = []
        if let r = f.string("road"), !r.isEmpty { rows.append(.init("Road", r)) }
        if let w = f.double("woods").map({ Int($0) }) { rows.append(.init("Woods next to the road", "\(w) %")) }
        if let w = f.double("water").map({ Int($0) }), w > 0 { rows.append(.init("Water or wetland nearby", "\(w) %")) }
        return MapDetailCard(id: "\(info.id).\(level).\(f.string("road") ?? "")", title: level == 2 ? "Deer more likely: lots of cover" : "Deer more likely: some cover", subtitle: "An estimate from land cover, not from sightings",
                             systemImage: "hare.fill", color: Self.colors[level == 2 ? 1 : 0], rows: rows, text: "Most are hit around dawn and dusk, and from October to December.", layerID: info.id)
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { store.deerAlerts(ahead, now: now(), layerID: info.id) }
    public func alertSpoken(_ alert: DrivingAlert) { store.spoken(alert.id, now: now()) }
}
