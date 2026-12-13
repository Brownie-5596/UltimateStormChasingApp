import Foundation
import ChaseKit
import StormRadioCore

/// One county from the bundled Census boundaries.
public struct CountyShape: Sendable {
    public var fips: String
    /// Census name, e.g. "Cass County".
    public var name: String
    /// Two-letter state.
    public var state: String
    public var shape: GeoShape
    public var minLat: Double, minLon: Double, maxLat: Double, maxLon: Double

    public func boxContains(_ p: GeoPoint) -> Bool { p.lat >= minLat && p.lat <= maxLat && p.lon >= minLon && p.lon <= maxLon }

    /// "Cass County, ND"
    public var displayName: String { "\(name), \(state)" }
}

/// County boundaries for all 50 states, DC and Puerto Rico, from the bundled `counties.json` (built by
/// tools/borders/make_borders.py; a GeoJSON FeatureCollection with fips/name/state properties also works). Answers
/// "which county is this point in" with no signal (the old map asked the NWS every time).
public final class CountyIndex: @unchecked Sendable {
    public static let shared = CountyIndex(url: MapResources.countiesURL)

    private let url: URL?
    private let lock = NSLock()
    private var loaded: [CountyShape]?
    private var grid: [Int: [Int]] = [:]
    private static let cell = 0.5

    public init(url: URL?) { self.url = url }

    /// Builds an index from GeoJSON data directly (tests).
    public init(data: Data) {
        url = nil
        let list = Self.parse(data)
        loaded = list
        grid = Self.buildGrid(list)
    }

    /// All counties (parsed on first use; call from a background task at launch to warm up).
    public var counties: [CountyShape] {
        lock.lock(); defer { lock.unlock() }
        if let loaded { return loaded }
        let list = url.flatMap { try? Data(contentsOf: $0) }.map(Self.parse) ?? []
        loaded = list
        grid = Self.buildGrid(list)
        return list
    }

    public func county(at p: GeoPoint) -> CountyShape? {
        let all = counties
        lock.lock()
        let candidates = grid[Self.key(p.lat, p.lon)] ?? []
        lock.unlock()
        return candidates.lazy.map { all[$0] }.first { $0.boxContains(p) && Geo.contains($0.shape, p) }
    }

    public func county(fips: String) -> CountyShape? { counties.first { $0.fips == fips } }

    /// Label points (one per county) for the map.
    public func labelGeoJSON() -> JSONValue {
        var b = GeoJSONBuilder()
        for c in counties {
            guard let p = Geo.centroid(GeoShape(polygons: [c.shape.polygons.max { $0.outer.count < $1.outer.count } ?? GeoPolygon(outer: [])])) else { continue }
            b.point(p, id: c.fips, properties: ["fips": .string(c.fips), "name": .string(CountyDirectory.shortName(c.name)), "state": .string(c.state)])
        }
        return b.value
    }

    static func key(_ lat: Double, _ lon: Double) -> Int {
        Int(floor(lat / cell)) * 10_000 + Int(floor(lon / cell))
    }

    static func buildGrid(_ list: [CountyShape]) -> [Int: [Int]] {
        var g: [Int: [Int]] = [:]
        for (i, c) in list.enumerated() {
            var lat = floor(c.minLat / cell) * cell
            while lat <= c.maxLat {
                var lon = floor(c.minLon / cell) * cell
                while lon <= c.maxLon {
                    g[key(lat + cell / 2, lon + cell / 2), default: []].append(i)
                    lon += cell
                }
                lat += cell
            }
        }
        return g
    }

    /// The compact format: {"format": "us-counties", "scale": 10000, "counties": [{"fips", "name", "state",
    /// "polygons": [[outer ring, holes…], …]}]}, each ring the first point then changes from the point before, as
    /// integers (degrees × scale, longitude first).
    static func parseCompact(_ data: Data) -> [CountyShape]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["format"] as? String == "us-counties", let list = obj["counties"] as? [[String: Any]] else { return nil }
        let scale = (obj["scale"] as? NSNumber)?.doubleValue ?? 10_000
        func ring(_ any: Any) -> [GeoPoint] {
            guard let flat = any as? [NSNumber], flat.count >= 8 else { return [] }
            var pts: [GeoPoint] = []
            pts.reserveCapacity(flat.count / 2)
            var x = 0, y = 0
            for i in stride(from: 0, to: flat.count - 1, by: 2) {
                x += flat[i].intValue; y += flat[i + 1].intValue
                pts.append(GeoPoint(lat: Double(y) / scale, lon: Double(x) / scale))
            }
            return pts
        }
        return list.compactMap { c in
            guard let fips = c["fips"] as? String, let name = c["name"] as? String, let state = c["state"] as? String,
                  let polys = c["polygons"] as? [[Any]] else { return nil }
            let polygons: [GeoPolygon] = polys.compactMap { rings in
                guard let first = rings.first else { return nil }
                let outer = ring(first)
                guard !outer.isEmpty else { return nil }
                return GeoPolygon(outer: outer, holes: rings.dropFirst().map(ring).filter { !$0.isEmpty })
            }
            let shape = GeoShape(polygons: polygons)
            guard !polygons.isEmpty, let b = Geo.bounds(shape.allPoints) else { return nil }
            return CountyShape(fips: fips, name: name, state: state, shape: shape,
                               minLat: b.minLat, minLon: b.minLon, maxLat: b.maxLat, maxLon: b.maxLon)
        }
    }

    private struct FeatureCollection: Decodable {
        struct Feature: Decodable {
            struct Props: Decodable { var fips: String; var name: String; var state: String }
            var properties: Props
            var geometry: GeoJSONGeometry
        }
        var features: [Feature]
    }

    static func parse(_ data: Data) -> [CountyShape] {
        if let compact = parseCompact(data) { return compact }
        guard let fc = try? JSONDecoder().decode(FeatureCollection.self, from: data) else { return [] }
        return fc.features.compactMap { f in
            guard let shape = f.geometry.shape, let b = Geo.bounds(shape.allPoints) else { return nil }
            return CountyShape(fips: f.properties.fips, name: f.properties.name, state: f.properties.state, shape: shape,
                               minLat: b.minLat, minLon: b.minLon, maxLat: b.maxLat, maxLon: b.maxLon)
        }
    }
}

/// County lines for every state (spec 23; the sample layer of spec 01): lines from the bundled border tiles drawn
/// with the County lines look from Layers › Borders, county names when zoomed in, a detail card when you tap inside
/// a county, and an ahead-of-me alert when a county line is coming up.
public final class CountyLinesLayer: MapLayerModule {
    public let index: CountyIndex
    public init(index: CountyIndex = .shared) { self.index = index }

    /// Taps find the county you tapped inside from this zoom on (zoomed out, a tap is too rough to mean one county).
    public static let tapMinZoom = 5.0

    public var info: MapLayerInfo { MapEngineInfo.layer(MapEngineInfo.counties) }
    public var presets: Set<String> { [MapPreset.winterID] }

    public func sources(in env: MapEnvironment) -> [MapSource] { BorderTiles.sources(layerID: info.id) }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let c = env.borders.counties.colors(in: env)
        let labelMin = max(8, env.borders.countyMinZoom)
        return BorderTiles.lineLayers(.counties, env: env) + [
            MapStyleLayer(id: "map.counties.label", kind: .symbol, source: info.id, sourceLayer: "county_labels", minzoom: labelMin,
                          layout: ["text-field": ["get", "name"], "text-font": MapFonts.italic, "text-size": .num(11 * env.scale),
                                   "text-transform": "uppercase", "text-letter-spacing": 0.1],
                          paint: ["text-color": .string(c.line), "text-opacity": 0.85,
                                  "text-halo-color": .string(c.casing), "text-halo-width": 1]),
        ]
    }

    public func card(for feature: MapFeature) -> MapDetailCard? {
        guard let fips = feature.string("fips") ?? feature.featureID, let c = index.county(fips: fips) ?? index.county(at: feature.tap) else { return nil }
        return Self.card(for: c)
    }

    /// The county you tapped inside (there's no fill to tap: the lines come from tiles, the outlines from the index).
    public func cards(at point: GeoPoint, zoom: Double) -> [MapDetailCard] {
        guard zoom >= Self.tapMinZoom, let c = index.county(at: point) else { return [] }
        return [Self.card(for: c)]
    }

    public static func card(for c: CountyShape) -> MapDetailCard {
        var rows: [MapDetailCard.Row] = [.init("State", c.state), .init("FIPS", c.fips)]
        if let d = CountyDirectory.county(fips: c.fips), !d.offices.isEmpty {
            rows.append(.init("N W S office", d.offices.joined(separator: ", ")))
        }
        rows.append(.init("Area", "\(Int(Geo.areaSquareMiles(c.shape).rounded())) sq mi"))
        return MapDetailCard(id: "county:\(c.fips)", title: c.displayName, systemImage: "square.dashed", color: MapColors.gray,
                             rows: rows, actions: [.init("Scanners here", systemImage: "antenna.radiowaves.left.and.right", .route("scanners:\(c.fips)"))],
                             layerID: MapEngineInfo.counties)
    }

    /// "Entering Clay County in 1 mile" when the line straight ahead leaves the county you're in.
    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] {
        guard let here = index.county(at: ahead.position) else { return [] }
        let rings = here.shape.polygons.flatMap { [$0.outer] + $0.holes }
        guard let hit = AheadOfMe.firstCrossing(rings, ctx: ahead, closeRings: true) else { return [] }
        let beyond = Geo.destination(from: ahead.position, bearingDegrees: ahead.heading, miles: hit.miles + 0.05)
        guard let next = index.county(at: beyond), next.fips != here.fips else { return [] }
        let stateWords = next.state == here.state ? "" : ", \(StateNames.spoken(next.state))"
        return [DrivingAlert(id: "map.counties.\(next.fips)", title: "Entering \(next.name) · \(AheadOfMe.shortDistance(hit.miles))",
                             spoken: "Entering \(next.name)\(stateWords) \(AheadOfMe.spokenDistance(hit.miles))",
                             miles: hit.miles, systemImage: "square.dashed", color: MapColors.gray, priority: 1,
                             // The radio already announces new counties; this one is shown, not spoken.
                             speak: false)]
    }
}

/// State names for speech ("North Dakota", not "N D").
public enum StateNames {
    static let names: [String: String] = [
        "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California", "CO": "Colorado",
        "CT": "Connecticut", "DE": "Delaware", "DC": "the District of Columbia", "FL": "Florida", "GA": "Georgia",
        "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois", "IN": "Indiana", "IA": "Iowa", "KS": "Kansas", "KY": "Kentucky",
        "LA": "Louisiana", "ME": "Maine", "MD": "Maryland", "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota",
        "MS": "Mississippi", "MO": "Missouri", "MT": "Montana", "NE": "Nebraska", "NV": "Nevada", "NH": "New Hampshire",
        "NJ": "New Jersey", "NM": "New Mexico", "NY": "New York", "NC": "North Carolina", "ND": "North Dakota",
        "OH": "Ohio", "OK": "Oklahoma", "OR": "Oregon", "PA": "Pennsylvania", "PR": "Puerto Rico", "RI": "Rhode Island",
        "SC": "South Carolina", "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont",
        "VA": "Virginia", "WA": "Washington", "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming",
    ]

    public static func spoken(_ abbreviation: String) -> String {
        names[abbreviation.uppercased()] ?? abbreviation.map(String.init).joined(separator: " ")
    }
}

/// Draws the test PMTiles file from the `layers-test` release (vector layer "counties"), to prove that a file
/// downloaded by the download manager loads in the map.
public struct DownloadTestLayer: MapLayerModule {
    public static let package = LayerPackage.test.id
    public init() {}

    public var info: MapLayerInfo { MapEngineInfo.layer(MapEngineInfo.downloadTest) }
    public var legend: [MapLegendItem] { [MapLegendItem("County line from the downloaded test file", color: MapColors.purple, swatch: .line)] }

    public func sources(in env: MapEnvironment) -> [MapSource] {
        MapLayerKit.perFileSources(layerID: info.id, files: env.files(for: Self.package),
                                   attribution: "Test file: U.S. Census Bureau county boundaries")
    }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let templates = [
            MapStyleLayer(id: "map.download-test.fill", kind: .fill, source: nil, sourceLayer: "counties",
                          paint: ["fill-color": .string(MapColors.purple), "fill-opacity": 0.06]),
            MapStyleLayer(id: "map.download-test.line", kind: .line, source: nil, sourceLayer: "counties",
                          paint: ["line-color": .string(MapColors.purple), "line-width": .num(2 * env.scale)]),
        ]
        return MapLayerKit.perFileLayers(layerID: info.id, files: env.files(for: Self.package), templates: templates)
    }

    public func card(for feature: MapFeature) -> MapDetailCard? {
        let name = feature.string("name") ?? "County"
        return MapDetailCard(id: "test:\(feature.string("fips") ?? name)", title: "\(name), \(feature.string("state") ?? "")",
                             subtitle: "From the downloaded test file", systemImage: "checkmark.seal", color: MapColors.purple,
                             rows: [.init("FIPS", feature.string("fips") ?? "?")], layerID: MapEngineInfo.downloadTest)
    }
}
