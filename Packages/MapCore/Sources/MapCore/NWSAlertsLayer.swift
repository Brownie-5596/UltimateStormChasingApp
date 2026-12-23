import Foundation
import ChaseKit
import StormRadioCore

// Every active NWS alert on the map (spec 20), whatever the radio profile speaks: warnings, watches, advisories,
// statements. Four layers (one switch each in Layers), colored like the NWS hazard map (weather.gov/help-map).
// Alerts without a polygon of their own are drawn from the bundled NWS zone and county outlines (`NWSOutlines`).

/// Which switch an alert belongs to.
public enum NWSAlertCategory: String, CaseIterable, Sendable {
    case warning, watch, advisory, statement

    public static func of(event: String) -> NWSAlertCategory {
        let e = event.lowercased()
        if e.hasSuffix("warning") || e.contains("emergency") { return .warning }
        if e.hasSuffix("watch") { return .watch }
        if e.hasSuffix("advisory") || e.hasSuffix("alert") { return .advisory }
        return .statement
    }

    /// The layer id ("map.warnings" keeps the old warnings switch's on/off).
    public var layerID: String {
        switch self {
        case .warning: return MapEngineInfo.warnings
        case .watch: return MapEngineInfo.watches
        case .advisory: return MapEngineInfo.advisories
        case .statement: return MapEngineInfo.statements
        }
    }

    public var title: String {
        switch self {
        case .warning: return "Warnings"
        case .watch: return "Watches"
        case .advisory: return "Advisories"
        case .statement: return "Statements and other"
        }
    }

    /// Fill strength: warnings strongest, so a winter full of advisories doesn't hide the map.
    var fillOpacity: Double {
        switch self {
        case .warning: return 0.28
        case .watch: return 0.16
        case .advisory: return 0.14
        case .statement: return 0.12
        }
    }

    var lineWidth: Double {
        switch self {
        case .warning: return 2.5
        case .watch: return 2
        case .advisory, .statement: return 1.5
        }
    }
}

/// The NWS hazard map colors (weather.gov/help-map), by event name.
public enum NWSHazardColors {
    public static let table: [String: String] = [
        "Tornado Warning": "#FF0000", "Extreme Wind Warning": "#FF8C00", "Severe Thunderstorm Warning": "#FFA500",
        "Flash Flood Warning": "#8B0000", "Flash Flood Statement": "#8B0000", "Severe Weather Statement": "#00FFFF",
        "Snow Squall Warning": "#C71585", "Dust Storm Warning": "#FFE4C4", "Special Marine Warning": "#FFA500",
        "Blizzard Warning": "#FF4500", "Winter Storm Warning": "#FF69B4", "Ice Storm Warning": "#8B008B",
        "Lake Effect Snow Warning": "#008B8B", "Extreme Cold Warning": "#0000FF", "Wind Chill Warning": "#B0C4DE",
        "High Wind Warning": "#DAA520", "Red Flag Warning": "#FF1493", "Excessive Heat Warning": "#C71585",
        "Extreme Heat Warning": "#C71585", "Freeze Warning": "#483D8B", "Hard Freeze Warning": "#9400D3",
        "Flood Warning": "#00FF00", "Coastal Flood Warning": "#228B22", "Lakeshore Flood Warning": "#228B22",
        "River Flood Warning": "#00FF00", "Hurricane Warning": "#DC143C", "Tropical Storm Warning": "#B22222",
        "Storm Surge Warning": "#B524F7", "Tsunami Warning": "#FD6347", "Avalanche Warning": "#1E90FF",
        "Gale Warning": "#DDA0DD", "Storm Warning": "#9400D3", "Heavy Freezing Spray Warning": "#00BFFF",
        "Earthquake Warning": "#8B4513", "Fire Warning": "#A0522D", "Civil Danger Warning": "#FFB6C1",
        "Tornado Watch": "#FFFF00", "Severe Thunderstorm Watch": "#DB7093", "Flash Flood Watch": "#2E8B57",
        "Flood Watch": "#2E8B57", "Winter Storm Watch": "#4682B4", "Extreme Cold Watch": "#5F9EA0",
        "Wind Chill Watch": "#5F9EA0", "High Wind Watch": "#B8860B", "Fire Weather Watch": "#FFDEAD",
        "Excessive Heat Watch": "#800000", "Extreme Heat Watch": "#800000", "Freeze Watch": "#00FFFF",
        "Hard Freeze Watch": "#4169E1", "Hurricane Watch": "#FF00FF", "Tropical Storm Watch": "#F08080",
        "Storm Surge Watch": "#DB7FF7", "Avalanche Watch": "#F4A460", "Gale Watch": "#FFC0CB",
        "Winter Weather Advisory": "#7B68EE", "Wind Advisory": "#D2B48C", "Cold Weather Advisory": "#AFEEEE",
        "Wind Chill Advisory": "#AFEEEE", "Dense Fog Advisory": "#708090", "Dense Smoke Advisory": "#F0E68C",
        "Frost Advisory": "#6495ED", "Freezing Fog Advisory": "#008080", "Freezing Rain Advisory": "#DA70D6",
        "Heat Advisory": "#FF7F50", "Flood Advisory": "#00FF7F", "Small Craft Advisory": "#D8BFD8",
        "Blowing Dust Advisory": "#BDB76B", "Lake Wind Advisory": "#D2B48C", "Air Quality Alert": "#808080",
        "Ashfall Advisory": "#696969", "Coastal Flood Advisory": "#7CFC00", "Lake Effect Snow Advisory": "#48D1CC",
        "Special Weather Statement": "#FFE4B5", "Hazardous Weather Outlook": "#EEE8AA", "Hydrologic Outlook": "#90EE90",
        "Flood Statement": "#00FF00", "Short Term Forecast": "#98FB98", "Child Abduction Emergency": "#FFFFFF",
        "Civil Emergency Message": "#FFB6C1", "Local Area Emergency": "#C0C0C0", "Coastal Flood Statement": "#6B8E23",
        "Air Stagnation Advisory": "#808080", "Beach Hazards Statement": "#40E0D0", "Rip Current Statement": "#40E0D0",
        "Marine Weather Statement": "#FFDAB9", "Hydrologic Statement": "#90EE90",
    ]

    public static func color(_ event: String) -> String {
        if let c = table[event] { return c }
        switch NWSAlertCategory.of(event: event) {
        case .warning: return "#FF6347"
        case .watch: return "#E6C300"
        case .advisory: return "#9370DB"
        case .statement: return "#C0C0C0"
        }
    }

    /// Legend lines for each switch: the alerts you'll see most in the chase states.
    public static func legend(_ c: NWSAlertCategory) -> [MapLegendItem] {
        let names: [String]
        switch c {
        case .warning: names = ["Tornado Warning", "Severe Thunderstorm Warning", "Flash Flood Warning", "Flood Warning",
                                "Blizzard Warning", "Winter Storm Warning", "Ice Storm Warning", "Snow Squall Warning",
                                "Extreme Cold Warning", "High Wind Warning", "Red Flag Warning"]
        case .watch: names = ["Tornado Watch", "Severe Thunderstorm Watch", "Flood Watch", "Winter Storm Watch",
                              "Extreme Cold Watch", "High Wind Watch", "Fire Weather Watch"]
        case .advisory: names = ["Winter Weather Advisory", "Wind Advisory", "Cold Weather Advisory", "Dense Fog Advisory",
                                 "Frost Advisory", "Freezing Rain Advisory", "Heat Advisory", "Flood Advisory", "Air Quality Alert"]
        case .statement: names = ["Special Weather Statement", "Severe Weather Statement", "Hazardous Weather Outlook",
                                  "Hydrologic Outlook", "Other alerts"]
        }
        return names.map { MapLegendItem($0, color: $0 == "Other alerts" ? "#C0C0C0" : color($0), swatch: .fill) }
    }
}

/// NWS public forecast zone and county outlines bundled with the app (`MapResources/data/nws-outlines.json`, built by
/// `Packages/MapCore/tools/nws-outlines/make_nws_outlines.py` from the NWS shapefiles). Keyed by UGC: "NDZ027",
/// "NDC035". Simplified to about 1 km: for shading alert areas, not for "am I inside" decisions.
public final class NWSOutlines: @unchecked Sendable {
    public static let shared = NWSOutlines(url: MapResources.nwsOutlinesURL)

    private let url: URL?
    private let lock = NSLock()
    private var loaded: [String: [[Int]]]?
    private var scale = 1000.0

    public init(url: URL?) { self.url = url }

    /// From the file's JSON (tests).
    public init(data: Data) {
        url = nil
        load(data)
    }

    private func load(_ data: Data?) {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let outlines = obj["outlines"] as? [String: [[Int]]] else { loaded = [:]; return }
        scale = (obj["scale"] as? Double) ?? Double((obj["scale"] as? Int) ?? 1000)
        loaded = outlines
    }

    private var table: [String: [[Int]]] {
        lock.lock(); defer { lock.unlock() }
        if loaded == nil { load(url.flatMap { try? Data(contentsOf: $0) }) }
        return loaded ?? [:]
    }

    /// Reads the file now (call from a background task at launch).
    public func warmUp() { _ = table }

    public var count: Int { table.count }

    /// The outline of one zone or county.
    public func shape(ugc: String) -> GeoShape? {
        guard let rings = table[ugc.uppercased()] else { return nil }
        let polys = rings.compactMap { decode($0) }.map { GeoPolygon(outer: $0) }
        return polys.isEmpty ? nil : GeoShape(polygons: polys)
    }

    /// Every zone and county of an alert, as one shape (nil if none is known).
    public func shape(for ugcs: [String]) -> GeoShape? {
        let polys = ugcs.compactMap { shape(ugc: $0) }.flatMap(\.polygons)
        return polys.isEmpty ? nil : GeoShape(polygons: polys)
    }

    private func decode(_ flat: [Int]) -> [GeoPoint]? {
        guard flat.count >= 8, flat.count % 2 == 0 else { return nil }
        var pts: [GeoPoint] = []
        pts.reserveCapacity(flat.count / 2)
        var x = 0, y = 0
        for i in stride(from: 0, to: flat.count, by: 2) {
            x += flat[i]; y += flat[i + 1]
            pts.append(GeoPoint(lat: Double(y) / scale, lon: Double(x) / scale))
        }
        return pts
    }
}

/// Which states the map downloads alerts for.
public enum MapAlertCoverage {
    /// The chase states: ND, SD, NE, MN, IA, KS.
    public static let chaseStates = ["ND", "SD", "NE", "MN", "IA", "KS"]

    /// The chase states and their neighbors, plus the states the map is looking at (`box`: south, west, north, east).
    /// Nil = the whole U.S. `extraArea` false (Data Saver on cellular) leaves out what the map is looking at.
    public static func states(box: (south: Double, west: Double, north: Double, east: Double)?, wholeUS: Bool,
                              extraArea: Bool) -> [String]? {
        if wholeUS && extraArea { return nil }
        var out = StateNeighbors.withNeighbors(chaseStates)
        if extraArea, let b = box {
            // Big views (most of the country) download everything at once.
            if (b.north - b.south) > 18 || (b.east - b.west) > 30 { return nil }
            for s in statesIn(box: b) where !out.contains(s) { out.append(s) }
        }
        return out
    }

    /// States with a county center in the box (grown by half a degree, so a state just off screen counts).
    public static func statesIn(box b: (south: Double, west: Double, north: Double, east: Double)) -> [String] {
        var out: [String] = []
        for c in CountyDirectory.all where c.point.lat >= b.south - 0.5 && c.point.lat <= b.north + 0.5
            && c.point.lon >= b.west - 0.5 && c.point.lon <= b.east + 0.5 && !out.contains(c.state) {
            out.append(c.state)
        }
        return out.sorted()
    }
}

/// One switch's worth of NWS alerts (Warnings, Watches, Advisories, Statements and other).
public struct NWSAlertsLayer: MapLayerModule {
    public let category: NWSAlertCategory
    public init(_ category: NWSAlertCategory) { self.category = category }

    public var source: String { category.layerID }
    public var info: MapLayerInfo { MapEngineInfo.layer(category.layerID) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }
    public var legend: [MapLegendItem] { NWSHazardColors.legend(category) }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [
            MapStyleLayer(id: "\(source).fill", kind: .fill, source: source,
                          layout: ["fill-sort-key": ["get", "sort"]],
                          paint: ["fill-color": ["get", "color"],
                                  "fill-opacity": .num(min(1, category.fillOpacity * env.alertLook.fillFactor))]),
            MapStyleLayer(id: "\(source).line", kind: .line, source: source,
                          layout: ["line-sort-key": ["get", "sort"], "line-join": "round"],
                          paint: ["line-color": ["get", "color"],
                                  "line-width": ["*", ["get", "width"], .num(env.scale * env.alertLook.widthFactor)],
                                  "line-opacity": ["case", ["get", "fromZones"], 0.75, 1]]),
        ]
    }

    /// The category's alerts as shapes. `radioInRange`: ids of alerts the radio is tracking in range (drawn a bit
    /// bolder). Alerts with no polygon use the outlines of their zones and counties.
    public static func geoJSON(_ alerts: [WeatherAlert], category: NWSAlertCategory, radioInRange: Set<String> = [],
                               outlines: NWSOutlines = .shared) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        for a in alerts where NWSAlertCategory.of(event: a.event) == category {
            let shape: GeoShape?
            var fromZones = a.geometryFromZones
            if let g = a.geometry, !a.geometryFromZones {
                shape = g
            } else if let s = outlines.shape(for: a.ugc) {
                shape = s
                fromZones = true
            } else {
                shape = a.geometry
            }
            guard let shape else { continue }
            let bold = radioInRange.contains(a.id)
            b.shape(shape, id: a.id, properties: [
                "id": .string(a.id), "event": .string(a.event), "color": .string(NWSHazardColors.color(a.event)),
                "width": .num(category.lineWidth + (bold ? 1 : 0)), "fromZones": .bool(fromZones),
                // Polygon warnings over zone-based ones; tornado over severe over the rest.
                "sort": .int((fromZones ? 0 : 100) + priority(a.event)),
            ])
        }
        return b
    }

    static func priority(_ event: String) -> Int {
        switch event {
        case "Tornado Warning": return 50
        case "Extreme Wind Warning": return 45
        case "Severe Thunderstorm Warning", "Snow Squall Warning": return 40
        case "Flash Flood Warning": return 35
        case "Tornado Watch": return 30
        case "Severe Thunderstorm Watch": return 25
        // Overlapping county-wide alerts: the more dangerous one on top.
        case "Blizzard Warning", "Ice Storm Warning": return 24
        case "Winter Storm Warning", "Extreme Cold Warning", "High Wind Warning": return 22
        case "Winter Weather Advisory", "Freezing Rain Advisory": return 14
        default: return 10
        }
    }

    /// Alerts are listed by the tap sheet (headline, times and full text), not as cards.
    public func card(for feature: MapFeature) -> MapDetailCard? { nil }
}

/// Times for an alert's row: "Until 9:45 PM" / "From 6 AM Sat until noon Sun".
public enum NWSAlertTimes {
    public static func text(_ a: WeatherAlert, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        // The same time zone as the times themselves, or "today" is wrong near midnight.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        func t(_ d: Date) -> String {
            f.dateFormat = cal.isDate(d, inSameDayAs: now) ? "h:mm a" : abs(d.timeIntervalSince(now)) > 6 * 86_400 ? "h:mm a MMM d" : "h:mm a EEE"
            return f.string(from: d)
        }
        let start = a.onset ?? a.effective
        let end = a.endTime
        if let s = start, s > now.addingTimeInterval(60) {
            return end.map { "From \(t(s)) until \(t($0))" } ?? "From \(t(s))"
        }
        return end.map { "Until \(t($0))" } ?? "In effect"
    }
}
