import Foundation
import ChaseKit
import StormRadioCore

/// Builds a GeoJSON FeatureCollection for a live GeoJSON source (`MapLayerCenter.setGeoJSON`).
public struct GeoJSONBuilder: Sendable {
    public private(set) var features: [JSONValue] = []

    public init() {}

    public var isEmpty: Bool { features.isEmpty }

    public mutating func point(_ p: GeoPoint, id: String? = nil, properties: [String: JSONValue] = [:]) {
        add(["type": "Point", "coordinates": Self.coord(p)], id: id, properties: properties)
    }

    public mutating func line(_ points: [GeoPoint], id: String? = nil, properties: [String: JSONValue] = [:]) {
        guard points.count >= 2 else { return }
        add(["type": "LineString", "coordinates": .array(points.map(Self.coord))], id: id, properties: properties)
    }

    /// A polygon or multipolygon. Rings are closed automatically.
    public mutating func shape(_ shape: GeoShape, id: String? = nil, properties: [String: JSONValue] = [:]) {
        let polys = shape.polygons.filter { $0.outer.count >= 3 }.map { poly -> JSONValue in
            .array(([poly.outer] + poly.holes).filter { $0.count >= 3 }.map { Self.ring($0) })
        }
        guard !polys.isEmpty else { return }
        if polys.count == 1 {
            add(["type": "Polygon", "coordinates": polys[0]], id: id, properties: properties)
        } else {
            add(["type": "MultiPolygon", "coordinates": .array(polys)], id: id, properties: properties)
        }
    }

    public mutating func add(_ geometry: JSONValue, id: String?, properties: [String: JSONValue]) {
        var f: JSONValue = ["type": "Feature", "geometry": geometry, "properties": .object(properties)]
        if let id { f["id"] = .string(id) }
        features.append(f)
    }

    public var value: JSONValue { ["type": "FeatureCollection", "features": .array(features)] }

    public var data: Data { Data(value.compactJSON.utf8) }

    static func coord(_ p: GeoPoint) -> JSONValue {
        [.number((p.lon * 100_000).rounded() / 100_000), .number((p.lat * 100_000).rounded() / 100_000)]
    }

    static func ring(_ pts: [GeoPoint]) -> JSONValue {
        var r = pts
        if let f = r.first, f != r.last { r.append(f) }
        return .array(r.map(coord))
    }
}

/// Colors as "#RRGGBB" (the same as the app's Theme, so map and lists match).
public enum MapColors {
    public static let red = "#FF3B30", orange = "#FF9500", green = "#34C759", yellow = "#FFCC00", pink = "#FF2D55"
    public static let mint = "#00C7BE", cyan = "#32ADE6", brown = "#A2845E", purple = "#AF52DE", blue = "#007AFF"
    public static let teal = "#30B0C7", gray = "#8E8E93", white = "#FFFFFF", black = "#000000"

    public static func event(_ event: String) -> String {
        switch event {
        case "Tornado Warning", "Extreme Wind Warning": return red
        case "Severe Thunderstorm Warning": return orange
        case "Flash Flood Warning": return green
        case "Special Weather Statement": return "#66BFFF"
        case "Tornado Watch": return yellow
        case "Severe Thunderstorm Watch": return pink
        case "Flash Flood Watch", "Flood Watch": return mint
        case "Flood Warning", "Flood Advisory": return "#00994D"
        case "Snow Squall Warning", "Blizzard Warning", "Winter Storm Warning", "Ice Storm Warning": return cyan
        case "Dust Storm Warning": return brown
        case "Hurricane Warning", "Tropical Storm Warning", "Storm Surge Warning": return purple
        default: return gray
        }
    }

    public static func report(_ c: ReportCategory) -> String {
        switch c {
        case .tornado: return red
        case .funnelCloud, .wallCloud: return orange
        case .hail: return green
        case .windGust, .windDamage: return blue
        case .flashFlood, .flood, .heavyRain: return teal
        case .snow: return cyan
        case .other: return gray
        }
    }

    /// The icon for a report type: the app's own icons ("uc.…", App/Map/ChaseIcons.xcassets) or an SF Symbol.
    public static func reportIcon(_ c: ReportCategory) -> String {
        switch c {
        case .tornado: return "uc.tornado"
        case .funnelCloud: return "uc.funnel"
        case .wallCloud: return "uc.wallcloud"
        case .hail: return "uc.hail"
        case .windGust: return "wind"
        case .windDamage: return "uc.winddamage"
        case .flashFlood, .flood: return "uc.flooding"
        case .heavyRain: return "cloud.heavyrain"
        case .snow: return "uc.snow"
        case .other: return "exclamationmark.bubble"
        }
    }
}
