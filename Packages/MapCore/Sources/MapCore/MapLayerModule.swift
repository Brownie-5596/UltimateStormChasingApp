import Foundation
import ChaseKit
import StormRadioCore

/// The drawing side of one map layer (spec 01). A module that adds something to the map makes one of these per
/// layer id it declared in its manifest (`MapLayerInfo`), and registers it with the app's `MapLayerCenter` from its
/// `start(services:)`. Everything here is plain data, so it builds and tests on Linux. See docs/ARCHITECTURE.md,
/// "Map layers".
///
/// The map engine adds the layer's sources and style layers to the map's style, shows/hides them with the layer
/// menu, asks the layer for a detail card when something of it is tapped, and asks it for driving alerts.
public protocol MapLayerModule {
    /// Same as in the module's manifest: id ("roads.railroads"), title, group, icon, default on/off.
    var info: MapLayerInfo { get }
    /// Preset ids this layer is part of ("chase", "winter", "night"): tapping the preset turns it on.
    /// A preset turns every other layer off, and a driving alert only works while its layer is on. So a layer with a
    /// safety alert must list all three.
    var presets: Set<String> { get }
    /// Shown under the layer in the layer menu.
    var legend: [MapLegendItem] { get }
    /// Icons the style layers use (`icon-image`), drawn by the app from SF Symbols.
    var images: [MapImage] { get }
    /// Sources this layer needs. Ids must start with the layer id (`"roads.railroads"`, `"roads.railroads.nd"`).
    func sources(in env: MapEnvironment) -> [MapSource]
    /// MapLibre style layers, bottom to top. Ids must start with the layer id.
    func styleLayers(in env: MapEnvironment) -> [MapStyleLayer]
    /// The card for a tapped feature of one of this layer's style layers (nil = nothing to show).
    func card(for feature: MapFeature) -> MapDetailCard?
    /// Things on the road ahead worth saying ("railroad crossing in half a mile"). Called with every new location
    /// while driving, only when the layer is visible. Keep it quick (precompute an index of your features).
    func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert]
    /// The radio just started saying one of this layer's alerts.
    func alertSpoken(_ alert: DrivingAlert)
    /// Cards for a tap anywhere on the map while this layer is on, found by the layer itself rather than by a drawn
    /// feature under the finger (county lines: the county you tapped inside). `zoom` is the map's zoom.
    func cards(at point: GeoPoint, zoom: Double) -> [MapDetailCard]
    /// The base map's own lines this layer replaces: hidden while this layer is on (no doubled state lines).
    var replacesBase: Set<BaseLayerKind> { get }
}

public extension MapLayerModule {
    var presets: Set<String> { [] }
    var legend: [MapLegendItem] { [] }
    var images: [MapImage] { [] }
    func card(for feature: MapFeature) -> MapDetailCard? { nil }
    func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] { [] }
    func alertSpoken(_ alert: DrivingAlert) {}
    func cards(at point: GeoPoint, zoom: Double) -> [MapDetailCard] { [] }
    var replacesBase: Set<BaseLayerKind> { [] }
}

// MARK: - Sources

/// One MapLibre source (`"sources": {id: spec}` in the style).
public struct MapSource: Hashable, Sendable {
    public var id: String
    /// The source object exactly as in the MapLibre style spec.
    public var spec: JSONValue

    public init(id: String, spec: JSONValue) {
        self.id = id
        self.spec = spec
    }

    /// A GeoJSON source the app fills and updates at run time with `MapLayerCenter.setGeoJSON(_:source:)`.
    /// Starts empty.
    public static func liveGeoJSON(_ id: String, cluster: Bool = false) -> MapSource {
        var spec: JSONValue = ["type": "geojson", "data": ["type": "FeatureCollection", "features": []]]
        if cluster { spec["cluster"] = true; spec["clusterRadius"] = 40 }
        return MapSource(id: id, spec: spec)
    }

    /// A GeoJSON source with fixed data (inline) or a URL (`file://` for a bundled or downloaded file).
    public static func geoJSON(_ id: String, data: JSONValue) -> MapSource {
        MapSource(id: id, spec: ["type": "geojson", "data": data])
    }

    public static func geoJSON(_ id: String, url: URL) -> MapSource {
        MapSource(id: id, spec: ["type": "geojson", "data": .string(url.absoluteString)])
    }

    /// A vector source from a TileJSON URL or a `pmtiles://` URL.
    public static func vector(_ id: String, url: String, attribution: String? = nil) -> MapSource {
        var spec: JSONValue = ["type": "vector", "url": .string(url)]
        if let attribution { spec["attribution"] = .string(attribution) }
        return MapSource(id: id, spec: spec)
    }

    /// A downloaded PMTiles file (vector, raster or raster-dem). The file must use gzip or no tile compression.
    public static func pmtiles(_ id: String, file: URL, kind: PMTilesKind = .vector, attribution: String? = nil,
                               tileSize: Int? = nil, encoding: String? = nil) -> MapSource {
        var spec: JSONValue = ["type": .string(kind.rawValue), "url": .string(MapURLs.pmtiles(file))]
        if let attribution { spec["attribution"] = .string(attribution) }
        if let tileSize { spec["tileSize"] = .int(tileSize) }
        if let encoding { spec["encoding"] = .string(encoding) }
        return MapSource(id: id, spec: spec)
    }

    public enum PMTilesKind: String, Sendable {
        case vector, raster
        case rasterDEM = "raster-dem"
    }

    /// Raster tiles from URL templates (`{z}/{x}/{y}`, `{bbox-epsg-3857}`).
    public static func raster(_ id: String, tiles: [String], tileSize: Int = 256, minzoom: Int = 0, maxzoom: Int = 22,
                              attribution: String? = nil) -> MapSource {
        var spec: JSONValue = ["type": "raster", "tiles": .array(tiles.map { .string($0) }), "tileSize": .int(tileSize),
                               "minzoom": .int(minzoom), "maxzoom": .int(maxzoom)]
        if let attribution { spec["attribution"] = .string(attribution) }
        return MapSource(id: id, spec: spec)
    }

    /// Is this a GeoJSON source the app feeds at run time (empty inline FeatureCollection)?
    public var isLiveGeoJSON: Bool {
        guard spec["type"]?.stringValue == "geojson", let data = spec["data"], data["type"]?.stringValue == "FeatureCollection" else { return false }
        return data["features"]?.arrayValue?.isEmpty ?? false
    }
}

// MARK: - Style layers

/// One MapLibre style layer (`"layers": [...]` in the style).
public struct MapStyleLayer: Hashable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case fill, line, symbol, circle, heatmap, raster, hillshade, background
        case fillExtrusion = "fill-extrusion"
    }

    /// Where it goes in the map's stacking order. Lines and fills sit under the base map's labels; points and labels
    /// sit on top of them. Within a zone, layers go in layer-group order (roads, hazards, places, tools, then weather
    /// on top), then by `MapLayerInfo.order`.
    public enum Zone: String, Sendable {
        case shapes, points
    }

    public var json: JSONValue
    public var zone: Zone

    public var id: String { json["id"]?.stringValue ?? "" }
    public var kind: Kind? { json["type"]?.stringValue.flatMap(Kind.init(rawValue:)) }
    public var source: String? { json["source"]?.stringValue }

    /// A layer from its MapLibre style-spec JSON (as written in Maputnik or the MapLibre docs).
    public init(json: JSONValue, zone: Zone? = nil) {
        self.json = json
        let type = json["type"]?.stringValue ?? ""
        self.zone = zone ?? (["symbol", "circle", "heatmap"].contains(type) ? .points : .shapes)
    }

    /// Same, from JSON text. Nil if the text isn't a JSON object with an id and a type.
    public init?(jsonText: String, zone: Zone? = nil) {
        guard let v = JSONValue.parse(jsonText), v["id"]?.stringValue != nil, v["type"]?.stringValue != nil else { return nil }
        self.init(json: v, zone: zone)
    }

    public init(id: String, kind: Kind, source: String?, sourceLayer: String? = nil, minzoom: Double? = nil, maxzoom: Double? = nil,
                filter: JSONValue? = nil, layout: [String: JSONValue] = [:], paint: [String: JSONValue] = [:], zone: Zone? = nil) {
        var o: [String: JSONValue] = ["id": .string(id), "type": .string(kind.rawValue)]
        if let source { o["source"] = .string(source) }
        if let sourceLayer { o["source-layer"] = .string(sourceLayer) }
        if let minzoom { o["minzoom"] = .num(minzoom) }
        if let maxzoom { o["maxzoom"] = .num(maxzoom) }
        if let filter { o["filter"] = filter }
        if !layout.isEmpty { o["layout"] = .object(layout) }
        if !paint.isEmpty { o["paint"] = .object(paint) }
        self.init(json: .object(o), zone: zone)
    }

    /// Same layer with `layout.visibility` set.
    public func visible(_ on: Bool) -> MapStyleLayer {
        var copy = self
        var layout = json["layout"]?.objectValue ?? [:]
        layout["visibility"] = on ? "visible" : "none"
        copy.json["layout"] = .object(layout)
        return copy
    }

    /// The same layer drawing from another source (used to repeat a layer for each downloaded state file).
    public func copy(id newID: String, source newSource: String) -> MapStyleLayer {
        var copy = self
        copy.json["id"] = .string(newID)
        copy.json["source"] = .string(newSource)
        return copy
    }
}

// MARK: - Icons, legend, features, cards

/// An icon for `icon-image`, drawn by the app from an SF Symbol (white symbol on a colored circle, or just the symbol).
public struct MapImage: Hashable, Sendable {
    public var name: String
    public var systemName: String
    /// "#RRGGBB" of the symbol.
    public var color: String
    /// "#RRGGBB" of a circle behind the symbol, or nil for none.
    public var background: String?
    /// Size in points (the whole icon).
    public var size: Double

    public init(name: String, systemName: String, color: String = "#FFFFFF", background: String? = nil, size: Double = 22) {
        self.name = name
        self.systemName = systemName
        self.color = color
        self.background = background
        self.size = size
    }
}

/// One line of a layer's legend.
public struct MapLegendItem: Hashable, Sendable, Identifiable {
    public enum Swatch: String, Hashable, Sendable { case line, dashed, fill, dot, icon }
    public var label: String
    public var color: String
    public var swatch: Swatch
    /// SF Symbol when `swatch == .icon`.
    public var systemName: String?
    public var id: String { label + color }

    public init(_ label: String, color: String, swatch: Swatch = .line, systemName: String? = nil) {
        self.label = label
        self.color = color
        self.swatch = swatch
        self.systemName = systemName
    }
}

/// A feature someone tapped, as the map engine reports it to the layer that drew it.
public struct MapFeature: Sendable {
    /// The feature's properties (GeoJSON `properties` or vector tile attributes).
    public var properties: [String: JSONValue]
    /// The feature id, if it has one.
    public var featureID: String?
    /// Where the finger was.
    public var tap: GeoPoint
    /// The feature's own location (a point's position, a shape's label point), when known.
    public var location: GeoPoint?
    /// The style layer it was found in.
    public var styleLayerID: String

    public init(properties: [String: JSONValue], featureID: String? = nil, tap: GeoPoint, location: GeoPoint? = nil, styleLayerID: String) {
        self.properties = properties
        self.featureID = featureID
        self.tap = tap
        self.location = location
        self.styleLayerID = styleLayerID
    }

    public func string(_ key: String) -> String? {
        switch properties[key] {
        case .string(let s)?: return s
        case .int(let i)?: return String(i)
        case .number(let n)?: return String(n)
        case .bool(let b)?: return b ? "yes" : "no"
        default: return nil
        }
    }

    public func double(_ key: String) -> Double? { properties[key]?.doubleValue }
    public func bool(_ key: String) -> Bool? { properties[key]?.boolValue }
}

/// The one card style for anything tapped on the map.
public struct MapDetailCard: Identifiable, Hashable, Sendable {
    public struct Row: Hashable, Sendable {
        public var label: String
        public var value: String
        public init(_ label: String, _ value: String) { self.label = label; self.value = value }
    }

    public struct Action: Hashable, Sendable, Identifiable {
        public enum Kind: Hashable, Sendable {
            /// Opens a web page.
            case openURL(URL)
            /// Reads the text aloud through the radio.
            case speak(String)
            /// Opens directions in Apple Maps.
            case directions(GeoPoint)
            /// App routes the map engine knows: "alert:<id>", "chaser:<id>", "scanners:<fips>".
            case route(String)
        }
        public var title: String
        public var systemImage: String
        public var kind: Kind
        public var id: String { title }
        public init(_ title: String, systemImage: String, _ kind: Kind) {
            self.title = title
            self.systemImage = systemImage
            self.kind = kind
        }
    }

    /// A picture from the web, downloaded only when the card shows it.
    public struct Picture: Hashable, Sendable {
        public var title: String
        public var url: URL
        /// When it was taken, if known (otherwise the server's date is used).
        public var taken: Date?
        public init(_ title: String, url: URL, taken: Date? = nil) { self.title = title; self.url = url; self.taken = taken }
    }

    public var id: String
    public var title: String
    public var subtitle: String?
    public var systemImage: String
    /// "#RRGGBB" for the icon.
    public var color: String
    public var rows: [Row]
    public var text: String?
    public var actions: [Action]
    /// Which layer made it (filled in by the engine).
    public var layerID: String
    public var pictures: [Picture]

    public init(id: String, title: String, subtitle: String? = nil, systemImage: String, color: String = "#8E8E93",
                rows: [Row] = [], text: String? = nil, actions: [Action] = [], layerID: String = "", pictures: [Picture] = []) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.color = color
        self.rows = rows
        self.text = text
        self.actions = actions
        self.layerID = layerID
        self.pictures = pictures
    }
}

// MARK: - Environment

/// What a layer may need to know to describe itself.
public struct MapEnvironment: Sendable {
    /// Satellite or aerial imagery is under the layers (draw lines lighter / with a dark casing).
    public var overImagery: Bool
    /// Night chasing: dark base map, dimmed imagery.
    public var night: Bool
    /// Big text while driving: draw labels and icons larger.
    public var glance: Bool
    /// Downloaded PMTiles files by module id.
    public var files: [String: [OfflineLayerFile]]
    /// The street map drawn is a dark style (Dark, Dark blue, or night).
    public var darkMap: Bool
    /// How borders look (spec 23).
    public var borders: BorderSettings
    /// How the NWS alert layers look (spec 23).
    public var alertLook: MapAlertLook

    public init(overImagery: Bool = true, night: Bool = false, glance: Bool = false, files: [String: [OfflineLayerFile]] = [:],
                darkMap: Bool = false, borders: BorderSettings = BorderSettings(), alertLook: MapAlertLook = MapAlertLook()) {
        self.overImagery = overImagery
        self.night = night
        self.glance = glance
        self.files = files
        self.darkMap = darkMap
        self.borders = borders
        self.alertLook = alertLook
    }

    /// A light street map is under the layers (no imagery, not a dark style).
    public var lightBackground: Bool { !overImagery && !darkMap && !night }

    /// The downloaded files for a module (one per state, usually).
    public func files(for module: String) -> [OfflineLayerFile] { files[module] ?? [] }

    /// Multiply text and icon sizes by this.
    public var scale: Double { glance ? 1.45 : 1 }

    /// A line color that reads on the current background: `onImagery` over imagery, else `onMap`.
    public func pick(onImagery: String, onMap: String) -> JSONValue { .string(overImagery ? onImagery : onMap) }
}

/// A downloaded map file the layer can draw from.
public struct OfflineLayerFile: Hashable, Sendable {
    public var module: String
    public var name: String
    public var url: URL
    /// "ND", or "CHASE" for the six-state file.
    public var region: String
    public var header: PMTilesHeader?

    public init(module: String, name: String, url: URL, region: String, header: PMTilesHeader? = nil) {
        self.module = module
        self.name = name
        self.url = url
        self.region = region
        self.header = header
    }

    /// A short lowercase key for source/layer ids ("nd").
    public var key: String { region.lowercased().filter { $0.isLetter || $0.isNumber } }
}

/// URL helpers.
public enum MapURLs {
    /// `pmtiles://file:///…/name.pmtiles` (MapLibre percent-decodes the path, so spaces are fine).
    public static func pmtiles(_ file: URL) -> String { "pmtiles://" + file.absoluteString }

    /// A file URL's text without a trailing slash.
    public static func trimmed(_ url: URL) -> String {
        var s = url.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

// MARK: - Helpers for per-state files

public enum MapLayerKit {
    /// One vector source per downloaded file of `module`: ids `<layerID>.<state>`.
    public static func perFileSources(layerID: String, files: [OfflineLayerFile], kind: MapSource.PMTilesKind = .vector,
                                      attribution: String? = nil) -> [MapSource] {
        files.map { .pmtiles("\(layerID).\($0.key)", file: $0.url, kind: kind, attribution: attribution) }
    }

    /// Repeats each template layer for each downloaded file (ids `<template id>.<state>`, source `<layerID>.<state>`).
    /// Write the template layers with any `source`; it is replaced.
    public static func perFileLayers(layerID: String, files: [OfflineLayerFile], templates: [MapStyleLayer]) -> [MapStyleLayer] {
        templates.flatMap { t in files.map { f in t.copy(id: "\(t.id).\(f.key)", source: "\(layerID).\(f.key)") } }
    }
}
