import Foundation
import StormRadioCore
import MapCore
import RoadsCore

/// How the ground behaves when wet, for one spot (USDA soil survey).
public struct Soil: Hashable, Sendable {
    /// 0 sandy, 1 loam, 2 clay loam, 3 gumbo (over 40 % clay).
    public var clay: Int
    /// 0 drains fast, 1 normal, 2 poorly.
    public var drainage: Int

    public init(clay: Int, drainage: Int) { self.clay = clay; self.drainage = drainage }

    public var label: String {
        ["Sandy", "Loam", "Clay loam", "Heavy clay (gumbo)"][min(3, max(0, clay))] + ["", "", ", drains poorly"][min(2, max(0, drainage))]
    }
}

/// A ford, or a place where a local road meets a stream and no bridge is listed.
public struct LowCrossing: Hashable, Sendable {
    public var point: GeoPoint
    /// Mapped as a ford or low-water crossing. Otherwise it's only "possible": often a culvert nobody mapped.
    public var ford: Bool
    public var surface: RoadClass?
    /// The stream is dry part of the year.
    public var intermittent: Bool
    public var road: String
    public var stream: String
    /// Which way the road runs there, 0 to 179 degrees. nil: not known.
    public var bearing: Double?

    public init(point: GeoPoint, ford: Bool, surface: RoadClass? = nil, intermittent: Bool = false, road: String = "", stream: String = "", bearing: Double? = nil) {
        self.point = point
        self.ford = ford
        self.surface = surface
        self.intermittent = intermittent
        self.road = road
        self.stream = stream
        self.bearing = bearing
    }

    public var key: String { String(format: "%.4f.%.4f", point.lat, point.lon) }
}

/// The downloaded `hazards-<st>-ahead.json` of one state (data/pipelines/hazards/lookup.py).
public final class GroundFile: @unchecked Sendable {
    public static let formatName = "ultimate-chase-hazards"

    public enum ReadError: Error, Equatable, LocalizedError {
        case notTheFile, newer(Int), broken(String)
        public var errorDescription: String? {
            switch self {
            case .notTheFile: return "This isn't a mud, low water and deer file."
            case .newer: return "This file needs a newer version of the app."
            case .broken(let why): return "The file is damaged (\(why)). Download it again."
            }
        }
    }

    public let state: String
    public let dataVersion: String
    public let crossings: [LowCrossing]
    private let west: Double, north: Double, step: Double, cols: Int, rows: Int
    private let cells: [UInt8]
    private let deerPoints: [GeoPoint]
    /// Level of the segment starting at each point (0 = a line's last point).
    private let deerLevel: [UInt8]
    /// Paved highways: which one starts at each point (0 = a line's last point, 1 highway, 2 freeway).
    private let pavedPoints: [GeoPoint]
    private let pavedKind: [UInt8]
    private var pavedGrid: [Int: [Int32]] = [:]
    /// Files made before December 23 2026 have no highways in them.
    public var hasPaved: Bool { !pavedPoints.isEmpty }
    private var crossingGrid: [Int: [Int32]] = [:]
    private var deerGrid: [Int: [Int32]] = [:]

    /// States whose map data has few of the small streams, so most possible crossings are missing (December 23 2026: about
    /// 10,000 to 16,000 streams each, North Dakota 44,000).
    static let fewStreams: Set<String> = ["NE", "KS", "SD"]

    public static func isFile(_ name: String) -> Bool { name.hasPrefix("hazards-") && name.hasSuffix("-ahead.json") }

    static let cell = 0.05
    static func key(_ p: GeoPoint, _ dy: Int = 0, _ dx: Int = 0) -> Int { (Int(floor(p.lat / cell)) + dy) * 100_000 + Int(floor(p.lon / cell)) + dx }

    public init(data: Data) throws {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], o["format"] as? String == Self.formatName else { throw ReadError.notTheFile }
        let version = (o["version"] as? NSNumber)?.intValue ?? 0
        guard version <= 1 else { throw ReadError.newer(version) }
        func part(_ k: String) throws -> [String: Any] {
            guard let v = o[k] as? [String: Any] else { throw ReadError.broken("no \(k)") }
            return v
        }
        func ints(_ d: [String: Any], _ k: String) throws -> [Int] {
            guard let a = d[k] as? [Any] else { throw ReadError.broken("no \(k)") }
            return a.map { ($0 as? NSNumber)?.intValue ?? 0 }
        }
        func points(_ d: [String: Any]) throws -> [GeoPoint] {
            let la = try ints(d, "lat"), lo = try ints(d, "lon")
            guard la.count == lo.count else { throw ReadError.broken("positions") }
            var y = 0, x = 0
            return zip(la, lo).map { y += $0; x += $1; return GeoPoint(lat: Double(y) / 1e5, lon: Double(x) / 1e5) }
        }
        state = (o["state"] as? String ?? "").uppercased()
        dataVersion = o["dataVersion"] as? String ?? ""
        let names = o["names"] as? [String] ?? []
        func name(_ i: Int) -> String { names.indices.contains(i) ? names[i] : "" }
        let table = (o["classes"] as? [String] ?? []).map { RoadClass(rawValue: $0) }

        let s = try part("soil")
        guard let w = J.num(s["west"]), let n = J.num(s["north"]), let st = J.num(s["step"]), st > 0, let text = s["cells"] as? String,
              let c = (s["cols"] as? NSNumber)?.intValue, let r = (s["rows"] as? NSNumber)?.intValue, text.utf8.count == c * r else { throw ReadError.broken("soil") }
        west = w; north = n; step = st; cols = c; rows = r
        cells = Array(text.utf8)

        let x = try part("crossings")
        let at = try points(x), kind = try ints(x, "kind"), cls = try ints(x, "cls"), dry = try ints(x, "dry"), road = try ints(x, "road"), stream = try ints(x, "stream")
        guard [kind, cls, dry, road, stream].allSatisfy({ $0.count == at.count }) else { throw ReadError.broken("crossings") }
        let bear = (try? ints(x, "bear")).flatMap { $0.count == at.count ? $0 : nil }
        let bearings: [Double?] = at.indices.map { i in bear.flatMap { $0[i] >= 0 ? Double($0[i]) : nil } }
        crossings = at.indices.map {
            LowCrossing(point: at[$0], ford: kind[$0] == 1, surface: table.indices.contains(cls[$0]) ? table[cls[$0]] : nil, intermittent: dry[$0] == 1,
                        road: name(road[$0]), stream: name(stream[$0]), bearing: bearings[$0])
        }

        func lines(_ k: String, _ value: String) throws -> ([GeoPoint], [UInt8]) {
            let d = try part(k)
            let level = try ints(d, value), count = try ints(d, "n"), p = try points(d)
            guard level.count == count.count, count.reduce(0, +) == p.count, !count.contains(where: { $0 < 1 }) else { throw ReadError.broken(k) }
            var each = [UInt8](repeating: 0, count: p.count), i = 0
            for (l, n) in zip(level, count) {
                for k in i..<(i + n - 1) { each[k] = UInt8(max(0, min(2, l))) }
                i += n
            }
            return (p, each)
        }
        (deerPoints, deerLevel) = try lines("deer", "level")
        if o["paved"] != nil {
            let (p, freeway) = try lines("paved", "freeway")
            pavedPoints = p
            var kind = [UInt8](repeating: 0, count: p.count), i = 0
            for n in try ints(try part("paved"), "n") { for k in i..<(i + n - 1) { kind[k] = freeway[k] + 1 }; i += n }
            pavedKind = kind
        } else { pavedPoints = []; pavedKind = [] }

        for (i, c) in crossings.enumerated() { crossingGrid[Self.key(c.point), default: []].append(Int32(i)) }
        deerGrid = Self.grid(deerPoints, deerLevel)
        pavedGrid = Self.grid(pavedPoints, pavedKind)
    }

    private static func grid(_ points: [GeoPoint], _ value: [UInt8]) -> [Int: [Int32]] {
        var out: [Int: [Int32]] = [:]
        for i in value.indices where value[i] > 0 {
            let a = points[i], b = points[i + 1]
            let y0 = Int(floor(min(a.lat, b.lat) / cell)), y1 = Int(floor(max(a.lat, b.lat) / cell))
            let x0 = Int(floor(min(a.lon, b.lon) / cell)), x1 = Int(floor(max(a.lon, b.lon) / cell))
            for y in y0...y1 { for x in x0...x1 { out[y * 100_000 + x, default: []].append(Int32(i)) } }
        }
        return out
    }

    public convenience init(contentsOf url: URL) throws { try self.init(data: Data(contentsOf: url, options: .mappedIfSafe)) }

    /// nil: no soil data there (or outside the state's box).
    public func soil(at p: GeoPoint) -> Soil? {
        let c = Int(floor((p.lon - west) / step)), r = Int(floor((north - p.lat) / step))
        guard c >= 0, c < cols, r >= 0, r < rows else { return nil }
        let v = Int(cells[r * cols + c]) - 97
        return (0..<12).contains(v) ? Soil(clay: v / 3, drainage: v % 3) : nil
    }

    /// Crossings within `miles` (up to about 3).
    public func crossings(near p: GeoPoint, miles: Double) -> [LowCrossing] {
        var out: [LowCrossing] = []
        for dy in -1...1 { for dx in -1...1 { for i in crossingGrid[Self.key(p, dy, dx)] ?? [] {
            let c = crossings[Int(i)]
            if Geo.distanceMiles(p, c.point) <= miles { out.append(c) }
        } } }
        return out
    }

    public enum Highway: Int, Sendable { case highway = 1, freeway }

    /// The paved highway you're driving on: within about 130 feet and running your way.
    public func highway(at p: GeoPoint, heading: Double) -> Highway? {
        var best = 0
        for i in pavedGrid[Self.key(p)] ?? [] {
            let i = Int(i), kind = Int(pavedKind[i])
            guard kind > best else { continue }
            let a = pavedPoints[i], b = pavedPoints[i + 1]
            // Quick look first: this runs for every position.
            guard min(a.lat, b.lat) - 0.001 <= p.lat, max(a.lat, b.lat) + 0.001 >= p.lat, min(a.lon, b.lon) - 0.001 <= p.lon, max(a.lon, b.lon) + 0.001 >= p.lon else { continue }
            let off = RoadIndex.angle(Geo.bearing(from: a, to: b), heading)
            if min(off, 180 - off) <= 30, LineTools.distance(from: p, to: [[a, b]]) <= 0.025 { best = kind }
        }
        return Highway(rawValue: best)
    }

    /// Whether a paved highway passes within `miles` of a spot, whatever its direction.
    func isPaved(near p: GeoPoint, miles: Double) -> Bool {
        for dy in -1...1 { for dx in -1...1 { for i in pavedGrid[Self.key(p, dy, dx)] ?? [] where LineTools.distance(from: p, to: [[pavedPoints[Int(i)], pavedPoints[Int(i) + 1]]]) <= miles { return true } } }
        return false
    }

    /// The deer level of a highway within `miles` of a spot that runs about the way you're heading (0 = none).
    public func deer(at p: GeoPoint, heading: Double? = nil, miles: Double = 0.06) -> Int {
        var best = 0
        for i in deerGrid[Self.key(p)] ?? [] {
            let i = Int(i), level = Int(deerLevel[i])
            guard level > best else { continue }
            let a = deerPoints[i], b = deerPoints[i + 1]
            if let heading {
                let off = RoadIndex.angle(Geo.bearing(from: a, to: b), heading)
                if min(off, 180 - off) > 35 { continue }
            }
            if LineTools.distance(from: p, to: [[a, b]]) <= miles { best = level }
        }
        return best
    }
}
