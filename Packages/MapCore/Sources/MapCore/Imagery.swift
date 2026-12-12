import Foundation
import ChaseKit

/// A satellite / aerial imagery source for the imagery switcher. Adding one is a few lines in `ImageryCatalog.all`.
public struct ImagerySource: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// One line for the switcher ("Free, sharp to street level in town").
    public var detail: String
    /// Tile URL templates. `{key}` is replaced by the API key from Settings.
    public var tiles: [String]
    public var tileSize: Int
    public var minzoom: Int
    /// Highest zoom with real tiles (MapLibre zooms in further by stretching).
    public var maxzoom: Int
    public var attribution: String
    /// Keychain account of the API key this source needs (nil = no key). Hidden until a key is saved.
    public var keyAccount: String?
    /// The provider allows saving its tiles for offline use (offline packs). Esri does not.
    public var offlineAllowed: Bool
    /// A sharper source drawn on top from `sharper.minzoom` up (USGS → NAIP from zoom 17).
    public var sharper: SharperImagery?

    public init(id: String, name: String, detail: String, tiles: [String], tileSize: Int = 256, minzoom: Int = 0, maxzoom: Int,
                attribution: String, keyAccount: String? = nil, offlineAllowed: Bool, sharper: SharperImagery? = nil) {
        self.id = id
        self.name = name
        self.detail = detail
        self.tiles = tiles
        self.tileSize = tileSize
        self.minzoom = minzoom
        self.maxzoom = maxzoom
        self.attribution = attribution
        self.keyAccount = keyAccount
        self.offlineAllowed = offlineAllowed
        self.sharper = sharper
    }

    public var needsKey: Bool { keyAccount != nil }

    /// Tile URLs with the key filled in.
    public func tileURLs(key: String?) -> [String] {
        let k = (key ?? "").addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
        return tiles.map { $0.replacingOccurrences(of: "{key}", with: k) }
    }

    /// The MapLibre source.
    public func source(id sourceID: String, key: String?) -> MapSource {
        .raster(sourceID, tiles: tileURLs(key: key), tileSize: tileSize, minzoom: minzoom, maxzoom: maxzoom, attribution: attribution)
    }
}

/// A second, sharper imagery source used when zoomed in close.
public struct SharperImagery: Hashable, Sendable {
    public var name: String
    public var tiles: [String]
    public var tileSize: Int
    /// The map zoom where the sharper source takes over.
    public var minzoom: Int
    public var maxzoom: Int
    public var attribution: String
}

public enum ImageryCatalog {
    public static let usgsID = "usgs-imagery"
    public static let esriID = "esri-world-imagery"
    public static let esriKeyAccount = "map.key.esri"

    /// USGS The National Map "Imagery Only": cached tiles to zoom 16, public domain, no key.
    /// From zoom 17 the USGS NAIP image service draws on top (0.3–0.6 m pixels; slow the first time). Not from 16:
    /// at 16 the cached USGS tiles are already as sharp as NAIP looks, and every NAIP picture is drawn on request,
    /// so starting a level later means far fewer slow requests (spec 20). The app also asks for them only once the
    /// map stops moving; the stretched zoom 16 tiles stay underneath while they load.
    public static let usgs = ImagerySource(
        id: usgsID, name: "USGS Imagery",
        detail: "Free aerial photos (NAIP). Sharper NAIP photos load on top when zoomed in close.",
        tiles: ["https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}"],
        tileSize: 256, maxzoom: 16,
        attribution: "USGS The National Map: Orthoimagery",
        offlineAllowed: true,
        sharper: SharperImagery(
            name: "USGS NAIP",
            tiles: ["https://imagery.nationalmap.gov/arcgis/rest/services/USGSNAIPImagery/ImageServer/exportImage?bbox={bbox-epsg-3857}&bboxSR=3857&imageSR=3857&size=512,512&format=jpg&f=image"],
            tileSize: 512, minzoom: 17, maxzoom: 19,
            attribution: "USGS NAIP Imagery"))

    /// Esri World Imagery through an ArcGIS Location Platform key (free tier: 2 million tiles a month).
    /// Esri's terms don't allow saving it for offline use, so it is online only (the normal map cache still helps).
    public static let esri = ImagerySource(
        id: esriID, name: "Esri World Imagery",
        detail: "Very sharp in many places. Online only. Uses your free ArcGIS key.",
        tiles: ["https://ibasemaps-api.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}?token={key}"],
        tileSize: 256, maxzoom: 19,
        attribution: "Powered by Esri · Source: Esri, Vantor, Earthstar Geographics, and the GIS User Community",
        keyAccount: esriKeyAccount,
        offlineAllowed: false)

    /// USGS Topo: topographic maps (contours, section lines), public domain.
    public static let usgsTopo = ImagerySource(
        id: "usgs-topo", name: "USGS Topo",
        detail: "Free topographic map: contours, section lines, small roads.",
        tiles: ["https://basemap.nationalmap.gov/arcgis/rest/services/USGSTopo/MapServer/tile/{z}/{y}/{x}"],
        tileSize: 256, maxzoom: 16,
        attribution: "USGS The National Map",
        offlineAllowed: true)

    /// Every imagery source, in switcher order. To add one with a key (MapTiler, Mapbox…), add an entry with a
    /// `keyAccount` like "map.key.maptiler"; Settings › Map shows a key field for every keyed source.
    public static let all: [ImagerySource] = [
        usgs,
        esri,
        usgsTopo,
        // MapTiler satellite (free plan: personal use, 100,000 requests a month). Uncomment to offer it:
        // ImagerySource(id: "maptiler-satellite", name: "MapTiler Satellite", detail: "Needs a MapTiler key.",
        //               tiles: ["https://api.maptiler.com/tiles/satellite-v2/{z}/{x}/{y}.jpg?key={key}"], tileSize: 512,
        //               maxzoom: 20, attribution: "© MapTiler © OpenStreetMap contributors",
        //               keyAccount: "map.key.maptiler", offlineAllowed: false),
        // Mapbox satellite (750,000 tiles a month free). Uncomment to offer it:
        // ImagerySource(id: "mapbox-satellite", name: "Mapbox Satellite", detail: "Needs a Mapbox token.",
        //               tiles: ["https://api.mapbox.com/v4/mapbox.satellite/{z}/{x}/{y}@2x.jpg90?access_token={key}"],
        //               tileSize: 512, maxzoom: 19, attribution: "© Mapbox © Maxar",
        //               keyAccount: "map.key.mapbox", offlineAllowed: false),
    ]

    public static func source(id: String) -> ImagerySource? { all.first { $0.id == id } }

    /// Sources that can be shown: keyless ones, and keyed ones whose key has been entered.
    public static func available(hasKey: (String) -> Bool) -> [ImagerySource] {
        all.filter { s in s.keyAccount.map(hasKey) ?? true }
    }

    /// Every distinct key a source can use (for the Settings page).
    public static var keyAccounts: [(account: String, sourceName: String)] {
        all.compactMap { s in s.keyAccount.map { ($0, s.name) } }
    }

    /// The source to draw: the chosen one if it can be shown, else USGS.
    public static func resolve(id: String, hasKey: (String) -> Bool) -> ImagerySource {
        if let s = source(id: id), s.keyAccount.map(hasKey) ?? true { return s }
        return usgs
    }
}

/// Elevation data for hillshade (MapLibre `raster-dem`, Terrarium encoding).
public struct HillshadeSource: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var tiles: [String]
    public var tileSize: Int
    public var maxzoom: Int
    public var attribution: String

    public static let awsTerrain = HillshadeSource(
        id: "aws-terrain", name: "AWS Terrain Tiles",
        tiles: ["https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"],
        tileSize: 256, maxzoom: 15,
        attribution: "Terrain: Mapzen / Tilezen, USGS 3DEP")

    /// Newer and sharper (USGS 3DEP in the US), WebP tiles.
    public static let mapterhorn = HillshadeSource(
        id: "mapterhorn", name: "Mapterhorn",
        tiles: ["https://tiles.mapterhorn.com/{z}/{x}/{y}.webp"],
        tileSize: 512, maxzoom: 12,
        attribution: "Terrain: Mapterhorn (USGS 3DEP)")

    public static let all: [HillshadeSource] = [awsTerrain, mapterhorn]

    public static func source(id: String) -> HillshadeSource { all.first { $0.id == id } ?? awsTerrain }

    public func mapSource(id sourceID: String) -> MapSource {
        MapSource(id: sourceID, spec: [
            "type": "raster-dem", "tiles": .array(tiles.map { .string($0) }), "tileSize": .int(tileSize),
            "maxzoom": .int(maxzoom), "encoding": "terrarium", "attribution": .string(attribution),
        ])
    }
}
