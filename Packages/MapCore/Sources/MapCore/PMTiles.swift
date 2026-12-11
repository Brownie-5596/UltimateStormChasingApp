import Foundation

/// The fixed 127-byte header of a PMTiles v3 file (https://github.com/protomaps/PMTiles/blob/main/spec/v3/spec.md).
/// Read after a download to check the file and learn what it holds (vector or raster, zooms, area).
public struct PMTilesHeader: Hashable, Sendable, Codable {
    public enum TileType: UInt8, Codable, Sendable {
        case unknown = 0, mvt = 1, png = 2, jpeg = 3, webp = 4, avif = 5
    }

    public enum Compression: UInt8, Codable, Sendable {
        case unknown = 0, none = 1, gzip = 2, brotli = 3, zstd = 4
    }

    public static let length = 127

    public var version: UInt8
    public var rootDirectoryOffset: UInt64
    public var rootDirectoryLength: UInt64
    public var metadataOffset: UInt64
    public var metadataLength: UInt64
    public var tileDataOffset: UInt64
    public var tileDataLength: UInt64
    public var addressedTiles: UInt64
    public var clustered: Bool
    public var internalCompression: Compression
    public var tileCompression: Compression
    public var tileType: TileType
    public var minZoom: Int
    public var maxZoom: Int
    public var minLon: Double
    public var minLat: Double
    public var maxLon: Double
    public var maxLat: Double
    public var centerZoom: Int
    public var centerLon: Double
    public var centerLat: Double

    public enum ParseError: Error, Equatable, LocalizedError {
        case tooShort, notPMTiles, unsupportedVersion(UInt8)

        public var errorDescription: String? {
            switch self {
            case .tooShort: return "The file is too short to be a map file."
            case .notPMTiles: return "The file is not a PMTiles map file."
            case .unsupportedVersion(let v): return "PMTiles version \(v) isn't supported (only version 3)."
            }
        }
    }

    public init(data: Data) throws {
        guard data.count >= Self.length else { throw ParseError.tooShort }
        let b = [UInt8](data.prefix(Self.length))
        guard Array(b[0..<7]) == Array("PMTiles".utf8) else { throw ParseError.notPMTiles }
        guard b[7] == 3 else { throw ParseError.unsupportedVersion(b[7]) }
        func u64(_ o: Int) -> UInt64 { (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[o + $1]) << (8 * UInt64($1)) } }
        func i32(_ o: Int) -> Int32 {
            Int32(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[o + $1]) << (8 * UInt32($1)) })
        }
        version = b[7]
        rootDirectoryOffset = u64(8)
        rootDirectoryLength = u64(16)
        metadataOffset = u64(24)
        metadataLength = u64(32)
        // 40: leaf directories offset, 48: length (not needed here)
        tileDataOffset = u64(56)
        tileDataLength = u64(64)
        addressedTiles = u64(72)
        // 80: tile entries, 88: tile contents
        clustered = b[96] == 1
        internalCompression = Compression(rawValue: b[97]) ?? .unknown
        tileCompression = Compression(rawValue: b[98]) ?? .unknown
        tileType = TileType(rawValue: b[99]) ?? .unknown
        minZoom = Int(b[100])
        maxZoom = Int(b[101])
        minLon = Double(i32(102)) / 10_000_000
        minLat = Double(i32(106)) / 10_000_000
        maxLon = Double(i32(110)) / 10_000_000
        maxLat = Double(i32(114)) / 10_000_000
        centerZoom = Int(b[118])
        centerLon = Double(i32(119)) / 10_000_000
        centerLat = Double(i32(123)) / 10_000_000
    }

    /// Reads the header from the start of a file.
    public init(contentsOf url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.length) ?? Data()
        try self.init(data: data)
    }

    /// Vector tiles (draw with fill/line/symbol layers) rather than images.
    public var isVector: Bool { tileType == .mvt }

    /// MapLibre reads gzip-compressed or uncompressed tiles only.
    public var mapLibreCanRead: Bool {
        [.none, .gzip, .unknown].contains(tileCompression) && [.none, .gzip, .unknown].contains(internalCompression)
    }

    public func contains(lat: Double, lon: Double) -> Bool {
        lat >= minLat && lat <= maxLat && lon >= minLon && lon <= maxLon
    }

    /// Area of the bounding box in square degrees (to prefer the biggest file).
    public var boxArea: Double { max(0, maxLon - minLon) * max(0, maxLat - minLat) }
}
