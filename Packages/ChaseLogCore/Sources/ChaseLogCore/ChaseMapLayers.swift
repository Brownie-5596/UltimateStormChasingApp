import Foundation
import ChaseKit
import StormRadioCore
import MapCore

// The Chase tab's layers on the main Map (spec 20): your marks with their label icons, and the GPS track of the open
// chase. The app pushes the data with `MapLayerCenter.shared.setGeoJSON(…, source: <layer id>)`.

/// "My marks": every mark from the open chase, or from the last 24 hours when no chase is open.
public struct ChaseMarksLayer: MapLayerModule {
    public static let source = ChaseLogInfo.Layer.marks
    public init() {}

    public var info: MapLayerInfo { ChaseLogInfo.manifest.mapLayers.first { $0.id == Self.source }! }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public static let color = "#AF52DE"

    public var legend: [MapLegendItem] {
        [MapLegendItem("Your mark (its label's icon)", color: Self.color, swatch: .icon, systemName: "uc.tornado")]
    }

    public var images: [MapImage] {
        Self.icons.map { MapImage(name: Self.imageName($0), systemName: $0, color: "#FFFFFF", background: Self.color, size: 26) }
    }

    static var icons: [String] {
        var out = ["mappin", "tag"]
        for l in MarkLabels.all where !out.contains(l.systemImage) { out.append(l.systemImage) }
        return out
    }

    static func imageName(_ icon: String) -> String { "chaselog.marks.icon." + icon }

    /// "4:12 PM" or "4:12:07 PM" (device time zone).
    static func clock(_ d: Date, seconds: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = seconds ? "h:mm:ss a" : "h:mm a"
        return f.string(from: d)
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let text: JSONValue = env.overImagery || env.night ? "#FFFFFF" : "#1C1C1E"
        let halo: JSONValue = env.overImagery || env.night ? "rgba(0,0,0,0.85)" : "rgba(255,255,255,0.9)"
        return [
            MapStyleLayer(id: "chaselog.marks.icon", kind: .symbol, source: Self.source,
                          layout: ["icon-image": ["get", "icon"], "icon-size": .num(env.scale), "icon-allow-overlap": true,
                                   "text-field": ["step", ["zoom"], "", 10, ["get", "title"]], "text-font": MapFonts.bold,
                                   "text-size": .num(11 * env.scale), "text-offset": [0, 1.5], "text-anchor": "top",
                                   "text-optional": true],
                          paint: ["text-color": text, "text-halo-color": halo, "text-halo-width": 1.5]),
        ]
    }

    public static func geoJSON(_ marks: [ChaseMark]) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        for m in marks {
            guard let p = m.point else { continue }
            let icon = MarkLabels.systemImage(for: m.label)
            var props: [String: JSONValue] = [
                "id": .string(m.id), "title": .string(m.label?.capitalized ?? Self.clock(m.time, seconds: false)),
                "time": .string(ISO8601.string(m.time)), "icon": .string(imageName(icon)), "iconName": .string(icon),
                "note": .string(m.note ?? ""),
            ]
            if let h = m.heading { props["heading"] = .num(h) }
            if let v = m.speed { props["speed"] = .num(v) }
            b.point(p, id: m.id, properties: props)
        }
        return b
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let id = f.string("id") else { return nil }
        var rows: [MapDetailCard.Row] = []
        if let t = f.string("time").flatMap(ISO8601.parse) { rows.append(.init("Marked", Self.clock(t, seconds: true))) }
        if let p = f.location, let d = MapYou.shared.distanceText(to: p) { rows.append(.init("From you", d)) }
        if let h = f.double("heading") { rows.append(.init("Heading", "\(Compass.name(for: h)) (\(Int(h.rounded()))°)")) }
        if let v = f.double("speed"), v >= 0 { rows.append(.init("Speed", "\(Int((v * 2.236936).rounded())) mph")) }
        let note = f.string("note")
        var actions: [MapDetailCard.Action] = []
        if let p = f.location { actions.append(.init("Directions", systemImage: "car", .directions(p))) }
        return MapDetailCard(id: "mark:\(id)", title: f.string("title") ?? "Mark", subtitle: "Your mark",
                             systemImage: f.string("iconName") ?? "mappin", color: Self.color, rows: rows,
                             text: note?.isEmpty == false ? note : nil, actions: actions, layerID: Self.source)
    }
}

/// "Today's chase route": the open chase's GPS track (or the last chase, if it ended today).
public struct ChaseRouteLayer: MapLayerModule {
    public static let source = ChaseLogInfo.Layer.route
    public init() {}

    public var info: MapLayerInfo { ChaseLogInfo.manifest.mapLayers.first { $0.id == Self.source }! }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }
    public static let color = "#0A84FF"
    public var legend: [MapLegendItem] { [MapLegendItem("Where you've driven on this chase", color: Self.color, swatch: .line)] }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [
            MapStyleLayer(id: "chaselog.route.casing", kind: .line, source: Self.source,
                          layout: ["line-join": "round", "line-cap": "round"],
                          paint: ["line-color": "#FFFFFF", "line-opacity": 0.8, "line-width": .num(7 * env.scale)]),
            MapStyleLayer(id: "chaselog.route.line", kind: .line, source: Self.source,
                          layout: ["line-join": "round", "line-cap": "round"],
                          paint: ["line-color": .string(Self.color), "line-width": .num(4 * env.scale)]),
        ]
    }

    /// The track as one line (thinned to at most `maxPoints`, always keeping the last point).
    public static func geoJSON(_ points: [TrackPoint], title: String, maxPoints: Int = 3000) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        guard points.count >= 2 else { return b }
        let step = max(1, Int((Double(points.count) / Double(maxPoints)).rounded(.up)))
        var line = stride(from: 0, to: points.count, by: step).map { points[$0].point }
        if let last = points.last?.point, line.last != last { line.append(last) }
        b.line(line, id: "route", properties: ["title": .string(title), "miles": .num(TrackMath.miles(points))])
        return b
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        var rows: [MapDetailCard.Row] = []
        if let m = f.double("miles") { rows.append(.init("Driven", "\(Int(m.rounded())) mi")) }
        return MapDetailCard(id: "route", title: f.string("title") ?? "Chase route", subtitle: "Your GPS track",
                             systemImage: "point.topleft.down.to.point.bottomright.curvepath", color: Self.color, rows: rows,
                             layerID: Self.source)
    }
}
