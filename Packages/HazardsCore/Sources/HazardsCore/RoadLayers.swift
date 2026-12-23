import Foundation
import ChaseKit
import StormRadioCore
import MapCore

enum HazardStyle {
    /// Old or not-yet-started reports are faded.
    static func fade(_ full: Double) -> JSONValue { ["case", ["==", ["get", "dim"], 1], .num(full * 0.45), .num(full)] }

    static func width(_ base: Double, _ env: MapEnvironment) -> JSONValue {
        ["interpolate", ["linear"], ["zoom"], 5, .num(base * 0.4 * env.scale), 8, .num(base * 0.75 * env.scale), 12, .num(base * 1.6 * env.scale), 16, .num(base * 3 * env.scale)]
    }

    static func halo(_ env: MapEnvironment) -> [String: JSONValue] {
        ["text-color": env.pick(onImagery: "#FFFFFF", onMap: "#1C1C1E"), "text-halo-color": env.lightBackground ? "rgba(255,255,255,0.9)" : "rgba(0,0,0,0.8)",
         "text-halo-width": 1.3]
    }

    static let isLine: JSONValue = ["==", ["geometry-type"], "LineString"]
    static let isPoint: JSONValue = ["==", ["geometry-type"], "Point"]
    static let isArea: JSONValue = ["match", ["geometry-type"], ["Polygon", "MultiPolygon"], true, false]
}

public enum RoadCard {
    /// The card for a report. The age comes first when it's old, and every card says when the state was last checked.
    public static func make(_ r: RoadReport, status: RoadFeedStatus, now: Date, layerID: String) -> MapDetailCard {
        let age = status.age(now: now) ?? 0
        let old = !status.freshness(now: now).isCurrent
        var rows: [MapDetailCard.Row] = []
        if let p = r.place { rows.append(.init("Where", p)) }
        if r.kind == .condition { rows.append(.init("Surface", r.condition.label + (r.ice && r.condition != .ice ? ", icy or slick" : ""))) }
        if r.lowVisibility { rows.append(.init("Visibility", "Reduced or blowing snow reported")) }
        if let s = r.starts, r.isPlanned(now: now) { rows.append(.init("Starts", stamp(s, now: now))) }
        rows.append(.init("Reported", r.updated.map { "\(stamp($0, now: now)) (\(HazardWords.ago(now.timeIntervalSince($0))))" } ?? "The state doesn't say when"))
        rows.append(.init("Last checked", HazardWords.ago(age)))
        rows.append(.init("Source", status.roads?.backup == true ? "Iowa DOT's copy of \(r.state.name)'s report" : "\(r.state.name) 511"))
        if r.state == .nd { rows.append(.init("Note", "Provided as is, without liability, by the North Dakota DOT")) }
        let look = look(r)
        var spoken = RoadText.plain(r.title.replacingOccurrences(of: ":", with: "."))
        if let route = r.route { spoken = spoken.replacingOccurrences(of: route, with: RoadText.spokenRoute(route)) }
        if old { spoken += ". This is from \(HazardWords.spokenAge(age)) ago" }
        let planned = r.isPlanned(now: now)
        return MapDetailCard(id: r.id, title: r.title, subtitle: old ? "OLD: from \(HazardWords.ago(age)), couldn't get a newer one" : planned ? "Not started yet" : nil,
                             systemImage: look.symbol, color: look.color, rows: rows, text: r.detail,
                             actions: [.init("Open \(r.state.rawValue) 511", systemImage: "safari", .openURL(r.state.website)),
                                       .init("Read aloud", systemImage: "speaker.wave.2", .speak(spoken + "."))], layerID: layerID)
    }

    static func look(_ r: RoadReport) -> (symbol: String, color: String) {
        switch r.kind {
        case .closed: return ("nosign", RoadCondition.closed.color)
        case .noTravel: return ("exclamationmark.octagon.fill", RoadCondition.noTravel.color)
        case .ramp: return ("arrow.triangle.branch", "#FF9500")
        case .crash: return ("car.side.rear.and.collision.and.car.side.front", "#FF3B30")
        case .stuck: return ("car.side.rear.and.exclamationmark", "#FF9500")
        case .incident: return ("exclamationmark.triangle.fill", "#FFCC00")
        case .condition: return ("road.lanes", r.condition.color)
        }
    }

    /// "Tue 6:41 PM".
    static func stamp(_ d: Date, now: Date, zone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = abs(now.timeIntervalSince(d)) < 6 * 86400 ? "EEE h:mm a" : "MMM d, yyyy"
        return f.string(from: d)
    }
}

/// Closed roads and "no travel advised", from the state 511s. Makes the "road closed ahead" alerts.
public final class ClosuresLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.closures).live"
    let store: HazardStore
    public init(store: HazardStore = .shared) { self.store = store }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.closures) }
    public var presets: Set<String> { [MapPreset.winterID, MapPreset.chaseID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Closed", color: RoadCondition.closed.color, swatch: .icon, systemName: "nosign"),
         MapLegendItem("No travel advised", color: RoadCondition.noTravel.color, swatch: .dashed),
         MapLegendItem("Faded: old report, or not started yet", color: "#C98C88", swatch: .line)]
    }

    public var images: [MapImage] {
        [MapImage(name: "\(info.id).closed", systemName: "nosign", background: RoadCondition.closed.color, size: 24),
         MapImage(name: "\(info.id).notravel", systemName: "exclamationmark.octagon.fill", background: RoadCondition.noTravel.color, size: 24)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let id = info.id, src = Self.source
        let closed: JSONValue = ["==", ["get", "kind"], "closed"], no: JSONValue = ["==", ["get", "kind"], "noTravel"]
        return [
            MapStyleLayer(id: "\(id).area", kind: .fill, source: src, filter: HazardStyle.isArea,
                          paint: ["fill-color": .string(RoadCondition.noTravel.color), "fill-opacity": HazardStyle.fade(0.22)]),
            MapStyleLayer(id: "\(id).casing", kind: .line, source: src, filter: HazardStyle.isLine, layout: ["line-cap": "round", "line-join": "round"],
                          paint: ["line-color": "#FFFFFF", "line-width": HazardStyle.width(8, env), "line-opacity": HazardStyle.fade(0.9)]),
            MapStyleLayer(id: "\(id).closed", kind: .line, source: src, filter: ["all", HazardStyle.isLine, closed], layout: ["line-cap": "round", "line-join": "round"],
                          paint: ["line-color": .string(RoadCondition.closed.color), "line-width": HazardStyle.width(5.5, env), "line-opacity": HazardStyle.fade(1)]),
            MapStyleLayer(id: "\(id).notravel", kind: .line, source: src, filter: ["all", HazardStyle.isLine, no],
                          paint: ["line-color": .string(RoadCondition.noTravel.color), "line-width": HazardStyle.width(5.5, env), "line-opacity": HazardStyle.fade(1),
                                  "line-dasharray": [2, 1]]),
            MapStyleLayer(id: "\(id).icons", kind: .symbol, source: src, minzoom: 6, filter: HazardStyle.isPoint,
                          layout: ["icon-image": ["case", closed, .string("\(id).closed"), .string("\(id).notravel")], "icon-size": .num(0.85 * env.scale),
                                   "icon-allow-overlap": ["step", ["zoom"], false, 9, true],
                                   "text-field": ["step", ["zoom"], "", 9, ["get", "label"]], "text-font": MapFonts.bold, "text-size": .num(11 * env.scale),
                                   "text-offset": [0, 1.4], "text-anchor": "top", "text-optional": true],
                          paint: HazardStyle.halo(env).merging(["icon-opacity": HazardStyle.fade(1)]) { a, _ in a }),
        ]
    }

    public func card(for f: MapFeature) -> MapDetailCard? { store.card(f, layerID: info.id) }

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { store.roadAlerts(ahead, now: Date(), layerID: info.id) }
}

/// Snow, slush, ice and wet roads as the states report them.
public final class ConditionsLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.conditions).live"
    let store: HazardStore
    public init(store: HazardStore = .shared) { self.store = store }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.conditions) }
    public var presets: Set<String> { [MapPreset.winterID] }

    static let drawn: [RoadCondition] = [.ice, .covered, .partlyCovered, .wet]
    public var legend: [MapLegendItem] {
        Self.drawn.map { MapLegendItem($0.label, color: $0.color) }
            + [MapLegendItem("No line: reported normal, or not reported", color: "#8E8E93", swatch: .dashed)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        var color: [JSONValue] = ["match", ["get", "cond"]]
        for c in Self.drawn + [.normal] { color += [.int(c.rawValue), .string(c.color)] }
        color.append(.string(RoadCondition.unknown.color))
        return [
            MapStyleLayer(id: "\(info.id).casing", kind: .line, source: Self.source, layout: ["line-cap": "round", "line-join": "round"],
                          paint: ["line-color": "#000000", "line-width": HazardStyle.width(5.5, env), "line-opacity": HazardStyle.fade(0.35)]),
            MapStyleLayer(id: "\(info.id).line", kind: .line, source: Self.source,
                          layout: ["line-cap": "round", "line-join": "round", "line-sort-key": ["get", "cond"]],
                          paint: ["line-color": .array(color), "line-width": HazardStyle.width(3.5, env), "line-opacity": HazardStyle.fade(0.95)]),
        ]
    }

    public func card(for f: MapFeature) -> MapDetailCard? { store.card(f, layerID: info.id) }
}

/// Crashes, debris and closed ramps; and, as its own layer, drivers who may be stuck.
public final class IncidentsLayer: MapLayerModule {
    let store: HazardStore
    let id: String
    public var source: String { "\(id).live" }
    public init(_ id: String, store: HazardStore = .shared) { self.id = id; self.store = store }

    public var info: MapLayerInfo { HazardsInfo.layer(id) }
    public var presets: Set<String> { [MapPreset.winterID] }

    private var looks: [(kind: RoadReportKind, symbol: String, color: String, label: String)] {
        id == HazardsInfo.stuck
            ? [(.stuck, "car.side.rear.and.exclamationmark", "#FF9500", "Stalled, slid off or stuck (511 and local reports)")]
            : [(.crash, "car.side.rear.and.collision.and.car.side.front", "#FF3B30", "Crash"),
               (.ramp, "arrow.triangle.branch", "#FF9500", "Ramp closed"),
               (.incident, "exclamationmark.triangle.fill", "#D4A600", "Other incident")]
    }

    public var legend: [MapLegendItem] { looks.map { MapLegendItem($0.label, color: $0.color, swatch: .icon, systemName: $0.symbol) } }
    public var images: [MapImage] { looks.map { MapImage(name: "\(id).\($0.kind.rawValue)", systemName: $0.symbol, background: $0.color, size: 22) } }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(id).icons", kind: .symbol, source: source, minzoom: 6,
                       layout: ["icon-image": ["concat", .string("\(id)."), ["get", "kind"]], "icon-size": .num(0.8 * env.scale),
                                "icon-allow-overlap": ["step", ["zoom"], false, 9, true]],
                       paint: ["icon-opacity": HazardStyle.fade(1)])]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        if let local = f.string("local") {
            return WinterStore.shared.stuck.first { $0.id == local }.map { WinterStore.localCard($0, now: Date(), layerID: id) }
        }
        return store.card(f, layerID: id)
    }
}

extension HazardStore {
    func card(_ f: MapFeature, layerID: String, now: Date = Date()) -> MapDetailCard? {
        guard let r = f.string("id").flatMap(report) else { return nil }
        return RoadCard.make(r, status: status(r.state), now: now, layerID: layerID)
    }
}
