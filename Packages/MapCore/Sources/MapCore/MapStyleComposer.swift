import Foundation
import ChaseKit

/// Everything that decides how the map's style is built (except which layers are on).
public struct MapStyleOptions: Hashable, Sendable {
    public var baseMode: BaseMode
    public var baseStyle: BaseMapStyle
    public var night: Bool
    public var imagery: ImagerySource
    /// The imagery source's API key, if it needs one.
    public var imageryKey: String?
    public var imageryOpacity: Double
    public var sharperImagery: Bool
    /// Hillshade on, from this source (nil = off).
    public var hillshade: HillshadeSource?
    /// Downloaded terrain files: drawn instead of the online hillshade source.
    public var terrainFiles: [OfflineLayerFile]
    /// The downloaded base map file to draw instead of online tiles.
    public var basemapFile: OfflineLayerFile?
    public var glyphs: String
    public var sprite: String

    public init(baseMode: BaseMode = .hybrid, baseStyle: BaseMapStyle = .liberty, night: Bool = false,
                imagery: ImagerySource = ImageryCatalog.usgs, imageryKey: String? = nil, imageryOpacity: Double = 1,
                sharperImagery: Bool = true, hillshade: HillshadeSource? = nil, terrainFiles: [OfflineLayerFile] = [],
                basemapFile: OfflineLayerFile? = nil, glyphs: String = MapResources.glyphsTemplate, sprite: String = MapResources.sprite) {
        self.baseMode = baseMode
        self.baseStyle = baseStyle
        self.night = night
        self.imagery = imagery
        self.imageryKey = imageryKey
        self.imageryOpacity = imageryOpacity
        self.sharperImagery = sharperImagery
        self.hillshade = hillshade
        self.terrainFiles = terrainFiles
        self.basemapFile = basemapFile
        self.glyphs = glyphs
        self.sprite = sprite
    }

    /// The base map style actually drawn.
    public var resolvedStyle: BaseMapStyle { BaseMapStyle.resolved(chosen: baseStyle, mode: baseMode, night: night) }
}

/// A layer module and whether it's on.
public struct ComposerLayer {
    public var module: any MapLayerModule
    public var visible: Bool

    public init(_ module: any MapLayerModule, visible: Bool) {
        self.module = module
        self.visible = visible
    }
}

/// The finished style plus what the app needs to work with it.
public struct ComposedStyle: Sendable {
    public var style: JSONValue
    /// Map layer id → its style layer ids (for show/hide and tap lookups).
    public var styleLayers: [String: [String]]
    /// GeoJSON sources the app feeds at run time.
    public var liveSources: [String]
    /// Style layer ids of the imagery (opacity slider).
    public var imageryLayers: [String]
    /// Icons used by the layers.
    public var images: [MapImage]
    /// Things that were skipped (bad ids, missing sources). Shown in Settings › Map.
    public var problems: [String]
    /// Map layer id → the base map style layers it replaces (hidden while that layer is on, shown while it's off).
    public var baseHiddenBy: [String: [String]] = [:]

    /// The style as JSON text for MapLibre.
    public var json: String { style.compactJSON }
}

/// Builds the MapLibre style: background, imagery, base map, hillshade, then every layer module's layers in a fixed
/// stacking order (module shapes under the base map's labels, module points on top; weather above everything else
/// in each zone).
public enum MapStyleComposer {
    public static let imageryLayerID = "imagery"
    public static let sharperImageryLayerID = "imagery-sharper"

    static func groupRank(_ g: MapLayerGroup) -> Int {
        switch g {
        case .roads: return 0
        case .hazards: return 1
        case .places: return 2
        case .tools: return 3
        case .weather: return 4
        }
    }

    public static func compose(options o: MapStyleOptions, layers: [ComposerLayer], env: MapEnvironment,
                               baseStyle: JSONValue? = nil) -> ComposedStyle {
        var sources: [String: JSONValue] = [:]
        var problems: [String] = []
        var background: [JSONValue] = []
        var imagery: [JSONValue] = []
        var hill: [JSONValue] = []

        // Base map.
        let base = BaseMap.parts(style: baseStyle ?? MapResources.styleJSON(o.resolvedStyle) ?? .object([:]),
                                 mode: o.baseMode, offlineFile: o.basemapFile?.url)
        for (k, v) in base.sources { sources[k] = v }
        background = base.background
        if background.isEmpty {
            background = [["id": "background", "type": "background",
                           "paint": ["background-color": .string(o.night ? "#000000" : (o.baseMode == .map ? "#F2F2F2" : "#1C1C1E"))]]]
        }

        // Imagery.
        var imageryIDs: [String] = []
        if o.baseMode.showsImagery {
            var paint: [String: JSONValue] = ["raster-opacity": .num(o.imageryOpacity)]
            if o.night {
                paint["raster-brightness-max"] = 0.55
                paint["raster-saturation"] = -0.25
            }
            let src = o.imagery.source(id: imageryLayerID, key: o.imageryKey)
            sources[src.id] = src.spec
            imagery.append(["id": .string(imageryLayerID), "type": "raster", "source": .string(src.id), "paint": .object(paint)])
            imageryIDs.append(imageryLayerID)
            if o.sharperImagery, let sharp = o.imagery.sharper {
                sources[sharperImageryLayerID] = MapSource.raster(sharperImageryLayerID, tiles: sharp.tiles, tileSize: sharp.tileSize,
                                                                  minzoom: sharp.minzoom, maxzoom: sharp.maxzoom,
                                                                  attribution: sharp.attribution).spec
                imagery.append(["id": .string(sharperImageryLayerID), "type": "raster", "source": .string(sharperImageryLayerID),
                                "minzoom": .int(sharp.minzoom), "paint": .object(paint)])
                imageryIDs.append(sharperImageryLayerID)
            }
        }

        // Hillshade: downloaded terrain files, else the online source.
        if let h = o.hillshade {
            let paint: [String: JSONValue] = [
                "hillshade-exaggeration": .num(o.baseMode.showsImagery ? 0.25 : 0.45),
                "hillshade-shadow-color": .string(o.night ? "#000000" : "#3B3B3B"),
                "hillshade-highlight-color": .string(o.night ? "#333333" : "#FFFFFF"),
                "hillshade-illumination-anchor": "map",
            ]
            let usable = o.terrainFiles.filter { $0.header?.mapLibreCanRead ?? true }
            if usable.isEmpty {
                let src = h.mapSource(id: "hillshade")
                sources[src.id] = src.spec
                hill.append(["id": "hillshade", "type": "hillshade", "source": "hillshade", "paint": .object(paint)])
            } else {
                for f in usable {
                    let id = "hillshade.\(f.key)"
                    sources[id] = MapSource.pmtiles(id, file: f.url, kind: .rasterDEM, attribution: h.attribution,
                                                    tileSize: f.header?.tileType == .png ? 256 : 512, encoding: "terrarium").spec
                    hill.append(["id": .string(id), "type": "hillshade", "source": .string(id), "paint": .object(paint)])
                }
            }
        }

        // Modules.
        var shapes: [(Int, Int, Int, JSONValue)] = []
        var points: [(Int, Int, Int, JSONValue)] = []
        var byModule: [String: [String]] = [:]
        var live: [String] = []
        var images: [MapImage] = []
        var usedIDs = Set(background.compactMap { $0["id"]?.stringValue })
        usedIDs.formUnion(imagery.compactMap { $0["id"]?.stringValue })
        usedIDs.formUnion(hill.compactMap { $0["id"]?.stringValue })
        usedIDs.formUnion((base.shapes + base.labels).compactMap { $0["id"]?.stringValue })
        var seq = 0
        var seenModules = Set<String>()
        var baseHiddenBy: [String: [String]] = [:]
        var hiddenBase = Set<String>()
        let baseIDs = Set((base.shapes + base.labels).compactMap { $0["id"]?.stringValue })
        for entry in layers {
            let m = entry.module
            let lid = m.info.id
            guard !seenModules.contains(lid) else { problems.append("Map layer \(lid) is registered twice."); continue }
            seenModules.insert(lid)
            for s in m.sources(in: env) {
                guard s.id.hasPrefix(lid) else { problems.append("Source \(s.id) of \(lid) must start with \(lid)."); continue }
                guard sources[s.id] == nil else { problems.append("Source \(s.id) is used twice."); continue }
                sources[s.id] = s.spec
                if s.isLiveGeoJSON { live.append(s.id) }
            }
            images.append(contentsOf: m.images)
            let replaced = m.replacesBase.sorted { $0.rawValue < $1.rawValue }.flatMap { base.kinds[$0] ?? [] }.filter { baseIDs.contains($0) }
            if !replaced.isEmpty {
                baseHiddenBy[lid] = replaced
                if entry.visible { hiddenBase.formUnion(replaced) }
            }
            let rank = groupRank(m.info.group)
            for layer in m.styleLayers(in: env) {
                let id = layer.id
                guard !id.isEmpty, layer.kind != nil else { problems.append("A style layer of \(lid) has no id or an unknown type."); continue }
                guard id.hasPrefix(lid) else { problems.append("Style layer \(id) of \(lid) must start with \(lid)."); continue }
                guard !usedIDs.contains(id) else { problems.append("Style layer \(id) is used twice."); continue }
                if let src = layer.source, sources[src] == nil {
                    problems.append("Style layer \(id) uses source \(src), which doesn't exist.")
                    continue
                }
                usedIDs.insert(id)
                byModule[lid, default: []].append(id)
                let json = layer.visible(entry.visible).json
                seq += 1
                if layer.zone == .shapes { shapes.append((rank, m.info.order, seq, json)) } else { points.append((rank, m.info.order, seq, json)) }
            }
        }
        let order: ((Int, Int, Int, JSONValue), (Int, Int, Int, JSONValue)) -> Bool = { a, b in (a.0, a.1, a.2) < (b.0, b.1, b.2) }
        // The base map's own lines that a switched-on layer replaces start hidden (the map shows and hides them live).
        let hide: (JSONValue) -> JSONValue = { layer in
            guard let id = layer["id"]?.stringValue, hiddenBase.contains(id) else { return layer }
            var copy = layer
            var layout = layer["layout"]?.objectValue ?? [:]
            layout["visibility"] = "none"
            copy["layout"] = .object(layout)
            return copy
        }
        let all: [JSONValue] = background + imagery + base.shapes.map(hide) + hill + shapes.sorted(by: order).map(\.3)
            + base.labels.map(hide) + points.sorted(by: order).map(\.3)

        let style: JSONValue = [
            "version": 8,
            "name": "Ultimate Chase",
            "glyphs": .string(o.glyphs),
            "sprite": .string(o.sprite),
            "sources": .object(sources),
            "layers": .array(all),
        ]
        var uniqueImages: [MapImage] = []
        for i in images where !uniqueImages.contains(where: { $0.name == i.name }) { uniqueImages.append(i) }
        return ComposedStyle(style: style, styleLayers: byModule, liveSources: live, imageryLayers: imageryIDs,
                             images: uniqueImages, problems: problems, baseHiddenBy: baseHiddenBy)
    }
}
