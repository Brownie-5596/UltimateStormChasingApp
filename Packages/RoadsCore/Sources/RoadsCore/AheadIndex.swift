import Foundation
import StormRadioCore
import MapCore

/// One thing on the road network that matters to a driver going a certain way: a stop sign for northbound traffic,
/// pavement ending for eastbound traffic, a railroad crossing for everyone.
public struct AheadItem: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case stop, stopAssumed = "stop_assumed", allWayStop = "all_way_stop", yield, uncontrolled, tEnd = "t_end"
        case pavementEnds = "pavement_ends", minmaint, deadEndRoad = "dead_end_road", deadEnd = "dead_end", gate, rail
        case seasonal, closed, wet

        public var alertKind: RoadAlertKind {
            switch self {
            case .stop, .stopAssumed, .allWayStop, .yield: return .stop
            case .uncontrolled: return .uncontrolled
            case .tEnd: return .tIntersection
            case .pavementEnds: return .pavementEnds
            case .minmaint, .seasonal: return .minimumMaintenance
            case .deadEndRoad, .deadEnd: return .deadEnd
            case .gate: return .gate
            case .rail: return .railroad
            case .closed, .wet: return .closed
            }
        }
    }

    // Flag bits (the pipeline's network.py).
    public static let pavedApproach = 1, pavedCross = 2, bothWays = 4, posted = 8, busy = 16

    public var kind: Kind
    public var point: GeoPoint
    /// Direction of travel this applies to (degrees), nil = any direction.
    public var bearing: Double?
    public var flags: Int
    /// Kind-specific: branch length (m) for dead ends, trains a day for railroads, next class index for transitions,
    /// number of roads for intersections.
    public var value: Int
    /// Road or railroad name.
    public var text: String?
    /// "ND"
    public var state: String

    public init(kind: Kind, point: GeoPoint, bearing: Double?, flags: Int = 0, value: Int = 0, text: String? = nil, state: String = "") {
        self.kind = kind
        self.point = point
        self.bearing = bearing
        self.flags = flags
        self.value = value
        self.text = text
        self.state = state
    }

    public func has(_ bit: Int) -> Bool { flags & bit != 0 }
    public var bothWays: Bool { has(Self.bothWays) || bearing == nil }
    /// 0 none · 1 signs · 2 flashing lights · 3 gates (railroad crossings).
    public var railWarning: Int { (flags >> 5) & 3 }
    /// The surface straight ahead for transitions.
    public var nextClass: RoadClass? {
        RoadClass.pipelineOrder.indices.contains(value) ? RoadClass.pipelineOrder[value] : nil
    }

    /// A stable id for "don't repeat this one".
    public var key: String {
        String(format: "roads.%@.%.5f.%.5f.%d", kind.rawValue, point.lat, point.lon, Int((bearing ?? -1).rounded()))
    }

    /// Does it apply to someone heading `heading` (within `tolerance` degrees)?
    public func applies(heading: Double, tolerance: Double = 35) -> Bool {
        guard let bearing else { return true }
        let d = Self.angleDiff(bearing, heading)
        return d <= tolerance || (has(Self.bothWays) && Self.angleDiff(bearing + 180, heading) <= tolerance)
    }

    static func angleDiff(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }
}

/// The downloaded driving-alert index of one state (`roads-<st>-ahead.json`, written by
/// data/pipelines/roads/ahead.py): compact arrays plus a grid for "what's ahead of me" lookups.
public final class AheadIndex: @unchecked Sendable {
    public static let formatName = "ultimate-chase-roads-ahead"
    public static let currentVersion = 1

    public enum ReadError: Error, Equatable {
        case notAnIndex, newerVersion(Int), broken(String)
    }

    public let state: String
    public let dataVersion: String
    public let count: Int
    private let lat: [Int32]
    private let lon: [Int32]
    private let kinds: [UInt8]
    private let bearings: [Int16]
    private let flags: [UInt16]
    private let values: [Int32]
    private let texts: [Int32]
    private let strings: [String]
    private let kindTable: [AheadItem.Kind?]
    private var grid: [Int64: [Int32]] = [:]
    public let minLat: Double, maxLat: Double, minLon: Double, maxLon: Double

    /// Grid cell size in degrees (about 1.5 by 1.1 miles on the plains).
    static let cell = 0.02

    public init(data: Data) throws {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ReadError.broken("not JSON") }
        guard obj["format"] as? String == Self.formatName else { throw ReadError.notAnIndex }
        let version = (obj["version"] as? NSNumber)?.intValue ?? 0
        guard version <= Self.currentVersion else { throw ReadError.newerVersion(version) }
        func ints(_ key: String) throws -> [Int] {
            guard let a = obj[key] as? [NSNumber] else {
                if let a = obj[key] as? [Any], a.isEmpty { return [] }
                throw ReadError.broken("missing \(key)")
            }
            return a.map(\.intValue)
        }
        state = obj["state"] as? String ?? ""
        dataVersion = obj["dataVersion"] as? String ?? ""
        strings = obj["strings"] as? [String] ?? []
        kindTable = (obj["kinds"] as? [String] ?? []).map { AheadItem.Kind(rawValue: $0) }
        let dlat = try ints("lat"), dlon = try ints("lon"), k = try ints("kind"), b = try ints("bearing")
        let f = try ints("flags"), v = try ints("value"), t = try ints("text")
        let n = dlat.count
        guard [dlon.count, k.count, b.count, f.count, v.count, t.count].allSatisfy({ $0 == n }) else {
            throw ReadError.broken("columns differ in length")
        }
        var la = [Int32](repeating: 0, count: n), lo = [Int32](repeating: 0, count: n)
        var acc = (0, 0)
        for i in 0..<n {
            acc.0 += dlat[i]; acc.1 += dlon[i]
            la[i] = Int32(acc.0); lo[i] = Int32(acc.1)
        }
        lat = la
        lon = lo
        kinds = k.map { UInt8(clamping: $0) }
        bearings = b.map { Int16(clamping: $0) }
        flags = f.map { UInt16(clamping: $0) }
        values = v.map { Int32(clamping: $0) }
        texts = t.map { Int32(clamping: $0) }
        count = n
        minLat = Double(la.min() ?? 0) / 1e5
        maxLat = Double(la.max() ?? 0) / 1e5
        minLon = Double(lo.min() ?? 0) / 1e5
        maxLon = Double(lo.max() ?? 0) / 1e5
        var g: [Int64: [Int32]] = [:]
        for i in 0..<n {
            g[Self.key(Double(la[i]) / 1e5, Double(lo[i]) / 1e5), default: []].append(Int32(i))
        }
        grid = g
    }

    public convenience init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func key(_ lat: Double, _ lon: Double) -> Int64 {
        Int64(floor(lat / cell)) * 100_000 + Int64(floor(lon / cell))
    }

    public func item(_ i: Int) -> AheadItem? {
        guard i >= 0, i < count, Int(kinds[i]) < kindTable.count, let kind = kindTable[Int(kinds[i])] else { return nil }
        let t = Int(texts[i])
        return AheadItem(kind: kind, point: GeoPoint(lat: Double(lat[i]) / 1e5, lon: Double(lon[i]) / 1e5),
                         bearing: bearings[i] < 0 ? nil : Double(bearings[i]), flags: Int(flags[i]), value: Int(values[i]),
                         text: t >= 0 && t < strings.count ? strings[t] : nil, state: state)
    }

    /// Items within the box (for tests and the corridor search).
    public func items(minLat: Double, maxLat: Double, minLon: Double, maxLon: Double) -> [AheadItem] {
        guard maxLat >= self.minLat, minLat <= self.maxLat, maxLon >= self.minLon, minLon <= self.maxLon else { return [] }
        var out: [AheadItem] = []
        var y = floor(minLat / Self.cell) * Self.cell
        while y <= maxLat {
            var x = floor(minLon / Self.cell) * Self.cell
            while x <= maxLon {
                for i in grid[Self.key(y + Self.cell / 2, x + Self.cell / 2)] ?? [] {
                    guard let it = item(Int(i)) else { continue }
                    let p = it.point
                    if p.lat >= minLat, p.lat <= maxLat, p.lon >= minLon, p.lon <= maxLon { out.append(it) }
                }
                x += Self.cell
            }
            y += Self.cell
        }
        return out
    }

    /// Items on the road ahead (in the corridor of `ctx`, within `miles`) that apply to the direction of travel,
    /// nearest first.
    public func ahead(_ ctx: AheadContext, miles: Double, corridorMiles: Double? = nil, tolerance: Double = 35) -> [AheadHit<AheadItem>] {
        var c = ctx
        c.lookaheadMiles = miles
        let far = c.farPoint
        let pad = 0.01
        let box = items(minLat: min(c.position.lat, far.lat) - pad, maxLat: max(c.position.lat, far.lat) + pad,
                        minLon: min(c.position.lon, far.lon) - pad * 1.5, maxLon: max(c.position.lon, far.lon) + pad * 1.5)
        let hits = AheadOfMe.points(box.filter { $0.applies(heading: ctx.heading, tolerance: tolerance) }, ctx: c,
                                    corridorMiles: corridorMiles ?? 0.08) { $0.point }
        guard corridorMiles == nil else { return hits }
        // On the road you're on, not a frontage road or the next section line: about 40 m to the side nearby,
        // widening a little with distance for gentle curves and GPS heading wobble.
        return hits.filter { abs($0.offsetMiles) <= Self.sideMiles(at: $0.miles) }
    }

    /// How far to the side something may be and still count as on your road, `miles` ahead.
    public static func sideMiles(at miles: Double) -> Double { 0.025 + 0.03 * miles }
}
