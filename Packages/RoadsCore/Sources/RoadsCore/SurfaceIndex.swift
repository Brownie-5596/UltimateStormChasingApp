import Foundation
import StormRadioCore

/// The downloaded unpaved-roads lookup of one state (`roads-<st>-surface.json`, written by
/// data/pipelines/roads/surface.py): every road not known to be paved, as simplified lines with their class.
public final class SurfaceIndex: @unchecked Sendable {
    public static let formatName = "ultimate-chase-roads-surface"
    public static let currentVersion = 1

    public let state: String
    public let dataVersion: String
    public let lineCount: Int
    /// Points as 1e-5 degree integers.
    private let lat: [Int32]
    private let lon: [Int32]
    /// Each line's first point index; `starts[lineCount]` is the end.
    private let starts: [Int32]
    private let classes: [RoadClass?]
    /// Grid cell → segment ids (the index of a segment's first point).
    private var grid: [Int64: [Int32]] = [:]
    private var segmentLine: [Int32]

    static let cell = 0.01

    public init(data: Data) throws {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AheadIndex.ReadError.broken("not JSON") }
        guard obj["format"] as? String == Self.formatName else { throw AheadIndex.ReadError.notAnIndex }
        let version = (obj["version"] as? NSNumber)?.intValue ?? 0
        guard version <= Self.currentVersion else { throw AheadIndex.ReadError.newerVersion(version) }
        func ints(_ key: String) throws -> [Int] {
            if let a = obj[key] as? [NSNumber] { return a.map(\.intValue) }
            if let a = obj[key] as? [Any], a.isEmpty { return [] }
            throw AheadIndex.ReadError.broken("missing \(key)")
        }
        state = obj["state"] as? String ?? ""
        dataVersion = obj["dataVersion"] as? String ?? ""
        let table = (obj["classes"] as? [String] ?? []).map { RoadClass(rawValue: $0) }
        let cls = try ints("cls"), n = try ints("n"), dlat = try ints("lat"), dlon = try ints("lon")
        guard cls.count == n.count, dlat.count == dlon.count, n.reduce(0, +) == dlat.count else {
            throw AheadIndex.ReadError.broken("columns differ in length")
        }
        var la = [Int32](repeating: 0, count: dlat.count), lo = la
        var acc = (0, 0)
        for i in dlat.indices {
            acc.0 += dlat[i]; acc.1 += dlon[i]
            la[i] = Int32(acc.0); lo[i] = Int32(acc.1)
        }
        lat = la
        lon = lo
        var st: [Int32] = [0]
        for c in n { st.append(st.last! + Int32(c)) }
        starts = st
        classes = cls.map { table.indices.contains($0) ? table[$0] : nil }
        lineCount = cls.count
        segmentLine = [Int32](repeating: -1, count: la.count)
        var g: [Int64: [Int32]] = [:]
        for line in 0..<lineCount {
            let a = Int(st[line]), b = Int(st[line + 1])
            guard b - a >= 2 else { continue }
            for i in a..<(b - 1) {
                segmentLine[i] = Int32(line)
                let y0 = Double(la[i]) / 1e5, y1 = Double(la[i + 1]) / 1e5
                let x0 = Double(lo[i]) / 1e5, x1 = Double(lo[i + 1]) / 1e5
                let gy0 = Int64(floor(min(y0, y1) / Self.cell)), gy1 = Int64(floor(max(y0, y1) / Self.cell))
                let gx0 = Int64(floor(min(x0, x1) / Self.cell)), gx1 = Int64(floor(max(x0, x1) / Self.cell))
                for gy in gy0...gy1 { for gx in gx0...gx1 { g[gy * 100_000 + gx, default: []].append(Int32(i)) } }
            }
        }
        grid = g
    }

    public convenience init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    /// The class of the nearest listed road within `meters`, or nil (no unpaved or unknown road that close: a paved
    /// road, or no road in the data).
    public func nearest(_ p: GeoPoint, meters: Double = 40) -> (cls: RoadClass, meters: Double)? {
        let gy = Int64(floor(p.lat / Self.cell)), gx = Int64(floor(p.lon / Self.cell))
        let kx = 111_320 * cos(p.lat * .pi / 180), ky = 110_540.0
        var best: (RoadClass, Double)?
        for dy in -1...1 {
            for dx in -1...1 {
                for s in grid[(gy + Int64(dy)) * 100_000 + gx + Int64(dx)] ?? [] {
                    let i = Int(s)
                    let ax = (Double(lon[i]) / 1e5 - p.lon) * kx, ay = (Double(lat[i]) / 1e5 - p.lat) * ky
                    let bx = (Double(lon[i + 1]) / 1e5 - p.lon) * kx, by = (Double(lat[i + 1]) / 1e5 - p.lat) * ky
                    let d = Self.pointSegment(ax, ay, bx, by)
                    guard d <= meters, d < (best?.1 ?? .infinity), let c = classes[Int(segmentLine[i])] else { continue }
                    best = (c, d)
                }
            }
        }
        return best.map { (cls: $0.0, meters: $0.1) }
    }

    /// Distance from the origin to the segment a–b (flat meters).
    static func pointSegment(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Double {
        let dx = bx - ax, dy = by - ay
        let len2 = dx * dx + dy * dy
        let t = len2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
        let x = ax + t * dx, y = ay + t * dy
        return (x * x + y * y).squareRoot()
    }

    /// Does the file cover this point at all?
    public func covers(_ p: GeoPoint) -> Bool {
        guard let mnLa = lat.min(), let mxLa = lat.max(), let mnLo = lon.min(), let mxLo = lon.max() else { return false }
        let y = Int32(p.lat * 1e5), x = Int32(p.lon * 1e5)
        return y >= mnLa && y <= mxLa && x >= mnLo && x <= mxLo
    }
}

/// Compares a stretch the iPad felt with the unpaved-roads lookup and decides whether to suggest a fix.
public enum SurfaceSuggester {
    /// `mapClass(point)`: the lookup's answer (nil = not listed, so paved or no road). Returns the suggested
    /// correction, or nil when the map already agrees or the stretch is unclear.
    public static func suggestion(for s: SurfaceStretcher.Stretch, state: String?,
                                  mapClass: (GeoPoint) -> RoadClass?) -> RoadCorrection? {
        guard s.points.count >= 3 else { return nil }
        let classes = s.points.map(mapClass)
        let n = Double(classes.count)
        let unpaved = classes.filter { $0?.isUnpaved == true }
        let unknown = classes.filter { $0 == .unknown }
        let majority: RoadClass? = Dictionary(grouping: classes.compactMap { $0 }, by: { $0 })
            .max { $0.value.count < $1.value.count }?.key
        let note = String(format: "The iPad felt a %@ ride for %.1f mi", s.guess == .paved ? "smooth" : "rough", s.miles)
        switch s.guess {
        case .paved:
            // Smooth on a road the map calls unpaved (or doesn't know).
            guard Double(unpaved.count + unknown.count) / n >= 0.6 else { return nil }
            return RoadCorrection(created: s.end, point: s.middle, kind: .paved, mapClass: majority, note: note, state: state,
                                  source: .sensor, accepted: false, lengthMiles: s.miles)
        case .gravel, .dirt:
            // Rough where the map has no unpaved road: a paved road (or one it doesn't know) that's really gravel.
            guard Double(unpaved.count) / n < 0.4 else { return nil }
            return RoadCorrection(created: s.end, point: s.middle, kind: .gravel, mapClass: majority ?? .paved, note: note,
                                  state: state, source: .sensor, accepted: false, lengthMiles: s.miles)
        default:
            return nil
        }
    }
}
