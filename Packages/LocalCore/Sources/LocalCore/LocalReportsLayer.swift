import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// The "Local reports" layer on the main Map (spec 20): one pin per group (merged like Feed › Local), colored by
/// urgency, with the report-type icon and a count when several sources reported it. The app pushes the groups Feed ›
/// Local shows (same filters) with `MapLayerCenter.shared.setGeoJSON(LocalMapLayer.builder(...), source: Self.source)`.
public struct LocalReportsLayer: MapLayerModule {
    public static let source = LocalInfo.mapLayer
    /// Route prefix for the card's **Open** button: "local:<group id>" opens the full report.
    public static let routePrefix = "local"

    public init() {}

    public var info: MapLayerInfo {
        LocalInfo.manifest.mapLayers.first { $0.id == LocalInfo.mapLayer }
            ?? MapLayerInfo(id: LocalInfo.mapLayer, title: "Local reports", group: .weather, systemImage: "megaphone")
    }

    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        LocalUrgency.allCases.reversed().map { MapLegendItem("\($0.label) local report", color: LocalMapLayer.color($0), swatch: .dot) }
    }

    /// White icons drawn on the colored circles.
    public var images: [MapImage] {
        LocalMapLayer.allIcons.map { MapImage(name: LocalMapLayer.imageName($0), systemName: $0, size: 15) }
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let text: JSONValue = env.overImagery || env.night ? "#FFFFFF" : "#1C1C1E"
        let halo: JSONValue = env.overImagery || env.night ? "rgba(0,0,0,0.85)" : "rgba(255,255,255,0.9)"
        return [
            MapStyleLayer(id: "local.reports.dot", kind: .circle, source: Self.source,
                          layout: ["circle-sort-key": ["get", "sort"]],
                          paint: ["circle-color": ["get", "color"], "circle-radius": .num(12 * env.scale),
                                  "circle-stroke-color": "#FFFFFF", "circle-stroke-width": 2]),
            MapStyleLayer(id: "local.reports.icon", kind: .symbol, source: Self.source,
                          layout: ["icon-image": ["get", "icon"], "icon-size": .num(env.scale), "icon-allow-overlap": true,
                                   "icon-ignore-placement": true, "symbol-sort-key": ["get", "sort"]]),
            // How many sources reported it, top right of the pin.
            MapStyleLayer(id: "local.reports.count", kind: .symbol, source: Self.source, filter: [">", ["get", "count"], 1],
                          layout: ["text-field": ["to-string", ["get", "count"]], "text-font": MapFonts.bold,
                                   "text-size": .num(11 * env.scale), "text-offset": [1.1, -1.1], "text-allow-overlap": true,
                                   "text-ignore-placement": true],
                          paint: ["text-color": "#1C1C1E", "text-halo-color": "#FFFFFF", "text-halo-width": 2.5]),
            MapStyleLayer(id: "local.reports.label", kind: .symbol, source: Self.source, minzoom: 9,
                          layout: ["text-field": ["get", "title"], "text-font": MapFonts.regular, "text-size": .num(11 * env.scale),
                                   "text-offset": [0, 1.5], "text-anchor": "top", "text-optional": true, "text-max-width": 12],
                          paint: ["text-color": text, "text-halo-color": halo, "text-halo-width": 1.5]),
        ]
    }

    /// The Map's normal card: source, text, time ago, distance and direction from you, **Open** and
    /// **Open the post**.
    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let id = f.string("id") else { return nil }
        let urgency = LocalUrgency(rawValue: Int(f.double("urgency") ?? 1)) ?? .normal
        var rows: [MapDetailCard.Row] = []
        let count = Int(f.double("count") ?? 1)
        rows.append(.init("Source", (f.string("source") ?? "Unknown") + (count > 1 ? " (+\(count - 1) more)" : "")))
        if let t = f.string("trust"), !t.isEmpty { rows.append(.init("Trust", t)) }
        if let a = f.string("about"), !a.isEmpty { rows.append(.init("About", a)) }
        if let o = f.string("official"), !o.isEmpty { rows.append(.init("511", o)) }
        if f.string("timeUnknown") != nil { rows.append(.init("When", "Time unknown")) }
        else if let t = f.string("lastAt").flatMap(ISO8601.parse) { rows.append(.init("When", LocalMapLayer.ago(t))) }
        if let p = f.location, let d = MapYou.shared.distanceText(to: p) { rows.append(.init("From you", d)) }
        if let place = f.string("place"), !place.isEmpty { rows.append(.init("Place", place)) }
        var actions: [MapDetailCard.Action] = [.init("Open", systemImage: "doc.text", .route("\(Self.routePrefix):\(id)"))]
        if let u = f.string("url"), let url = URL(string: u), url.scheme == "https" || url.scheme == "http" {
            actions.append(.init("Open the post", systemImage: "arrow.up.forward.square", .openURL(url)))
        }
        return MapDetailCard(id: "local:\(id)", title: urgency >= .notable ? "\(urgency.label) local report" : "Local report",
                             subtitle: f.string("title"), systemImage: f.string("iconName") ?? "megaphone",
                             color: LocalMapLayer.color(urgency), rows: rows, text: f.string("text"), actions: actions,
                             layerID: LocalInfo.mapLayer)
    }
}

public extension LocalMapLayer {
    /// Pin colors by urgency (same as Feed › Local).
    static func color(_ u: LocalUrgency) -> String {
        switch u {
        case .critical: return MapColors.red
        case .notable: return MapColors.orange
        case .normal: return MapColors.blue
        case .low: return MapColors.gray
        }
    }

    /// The pin's icon: the report type's icon, else urgency, else the source.
    static func icon(_ c: LocalCluster) -> String {
        if c.road != nil { return c.isOnlyReopening ? "exclamationmark.circle" : "nosign" }
        if c.damage != nil { return "house" }
        if let cat = c.reports.lazy.compactMap(\.category).first { return MapColors.reportIcon(cat) }
        switch c.urgency.level {
        case .critical: return "exclamationmark.triangle.fill"
        case .notable: return "exclamationmark.circle"
        default: return c.primary.sourceKind.systemImage
        }
    }

    /// Every icon a pin can have (the map draws them once per style).
    static var allIcons: [String] {
        var out: [String] = []
        let all = ReportCategory.allCases.map(MapColors.reportIcon) + ["exclamationmark.triangle.fill", "exclamationmark.circle", "nosign", "house"]
            + LocalSourceKind.allCases.map(\.systemImage)
        for i in all where !out.contains(i) { out.append(i) }
        return out
    }

    static func imageName(_ icon: String) -> String { "local.reports.icon." + icon }

    /// The groups as map features (one point per group with a place), newest and most urgent on top.
    static func builder(_ clusters: [LocalCluster], roads: Official511? = nil, now: Date = Date()) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        // Old posts going around again aren't happening now, so they aren't on the map.
        for c in clusters where !c.isOld && c.verdict != "false" {
            guard let p = c.point else { continue }
            let r = c.primary
            let match = roads?.match(c)
            let icon = icon(c)
            var props: [String: JSONValue] = [
                "id": .string(c.id), "title": .string(c.place?.label ?? r.source), "text": .string(r.text),
                "source": .string(r.source), "count": .int(c.reports.count), "urgency": .int(c.urgency.level.rawValue),
                "lastAt": .string(ISO8601.string(c.shownAt)), "color": .string(color(c.urgency.level)),
                "icon": .string(imageName(icon)), "iconName": .string(icon), "place": .string(c.place?.label ?? ""),
                // A post that only says a road reopened never covers a closure's pin at the same place, and nor does anything that's only as urgent.
                "sort": .int(c.isOnlyReopening ? -1 : c.urgency.level.rawValue * 2 + (c.isLiveClosure ? 1 : 0)),
                "trust": .string(c.trustLine),
            ]
            if c.isTimeUnknown { props["timeUnknown"] = "yes" }
            let about = [c.closureLine ?? (c.isOnlyReopening ? nil : c.damage?.line), c.reopenLine(match, now: now)].compactMap { $0 }.joined(separator: ". ")
            if !about.isEmpty { props["about"] = .string(c.stayClear ? about + ". Stay clear." : about) }
            else if c.stayClear { props["about"] = "Stay clear" }
            if let m = match { props["official"] = .string(m.text) }
            if let u = r.link { props["url"] = .string(u.absoluteString) }
            b.point(p, id: c.id, properties: props)
        }
        return b
    }

    /// "4 min ago", "just now".
    static func ago(_ d: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(d))
        if s < 45 { return "Just now" }
        if s < 3600 { return "\(max(1, s / 60)) min ago" }
        if s < 86400 { return "\(s / 3600) hr \((s % 3600) / 60) min ago" }
        return "\(s / 86400) days ago"
    }
}
