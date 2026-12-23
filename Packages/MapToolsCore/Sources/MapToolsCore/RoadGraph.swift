import Foundation
import StormRadioCore

/// What a road is made of. Same order as the data factory's class list (`classify.CLASSES`).
public enum RoadSurface: UInt8, Codable, CaseIterable, Sendable {
    case paved = 0, gravel, dirt, trail, minmaint, unknown

    public var title: String {
        switch self {
        case .paved: return "Paved"
        case .gravel: return "Gravel"
        case .dirt: return "Dirt"
        case .trail: return "4WD trail"
        case .minmaint: return "Minimum maintenance"
        case .unknown: return "Unknown surface"
        }
    }
}

/// Facts about one piece of road (bits written by data/pipelines/routing/graph.py).
public struct RoadFlags: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let onewayForward = RoadFlags(rawValue: 1)
    public static let onewayBack = RoadFlags(rawValue: 2)
    public static let gate = RoadFlags(rawValue: 4)
    /// The road goes through water (a low-water crossing).
    public static let ford = RoadFlags(rawValue: 8)
    public static let bridge = RoadFlags(rawValue: 16)
    public static let rail = RoadFlags(rawValue: 32)
    /// A railroad crossing with 20 or more trains a day.
    public static let railBusy = RoadFlags(rawValue: 64)
    public static let seasonal = RoadFlags(rawValue: 128)
    /// You marked it impassable when wet.
    public static let impassableWhenWet = RoadFlags(rawValue: 256)
    /// You marked it closed.
    public static let closed = RoadFlags(rawValue: 512)
    public static let privateRoad = RoadFlags(rawValue: 1024)
    /// Crosses one of the big rivers.
    public static let river = RoadFlags(rawValue: 2048)
    public static let surfaceSure = RoadFlags(rawValue: 4096)
}

/// What kind of road it is in OpenStreetMap. Same order as `graph.HIGHWAYS`.
public enum RoadKind: UInt8, Sendable, CaseIterable {
    case motorway = 0, trunk, primary, secondary, tertiary, unclassified, residential, livingStreet, road, track
    case motorwayLink, trunkLink, primaryLink, secondaryLink, tertiaryLink
}

/// One state's road network as downloaded (`routing-<st>.json`, release `layers-routing`). See
/// data/pipelines/routing/graph.py for the layout. Several of these make a `RoadNetwork`.
public struct RoadGraph: Sendable {
    public static let formatName = "ultimate-chase-routing"
    public static let currentVersion = 1

    public enum ReadError: Error, Equatable, LocalizedError {
        case notRouting, newerVersion(Int), broken(String)

        public var errorDescription: String? {
            switch self {
            case .notRouting: return "That isn't a routing file."
            case .newerVersion: return "This routing file needs a newer version of the app."
            case .broken(let why): return "The routing file is damaged (\(why)). Delete it and download it again."
            }
        }
    }

    public var state: String
    public var dataVersion: String
    /// 1e-7 degrees.
    var nodeLat: [Int32], nodeLon: [Int32]
    var nodeFlags: [UInt8]
    var edgeA: [UInt32], edgeB: [UInt32]
    /// Decimeters.
    var edgeLength: [UInt32]
    var edgeWay: [UInt32]
    var edgeFlags: [UInt32]
    var edgeSurface: [UInt8], edgeKind: [UInt8]
    /// Posted mph, 0 = not posted.
    var edgeSpeed: [UInt8]
    var edgeName: [UInt32]
    var shapeStart: [UInt32]
    var shapeLat: [Int32], shapeLon: [Int32]
    var names: [String]
    var rivers: [River]

    public struct River: Hashable, Sendable {
        public var name: String
        public var line: [GeoPoint]
    }

    public var nodeCount: Int { nodeLat.count }
    public var edgeCount: Int { edgeA.count }

    /// Reads a downloaded file.
    public init(contentsOf url: URL) throws { try self.init(file: Data(contentsOf: url, options: .mappedIfSafe)) }

    /// Reads the file's bytes: a JSON object whose last field, "data", is the graph in base64. The big field is found
    /// and decoded without turning the whole file into text first, to keep memory low on the iPad.
    public init(file: Data) throws {
        guard let mark = file.prefix(2000).range(of: Data("\"data\": \"".utf8)) else { throw ReadError.notRouting }
        var head = Data(file[file.startIndex..<mark.lowerBound])
        head.append(Data("\"end\": 0}".utf8))
        guard let info = try? JSONSerialization.jsonObject(with: head) as? [String: Any],
              info["format"] as? String == Self.formatName else { throw ReadError.notRouting }
        let version = (info["version"] as? NSNumber)?.intValue ?? 0
        guard version <= Self.currentVersion else { throw ReadError.newerVersion(version) }
        guard let end = file[mark.upperBound...].lastIndex(of: UInt8(ascii: "\"")),
              let blob = Data(base64Encoded: file[mark.upperBound..<end]) else { throw ReadError.broken("cut short") }
        try self.init(blob: blob, state: info["state"] as? String ?? "", dataVersion: info["dataVersion"] as? String ?? "")
    }

    init(blob: Data, state: String, dataVersion: String) throws {
        var r = Reader(blob)
        guard blob.count >= 36, r.bytes(4) == Array("UCRG".utf8) else { throw ReadError.broken("no header") }
        let h: [UInt32] = r.array(8)
        guard h[0] == 1 else { throw ReadError.newerVersion(Int(h[0])) }
        let (n, m, s, nn, nb, rn, rp) = (Int(h[1]), Int(h[2]), Int(h[3]), Int(h[4]), Int(h[5]), Int(h[6]), Int(h[7]))
        func pad(_ x: Int) -> Int { (x + 3) & ~3 }
        let want = 36 + 8 * n + pad(n) + 20 * m + 3 * pad(m) + 4 * m + 4 * (m + 1) + 8 * s + 4 * (nn + 1) + pad(nb)
            + 4 * rn + 4 * (rn + 1) + 8 * rp
        guard blob.count == want else { throw ReadError.broken("wrong size") }
        self.state = state
        self.dataVersion = dataVersion
        nodeLat = r.array(n); nodeLon = r.array(n); nodeFlags = r.array(n)
        edgeA = r.array(m); edgeB = r.array(m); edgeLength = r.array(m); edgeWay = r.array(m); edgeFlags = r.array(m)
        edgeSurface = r.array(m); edgeKind = r.array(m); edgeSpeed = r.array(m)
        edgeName = r.array(m); shapeStart = r.array(m + 1); shapeLat = r.array(s); shapeLon = r.array(s)
        let nameStart: [UInt32] = r.array(nn + 1)
        let text = r.bytes(nb)
        guard Self.climbs(nameStart, to: nb), Self.climbs(shapeStart, to: s) else { throw ReadError.broken("bad index") }
        names = (0..<nn).map { String(decoding: text[Int(nameStart[$0])..<Int(nameStart[$0 + 1])], as: UTF8.self) }
        let rName: [UInt32] = r.array(rn), rStart: [UInt32] = r.array(rn + 1), rLat: [Int32] = r.array(rp), rLon: [Int32] = r.array(rp)
        guard Self.climbs(rStart, to: rp), rName.allSatisfy({ $0 < nn }) else { throw ReadError.broken("bad river index") }
        let words = names
        rivers = (0..<rn).map { i in
            River(name: words[Int(rName[i])],
                  line: (Int(rStart[i])..<Int(rStart[i + 1])).map { GeoPoint(lat: Double(rLat[$0]) / 1e7, lon: Double(rLon[$0]) / 1e7) })
        }
        // Every index is checked once here, so the search never reads outside its arrays.
        guard edgeA.allSatisfy({ $0 < n }), edgeB.allSatisfy({ $0 < n }), edgeName.allSatisfy({ $0 < nn }) else {
            throw ReadError.broken("bad road index")
        }
    }

    private static func climbs(_ a: [UInt32], to end: Int) -> Bool {
        guard a.first == 0, let last = a.last, Int(last) == end else { return false }
        for i in 1..<max(1, a.count) where a[i] < a[i - 1] { return false }
        return true
    }

    private struct Reader {
        let data: Data
        var at = 0
        init(_ d: Data) { data = d }

        mutating func array<T: FixedWidthInteger>(_ count: Int) -> [T] {
            let size = count * MemoryLayout<T>.stride
            var out = [T](repeating: 0, count: count)
            if size > 0 {
                out.withUnsafeMutableBytes { _ = data.copyBytes(to: $0, from: (data.startIndex + at)..<(data.startIndex + at + size)) }
            }
            at = (at + size + 3) & ~3
            return MemoryLayout<T>.size == 1 ? out : out.map { T(littleEndian: $0) }
        }

        mutating func bytes(_ count: Int) -> [UInt8] { array(count) }
    }
}
