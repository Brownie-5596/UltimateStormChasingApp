import Foundation
import ChaseKit

/// A state (or the six-state region) map files are made for.
public struct ChaseRegion: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String

    public init(_ id: String, _ name: String) {
        self.id = id
        self.name = name
    }

    /// The states the data factory builds, in download-manager order. Add a state here and in the pipelines.
    public static let states: [ChaseRegion] = [
        ChaseRegion("ND", "North Dakota"), ChaseRegion("SD", "South Dakota"), ChaseRegion("NE", "Nebraska"),
        ChaseRegion("MN", "Minnesota"), ChaseRegion("IA", "Iowa"), ChaseRegion("KS", "Kansas"),
    ]

    /// Region code of a file that covers all six states (used by the base map, which can draw only one file).
    public static let allSixCode = "CHASE"

    public static func name(_ code: String) -> String {
        if code.uppercased() == allSixCode { return "All six states" }
        return states.first { $0.id == code.uppercased() }?.name ?? code
    }
}

/// `manifest.json` of a `layers-<package>` GitHub release, written by the data factory (spec 03).
///
/// ```json
/// {"format": "ultimate-chase-layers", "version": 1, "package": "roads", "title": "Roads",
///  "built": "2026-12-01T06:00:00Z", "dataVersion": "2026-12-01", "preferCombined": false,
///  "files": [{"name": "roads-nd.pmtiles", "region": "ND", "states": ["ND"], "title": "North Dakota roads",
///             "bytes": 48213990, "sha256": "…", "kind": "vector", "minzoom": 5, "maxzoom": 14,
///             "bounds": [-104.05, 45.93, -96.55, 49.0]}]}
/// ```
public struct LayerManifest: Codable, Hashable, Sendable {
    public static let formatName = "ultimate-chase-layers"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var package: String
    public var title: String
    public var built: Date?
    /// Data version shown as "update available" when it changes (e.g. the build date).
    public var dataVersion: String?
    /// The map can draw only one of these files at a time (the base map): prefer one file covering all picked states.
    public var preferCombined: Bool?
    public var files: [LayerFileEntry]

    public init(package: String, title: String, built: Date? = nil, dataVersion: String? = nil, preferCombined: Bool? = nil,
                files: [LayerFileEntry]) {
        self.format = Self.formatName
        self.version = Self.currentVersion
        self.package = package
        self.title = title
        self.built = built
        self.dataVersion = dataVersion
        self.preferCombined = preferCombined
        self.files = files
    }

    public enum ReadError: Error, Equatable, LocalizedError {
        case notAManifest, newerVersion(Int), notJSON(String)
        public var errorDescription: String? {
            switch self {
            case .notAManifest: return "That isn't a map-file list."
            case .newerVersion: return "These map files need a newer version of the app. Update the app."
            case .notJSON(let why): return "The map-file list couldn't be read: \(why)"
            }
        }
    }

    /// Reads a manifest (unknown fields are ignored; a newer format version is refused).
    public static func decode(_ data: Data) throws -> LayerManifest {
        let m: LayerManifest
        do {
            m = try JSONDecoder.chaseKit.decode(LayerManifest.self, from: data)
        } catch {
            throw ReadError.notJSON(String(describing: error))
        }
        guard m.format == formatName else { throw ReadError.notAManifest }
        guard m.version <= currentVersion else { throw ReadError.newerVersion(m.version) }
        return m
    }
}

/// One downloadable file in a manifest.
public struct LayerFileEntry: Codable, Hashable, Sendable, Identifiable {
    /// File name in the release (and on the device): `<package>-<region>.pmtiles`, e.g. `roads-nd.pmtiles`.
    public var name: String
    /// "ND", or "CHASE" for the six-state file.
    public var region: String
    /// The states it covers (defaults to the region).
    public var states: [String]?
    public var title: String?
    public var bytes: Int64
    public var sha256: String?
    /// "vector", "raster" or "raster-dem".
    public var kind: String?
    public var minzoom: Int?
    public var maxzoom: Int?
    /// [west, south, east, north]
    public var bounds: [Double]?
    /// Per-file version; falls back to the manifest's dataVersion.
    public var version: String?

    public var id: String { name }

    public init(name: String, region: String, states: [String]? = nil, title: String? = nil, bytes: Int64, sha256: String? = nil,
                kind: String? = "vector", minzoom: Int? = nil, maxzoom: Int? = nil, bounds: [Double]? = nil, version: String? = nil) {
        self.name = name
        self.region = region
        self.states = states
        self.title = title
        self.bytes = bytes
        self.sha256 = sha256
        self.kind = kind
        self.minzoom = minzoom
        self.maxzoom = maxzoom
        self.bounds = bounds
        self.version = version
    }

    public var coveredStates: Set<String> {
        if let states, !states.isEmpty { return Set(states.map { $0.uppercased() }) }
        if region.uppercased() == ChaseRegion.allSixCode { return Set(ChaseRegion.states.map(\.id)) }
        return [region.uppercased()]
    }

    /// The version string stored with the downloaded file, compared for "update available".
    public func versionTag(manifest: LayerManifest) -> String {
        version ?? sha256 ?? manifest.dataVersion ?? manifest.built.map(ISO8601.string) ?? "\(bytes)"
    }
}

/// Where map files are published: GitHub release `layers-<package>` of this (public) repository.
public enum LayerReleases {
    public static let repository = "Brownie-5596/UltimateStormChasingApp"

    public static func tag(_ package: String) -> String { "layers-\(package)" }

    public static func manifestURL(_ package: String, repository: String = repository) -> URL {
        URL(string: "https://github.com/\(repository)/releases/download/\(tag(package))/manifest.json")!
    }

    public static func fileURL(_ package: String, name: String, repository: String = repository) -> URL {
        URL(string: "https://github.com/\(repository)/releases/download/\(tag(package))/\(name)")!
    }
}

/// A set of map files the download manager offers (one GitHub release).
public struct LayerPackage: Identifiable, Hashable, Sendable {
    /// Release name suffix and the OfflineStore folder the files go in.
    public var id: String
    public var title: String
    public var detail: String

    public init(id: String, title: String, detail: String = "") {
        self.id = id
        self.title = title
        self.detail = detail
    }

    public static let basemap = LayerPackage(id: "basemap", title: "Base map",
                                             detail: "Roads, towns and labels with no signal (OpenStreetMap).")
    public static let terrain = LayerPackage(id: "terrain", title: "Hillshade terrain",
                                             detail: "Hills and valleys shading with no signal.")
    public static let test = LayerPackage(id: "test", title: "Download test",
                                          detail: "A small file that proves downloads work (ND and NE county lines).")

    /// The map engine's own packages; every module with offline layers adds one named after its module id.
    public static let builtIn: [LayerPackage] = [basemap, terrain, test]
}

/// A file the download manager would download, keep, or update.
public struct PlannedFile: Identifiable, Hashable, Sendable {
    public enum Status: String, Sendable {
        case notDownloaded, upToDate, updateAvailable
    }

    public var package: String
    public var entry: LayerFileEntry
    public var status: Status
    public var url: URL
    public var versionTag: String
    public var id: String { "\(package)/\(entry.name)" }
}

/// What's on the device (from the OfflineStore metadata).
public struct InstalledFile: Hashable, Sendable {
    public var package: String
    public var name: String
    public var version: String?
    public var bytes: Int64

    public init(package: String, name: String, version: String?, bytes: Int64) {
        self.package = package
        self.name = name
        self.version = version
        self.bytes = bytes
    }
}

public enum DownloadPlanner {
    /// The files of one manifest to have for the picked states, with their status.
    ///
    /// Normally one file per picked state. With `preferCombined` (the base map), one file covering every picked
    /// state is used when there is one (the six-state file), since the map can draw only one base map file.
    public static func plan(manifest: LayerManifest, states: Set<String>, installed: [InstalledFile],
                            repository: String = LayerReleases.repository) -> [PlannedFile] {
        let picked = Set(states.map { $0.uppercased() })
        guard !picked.isEmpty else { return [] }
        var chosen: [LayerFileEntry] = []
        let singles = manifest.files.filter { $0.coveredStates.count == 1 }
        let combined = manifest.files.filter { $0.coveredStates.count > 1 }
        if manifest.preferCombined == true, picked.count > 1,
           let best = combined.filter({ $0.coveredStates.isSuperset(of: picked) }).min(by: { $0.coveredStates.count < $1.coveredStates.count }) {
            chosen = [best]
        } else {
            var covered = Set<String>()
            for f in singles where !f.coveredStates.isDisjoint(with: picked) {
                chosen.append(f)
                covered.formUnion(f.coveredStates)
            }
            let missing = picked.subtracting(covered)
            if !missing.isEmpty {
                // Only combined files cover these states: take the smallest one that does.
                for f in combined.sorted(by: { $0.coveredStates.count < $1.coveredStates.count }) where !f.coveredStates.isDisjoint(with: missing) {
                    if !chosen.contains(f) { chosen.append(f) }
                    covered.formUnion(f.coveredStates)
                    if picked.isSubset(of: covered) { break }
                }
            }
        }
        return chosen.map { entry in
            let tag = entry.versionTag(manifest: manifest)
            let have = installed.first { $0.package == manifest.package && $0.name == entry.name }
            let status: PlannedFile.Status = have == nil ? .notDownloaded : (have?.version == tag ? .upToDate : .updateAvailable)
            return PlannedFile(package: manifest.package, entry: entry, status: status,
                               url: LayerReleases.fileURL(manifest.package, name: entry.name, repository: repository), versionTag: tag)
        }
    }

    /// Bytes still to download for these files.
    public static func bytesToDownload(_ files: [PlannedFile]) -> Int64 {
        files.filter { $0.status != .upToDate }.reduce(0) { $0 + $1.entry.bytes }
    }

    /// Is a file name safe to store (no folders, a known extension)?
    public static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains("..")
            && (name.hasSuffix(".pmtiles") || name.hasSuffix(".geojson") || name.hasSuffix(".json"))
    }
}

/// Tile counts and size estimates for saving imagery of an area.
public enum TileMath {
    /// Slippy-map tile x/y of a point at a zoom.
    public static func tile(lat: Double, lon: Double, zoom: Int) -> (x: Int, y: Int) {
        let n = Double(1 << zoom)
        let x = Int(floor((lon + 180) / 360 * n))
        let latR = max(-85.0511, min(85.0511, lat)) * .pi / 180
        let y = Int(floor((1 - log(tan(latR) + 1 / cos(latR)) / .pi) / 2 * n))
        return (max(0, min(Int(n) - 1, x)), max(0, min(Int(n) - 1, y)))
    }

    /// Number of tiles covering a box from `minZoom` to `maxZoom`.
    public static func tileCount(south: Double, west: Double, north: Double, east: Double, minZoom: Int, maxZoom: Int) -> Int {
        guard maxZoom >= minZoom else { return 0 }
        var total = 0
        for z in minZoom...maxZoom {
            let a = tile(lat: north, lon: west, zoom: z)
            let b = tile(lat: south, lon: east, zoom: z)
            total += (abs(b.x - a.x) + 1) * (abs(b.y - a.y) + 1)
        }
        return total
    }

    /// Measured average size of a USGS imagery tile (about 30 KB).
    public static let averageImageryTileBytes: Int64 = 30_000

    /// Estimated bytes for saving imagery of a box.
    public static func imageryBytes(south: Double, west: Double, north: Double, east: Double, minZoom: Int, maxZoom: Int) -> Int64 {
        Int64(tileCount(south: south, west: west, north: north, east: east, minZoom: minZoom, maxZoom: maxZoom)) * averageImageryTileBytes
    }

    /// The deepest zoom (≤ `maxZoom`) whose download stays under `limitBytes`.
    public static func deepestZoom(south: Double, west: Double, north: Double, east: Double, minZoom: Int, maxZoom: Int,
                                   limitBytes: Int64) -> Int? {
        var best: Int?
        for z in minZoom...max(minZoom, maxZoom) {
            if imageryBytes(south: south, west: west, north: north, east: east, minZoom: minZoom, maxZoom: z) <= limitBytes { best = z } else { break }
        }
        return best
    }
}
