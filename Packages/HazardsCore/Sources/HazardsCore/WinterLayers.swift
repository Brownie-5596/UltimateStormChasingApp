import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// Where thin ice is likely, from road and airport weather stations. Always worded as "likely".
public final class IceLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.ice).live"
    /// By `IceRisk`.
    static let colors = ["#8E8E93", "#5E5CE6", "#FF4FA3"]
    let store: WinterStore
    public init(store: WinterStore = .shared) { self.store = store }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.ice) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Black ice likely on bridges", color: Self.colors[1], swatch: .fill),
         MapLegendItem("Black ice likely on roads and bridges", color: Self.colors[2], swatch: .fill),
         MapLegendItem("A bridge near you where it's likely", color: Self.colors[2], swatch: .dot),
         MapLegendItem("No color: not likely, or no station nearby", color: "#8E8E93", swatch: .dashed)]
    }

    public var images: [MapImage] {
        (1...2).map { MapImage(name: "\(info.id).\($0)", systemName: "thermometer.snowflake", background: Self.colors[$0], size: 22) }
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let id = info.id
        let color: JSONValue = ["case", ["==", ["get", "risk"], 2], .string(Self.colors[2]), .string(Self.colors[1])]
        let station: JSONValue = ["all", HazardStyle.isPoint, ["!", ["has", "bridge"]]]
        return [
            MapStyleLayer(id: "\(id).area", kind: .fill, source: Self.source, filter: HazardStyle.isArea, paint: ["fill-color": color, "fill-opacity": 0.13]),
            MapStyleLayer(id: "\(id).bridges", kind: .circle, source: Self.source, minzoom: 9, filter: ["all", HazardStyle.isPoint, ["has", "bridge"]],
                          paint: ["circle-color": color, "circle-radius": ["interpolate", ["linear"], ["zoom"], 9, .num(3 * env.scale), 14, .num(9 * env.scale)],
                                  "circle-stroke-color": "#FFFFFF", "circle-stroke-width": 1.5]),
            MapStyleLayer(id: "\(id).icons", kind: .symbol, source: Self.source, minzoom: 6, filter: station,
                          layout: ["icon-image": ["concat", .string("\(id)."), ["to-string", ["get", "risk"]]], "icon-size": .num(0.8 * env.scale)]),
        ]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        let now = Date()
        guard let id = f.string("id"), let o = store.obs.first(where: { $0.id == id }) else { return nil }
        let c = BlackIce.assess(o)
        guard c.risk != .none else { return nil }
        let bridge = f.string("bridge")
        var rows: [MapDetailCard.Row] = []
        if let b = bridge, !b.isEmpty { rows.append(.init("Bridge on", b)) }
        rows += [.init("Why", c.reasons.joined(separator: "; ")), .init("Station", o.name), .init("Reading from", HazardWords.ago(now.timeIntervalSince(o.time)))]
        if let s = o.surfaceF { rows.append(.init("Pavement", "\(Int(s.rounded()))°F")) }
        if let a = o.airF { rows.append(.init("Air", "\(Int(a.rounded()))°F" + (o.dewF.map { ", dew point \(Int($0.rounded()))°F" } ?? ""))) }
        return MapDetailCard(id: "\(info.id).\(id)", title: bridge != nil ? "Black ice likely on this bridge" : c.risk == .roads ? "Black ice likely on roads and bridges" : "Black ice likely on bridges",
                             subtitle: "A guess from this station, not a report", systemImage: "thermometer.snowflake", color: Self.colors[c.risk.rawValue], rows: rows,
                             text: "Nobody has checked this road. Treated roads can be fine, and untreated ones can be worse.", layerID: info.id)
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { store.iceAlerts(ahead, now: Date(), layerID: info.id) }
}

/// Stations with very low visibility, and the nearest places to stop when that's near you.
public final class WhiteoutLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.whiteout).live"
    let store: WinterStore
    public init(store: WinterStore = .shared) { self.store = store }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.whiteout) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    static let kinds: [Refuge.Kind] = [.shelter, .restArea, .town]
    public var legend: [MapLegendItem] {
        [MapLegendItem("Very low visibility at a station", color: "#FF2D55", swatch: .icon, systemName: "eye.slash.fill")]
            + Self.kinds.map { MapLegendItem("\($0.label) (shown when visibility drops near you)", color: "#34C759", swatch: .icon, systemName: $0.symbol) }
    }

    public var images: [MapImage] {
        [MapImage(name: "\(info.id).low", systemName: "eye.slash.fill", background: "#FF2D55", size: 24)]
            + Self.kinds.map { MapImage(name: "\(info.id).\($0.rawValue)", systemName: $0.symbol, background: "#1E8E3E", size: 28) }
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).icons", kind: .symbol, source: Self.source,
                       layout: ["icon-image": ["concat", .string("\(info.id)."), ["get", "kind"]], "icon-size": .num(0.9 * env.scale), "icon-allow-overlap": true,
                                "text-field": ["step", ["zoom"], "", 7, ["get", "label"]], "text-font": MapFonts.bold, "text-size": .num(12 * env.scale),
                                "text-offset": [0, 1.4], "text-anchor": "top", "text-optional": true],
                       paint: HazardStyle.halo(env))]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let id = f.string("id"), let kind = f.string("kind") else { return nil }
        let all = MapDetailCard.Action("All places to stop", systemImage: "list.bullet", .route("\(HazardsInfo.moduleID):places"))
        if kind == "low" {
            guard let o = store.obs.first(where: { $0.id == id }), let v = o.visibilityMiles else { return nil }
            var rows: [MapDetailCard.Row] = [.init("Station", o.name), .init("Reading from", HazardWords.ago(Date().timeIntervalSince(o.time)))]
            if let g = o.gustMPH { rows.append(.init("Gusts", "\(Int(g.rounded())) mph")) }
            return MapDetailCard(id: "\(info.id).\(id)", title: "Visibility \(Whiteout.shortVisibility(v))", systemImage: "eye.slash.fill", color: "#FF2D55", rows: rows,
                                 actions: [all], layerID: info.id)
        }
        guard let p = f.location, let k = Refuge.Kind(rawValue: kind) else { return nil }
        var rows: [MapDetailCard.Row] = []
        if let d = store.position?.distanceRow(to: p, now: Date()) { rows.append(.init(d.label, d.value)) }
        if let n = f.string("note"), !n.isEmpty { rows.append(.init("Details", n)) }
        return MapDetailCard(id: "\(info.id).\(id)", title: f.string("name") ?? k.label, subtitle: k.label, systemImage: k.symbol, color: "#1E8E3E", rows: rows,
                             text: k == .town ? "A small town may have nothing open. Distance is in a straight line; the real way there isn't checked."
                                 : "Distance is in a straight line; the real way there isn't checked.",
                             actions: [.init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(p)), all], layerID: info.id)
    }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { store.whiteoutAlerts(ahead, now: Date(), layerID: info.id) }
}

/// Blowing and drifting snow: the Weather Prediction Center's index, and roads the 511s report it on.
public final class DriftingLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.drifting).live"
    let store: WinterStore
    let roads: HazardStore
    public init(store: WinterStore = .shared, roads: HazardStore = .shared) { self.store = store; self.roads = roads }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.drifting) }
    public var presets: Set<String> { [MapPreset.winterID] }

    public var legend: [MapLegendItem] {
        (1...4).map { MapLegendItem("Blowing snow impacts: \(DriftArea.names[$0].lowercased())", color: DriftArea.colors[$0], swatch: .fill) }
            + [MapLegendItem("511 reports blowing snow or poor visibility", color: "#FFFFFF", swatch: .dashed)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        var color: [JSONValue] = ["match", ["get", "level"]]
        for l in 1...3 { color += [.int(l), .string(DriftArea.colors[l])] }
        color.append(.string(DriftArea.colors[4]))
        return [
            MapStyleLayer(id: "\(info.id).area", kind: .fill, source: Self.source, filter: HazardStyle.isArea, paint: ["fill-color": .array(color), "fill-opacity": 0.22]),
            MapStyleLayer(id: "\(info.id).road", kind: .line, source: Self.source, filter: HazardStyle.isLine,
                          paint: ["line-color": env.lightBackground ? "#5E5CE6" : "#FFFFFF", "line-width": HazardStyle.width(2, env), "line-opacity": HazardStyle.fade(0.95),
                                  "line-dasharray": [1, 2]]),
        ]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        if f.styleLayerID.hasSuffix(".road") { return roads.card(f, layerID: info.id) }
        let now = Date()
        guard let d = store.drift, let id = f.string("id"), let a = d.value.first(where: { $0.id == id }) else { return nil }
        var rows: [MapDetailCard.Row] = []
        if let s = a.start, let e = a.end { rows.append(.init("For", "\(RoadCard.stamp(s, now: now)) to \(RoadCard.stamp(e, now: now))")) }
        rows += [.init("Downloaded", HazardWords.ago(now.timeIntervalSince(d.at))), .init("Source", "Weather Prediction Center, Winter Storm Severity Index")]
        return MapDetailCard(id: "\(info.id).\(id)", title: "Blowing snow: \(a.name.lowercased()) impacts", subtitle: "Forecast for the day, not what's happening now",
                             systemImage: "wind.snow", color: a.color, rows: rows, layerID: info.id)
    }
}

/// 511 cameras. Pictures are only downloaded when you open one.
public final class CamerasLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.cameras).live"
    let store: WinterStore
    public init(store: WinterStore = .shared) { self.store = store }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.cameras) }
    public var presets: Set<String> { [MapPreset.winterID] }
    public var legend: [MapLegendItem] { [MapLegendItem("Camera (zoom in, tap for the picture)", color: "#0A84FF", swatch: .icon, systemName: "video.fill")] }
    public var images: [MapImage] { [MapImage(name: "\(info.id).icon", systemName: "video.fill", background: "#0A84FF", size: 20)] }
    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).icons", kind: .symbol, source: Self.source, minzoom: 8,
                       layout: ["icon-image": .string("\(info.id).icon"), "icon-size": .num(0.8 * env.scale), "icon-allow-overlap": ["step", ["zoom"], false, 11, true]])]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let c = f.string("id").flatMap(store.camera) else { return nil }
        return MapDetailCard(id: "\(info.id).\(c.id)", title: c.name, subtitle: "\(c.state.name) 511 camera", systemImage: "video.fill", color: "#0A84FF",
                             rows: [.init("Views", c.views.map(\.title).joined(separator: ", "))],
                             actions: [.init("See the latest picture", systemImage: "photo", .route("\(HazardsInfo.moduleID):camera:\(c.id)"))], layerID: info.id)
    }
}
