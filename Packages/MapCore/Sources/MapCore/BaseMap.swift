import Foundation
import ChaseKit

/// What's under the layers.
public enum BaseMode: String, Codable, CaseIterable, Sendable, Identifiable {
    /// The vector street map alone.
    case map
    /// Imagery with roads and place names on top.
    case hybrid
    /// Imagery only.
    case imagery

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .map: return "Map"
        case .hybrid: return "Imagery + labels"
        case .imagery: return "Imagery only"
        }
    }

    public var systemImage: String {
        switch self {
        case .map: return "map"
        case .hybrid: return "square.2.layers.3d.top.filled"
        case .imagery: return "globe.americas.fill"
        }
    }

    public var showsImagery: Bool { self != .map }
}

/// The vector base map's look (OpenFreeMap styles, bundled in the app).
public enum BaseMapStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case liberty, positron, dark, fiord

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .liberty: return "Streets"
        case .positron: return "Light"
        case .dark: return "Dark"
        case .fiord: return "Dark blue"
        }
    }

    public var isDark: Bool { self == .dark || self == .fiord }

    /// The style actually drawn: night turns a light style dark; imagery labels use Streets by day, Dark at night.
    public static func resolved(chosen: BaseMapStyle, mode: BaseMode, night: Bool) -> BaseMapStyle {
        if mode == .hybrid { return night ? .dark : .liberty }
        if night && !chosen.isDark { return .dark }
        return chosen
    }
}

/// Files bundled with MapCore: styles, label glyphs, icon sprites and the county lines.
public enum MapResources {
    public static var root: URL? { Bundle.module.url(forResource: "MapResources", withExtension: nil) }

    /// `glyphs` for the style: bundled Noto Sans, so labels draw with no signal.
    public static var glyphsTemplate: String {
        guard let root else { return "https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf" }
        return MapURLs.trimmed(root.appendingPathComponent("glyphs", isDirectory: true)) + "/{fontstack}/{range}.pbf"
    }

    /// `sprite` for the style: the bundled OpenFreeMap icons.
    public static var sprite: String {
        guard let root else { return "https://tiles.openfreemap.org/sprites/ofm_f384/ofm" }
        return MapURLs.trimmed(root.appendingPathComponent("sprites", isDirectory: true)) + "/ofm"
    }

    public static func styleJSON(_ style: BaseMapStyle) -> JSONValue? {
        styleLock.lock(); defer { styleLock.unlock() }
        if let cached = styleCache[style] { return cached }
        guard let url = root?.appendingPathComponent("styles/\(style.rawValue).json"),
              let data = try? Data(contentsOf: url), let json = JSONValue.parse(data) else { return nil }
        styleCache[style] = json
        return json
    }

    // The styles are read once (the map composes its style often, e.g. while a thickness slider moves).
    private static let styleLock = NSLock()
    nonisolated(unsafe) private static var styleCache: [BaseMapStyle: JSONValue] = [:]

    /// Every county's outline (`CountyIndex`), all 50 states.
    public static var countiesURL: URL? { root?.appendingPathComponent("data/counties.json") }
    /// State, county, country and NWS office lines as vector tiles (spec 23, `BorderLayer`).
    public static var bordersURL: URL? { root?.appendingPathComponent("data/borders.pmtiles") }
    /// NWS zone and county outlines for drawing alerts (`NWSOutlines`).
    public static var nwsOutlinesURL: URL? { root?.appendingPathComponent("data/nws-outlines.json") }
}

/// The fonts bundled for labels. Use these names in `text-font`.
public enum MapFonts {
    public static let regular: JSONValue = ["Noto Sans Regular"]
    public static let bold: JSONValue = ["Noto Sans Bold"]
    public static let italic: JSONValue = ["Noto Sans Italic"]
}

/// The base map split into the parts the composer stacks around the module layers.
public struct BaseMapParts: Sendable {
    public var sources: [String: JSONValue] = [:]
    public var background: [JSONValue] = []
    /// Fills and lines (under module layers).
    public var shapes: [JSONValue] = []
    /// Labels and icons (above module shapes, below module points).
    public var labels: [JSONValue] = []
    /// Ids (with the "base-" prefix) of the base map's own lines of each kind, for layers that replace them.
    public var kinds: [BaseLayerKind: [String]] = [:]
}

/// Kinds of base map layers a module layer can replace (`MapLayerModule.replacesBase`).
public enum BaseLayerKind: String, Hashable, Sendable, CaseIterable {
    /// State lines (OpenMapTiles boundary, admin level 3 to 6).
    case stateBoundary
    /// Country lines (admin level 2).
    case countryBoundary

    /// The kind of a base map style layer, from its source layer and id.
    public static func of(styleLayerID id: String, sourceLayer: String, type: String) -> BaseLayerKind? {
        guard sourceLayer == "boundary", type == "line", !id.contains("disputed") else { return nil }
        if id.contains("country") || id.hasSuffix("_2") { return .countryBoundary }
        if id.contains("state") || id.hasSuffix("_3") || id.hasSuffix("_4") { return .stateBoundary }
        return nil
    }
}

public enum BaseMap {
    public static let sourceID = "openmaptiles"
    public static let onlineURL = "https://tiles.openfreemap.org/planet"
    public static let attribution = "<a href=\"https://openfreemap.org\">OpenFreeMap</a> © <a href=\"https://www.openmaptiles.org/\">OpenMapTiles</a> Data from <a href=\"https://www.openstreetmap.org/copyright\">OpenStreetMap</a>"

    /// Source layers kept as labels over imagery.
    static let labelSourceLayers: Set<String> = ["place", "transportation_name", "water_name", "waterway", "aerodrome_label"]
    /// Source layers kept as lines over imagery.
    static let lineSourceLayers: Set<String> = ["transportation", "boundary"]

    /// Splits an OpenFreeMap style for the chosen mode. `offlineFile` (a downloaded base map PMTiles) replaces the
    /// online tiles, and the online-only Natural Earth relief layer is dropped.
    public static func parts(style: JSONValue, mode: BaseMode, offlineFile: URL?) -> BaseMapParts {
        var parts = BaseMapParts()
        guard mode != .imagery, let layers = style["layers"]?.arrayValue else { return parts }
        let keepRelief = mode == .map && offlineFile == nil

        for (id, src) in style["sources"]?.objectValue ?? [:] {
            if id == sourceID {
                var s = src
                if let file = offlineFile {
                    s = ["type": "vector", "url": .string(MapURLs.pmtiles(file)), "attribution": .string(attribution)]
                }
                parts.sources[id] = s
            } else if keepRelief {
                parts.sources[id] = src
            }
        }

        for var layer in layers {
            guard let type = layer["type"]?.stringValue, let id = layer["id"]?.stringValue else { continue }
            if type == "fill-extrusion" { continue }
            if let src = layer["source"]?.stringValue, parts.sources[src] == nil { continue }
            let sourceLayer = layer["source-layer"]?.stringValue ?? ""
            layer["id"] = .string("base-" + id)
            if let kind = BaseLayerKind.of(styleLayerID: id, sourceLayer: sourceLayer, type: type) {
                parts.kinds[kind, default: []].append("base-" + id)
            }
            switch mode {
            case .map:
                if type == "background" { parts.background.append(layer) }
                else if type == "symbol" { parts.labels.append(layer) }
                else { parts.shapes.append(layer) }
            case .hybrid:
                if type == "symbol", labelSourceLayers.contains(sourceLayer) {
                    parts.labels.append(layer)
                } else if type == "line", lineSourceLayers.contains(sourceLayer), !id.contains("tunnel"), !id.contains("pier"),
                          !id.contains("path") {
                    var paint = layer["paint"]?.objectValue ?? [:]
                    if paint["line-opacity"] == nil { paint["line-opacity"] = 0.75 }
                    layer["paint"] = .object(paint)
                    parts.shapes.append(layer)
                }
            case .imagery:
                break
            }
        }
        return parts
    }

    /// Picks the downloaded base map file to draw: the biggest one that covers `center` (nil = use online tiles).
    public static func pickFile(_ files: [OfflineLayerFile], center: (lat: Double, lon: Double)?) -> OfflineLayerFile? {
        let usable = files.filter { $0.header?.mapLibreCanRead ?? true }
        guard let center else { return usable.max { ($0.header?.boxArea ?? 0) < ($1.header?.boxArea ?? 0) } }
        return usable.filter { $0.header?.contains(lat: center.lat, lon: center.lon) ?? false }
            .max { ($0.header?.boxArea ?? 0) < ($1.header?.boxArea ?? 0) }
    }
}
