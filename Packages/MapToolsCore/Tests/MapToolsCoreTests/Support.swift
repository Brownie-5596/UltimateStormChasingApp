import Foundation
import XCTest
import StormRadioCore
@testable import MapToolsCore

/// A made-up section-line grid near 41.5 N, 96.5 W: roads every mile, `size` miles each way from the middle.
struct Grid {
    static let lat0 = 41.5, lon0 = -96.5
    static let dLat = 1 / 69.09, dLon = 1 / (69.09 * cos(41.5 * .pi / 180))

    /// The place x miles east and y miles north of the middle.
    static func p(_ x: Double, _ y: Double) -> GeoPoint { GeoPoint(lat: lat0 + y * dLat, lon: lon0 + x * dLon) }

    struct Road {
        var a: (Int, Int), b: (Int, Int)
        var surface = RoadSurface.paved
        var flags: RoadFlags = []
        var name = ""
        var speed: UInt8 = 55
        var kind = RoadKind.secondary
    }

    var size = 20
    /// Changes (or removes, with nil) the road between two neighboring corners.
    var edit: (Road) -> Road? = { $0 }
    var extra: [Road] = []
    var rivers: [RoadGraph.River] = []
    var openEdge = true

    func graph(state: String = "ZZ") -> RoadGraph {
        var roads: [Road] = []
        for x in -size...size { for y in -size...size {
            if x < size, let r = edit(Road(a: (x, y), b: (x + 1, y), name: "Road \(y)")) { roads.append(r) }
            if y < size, let r = edit(Road(a: (x, y), b: (x, y + 1), name: "Avenue \(x)")) { roads.append(r) }
        } }
        return Self.graph(roads + extra, rivers: rivers, state: state) { openEdge && (abs($0) == size || abs($1) == size) }
    }

    static func graph(_ roads: [Road], rivers: [RoadGraph.River] = [], state: String = "ZZ", open: (Int, Int) -> Bool = { _, _ in false }) -> RoadGraph {
        var index: [[Int]: Int] = [:], lat: [Int32] = [], lon: [Int32] = [], nodeFlags: [UInt8] = [], names = [""], a: [UInt32] = [], b: [UInt32] = []
        func node(_ q: (Int, Int)) -> UInt32 {
            if let i = index[[q.0, q.1]] { return UInt32(i) }
            index[[q.0, q.1]] = lat.count
            let g = p(Double(q.0), Double(q.1))
            lat.append(Int32((g.lat * 1e7).rounded())); lon.append(Int32((g.lon * 1e7).rounded()))
            nodeFlags.append(open(q.0, q.1) ? 1 : 0)
            return UInt32(lat.count - 1)
        }
        for r in roads { a.append(node(r.a)); b.append(node(r.b)); names.append(r.name) }
        // The same binary layout the data factory writes (data/pipelines/routing/graph.py).
        var d = Data("UCRG".utf8)
        func put<T: FixedWidthInteger>(_ v: [T]) {
            for x in v { withUnsafeBytes(of: x.littleEndian) { d.append(contentsOf: $0) } }
            while d.count % 4 != 0 { d.append(0) }
        }
        let n = lat.count, m = roads.count, text = Array(names.joined().utf8)
        var nameStart: [UInt32] = [0]
        for s in names { nameStart.append(nameStart.last! + UInt32(s.utf8.count)) }
        var all = names
        var riverName: [UInt32] = [], riverStart: [UInt32] = [0], rLat: [Int32] = [], rLon: [Int32] = [], more: [UInt8] = []
        for r in rivers {
            riverName.append(UInt32(all.count)); all.append(r.name)
            more += Array(r.name.utf8)
            nameStart.append(nameStart.last! + UInt32(r.name.utf8.count))
            rLat += r.line.map { Int32(($0.lat * 1e7).rounded()) }; rLon += r.line.map { Int32(($0.lon * 1e7).rounded()) }
            riverStart.append(UInt32(rLat.count))
        }
        put([1, n, m, 0, all.count, text.count + more.count, rivers.count, rLat.count].map(UInt32.init))
        put(lat); put(lon); put(nodeFlags); put(a); put(b)
        put(roads.map { UInt32((hypot(Double($0.b.0 - $0.a.0), Double($0.b.1 - $0.a.1)) * 16093.44).rounded()) })
        put(roads.indices.map { UInt32($0 + 1) }); put(roads.map(\.flags.rawValue))
        put(roads.map(\.surface.rawValue)); put(roads.map(\.kind.rawValue)); put(roads.map(\.speed))
        put(roads.indices.map { UInt32($0 + 1) }); put([UInt32](repeating: 0, count: m + 1))
        put(nameStart); put(text + more)
        put(riverName); put(riverStart); put(rLat); put(rLon)
        return try! RoadGraph(blob: d, state: state, dataVersion: "test")
    }

    func router(rules: RoadRules = RoadRules(), hazards: RoadHazards = .unknown, now: Date = Grid.now) -> Router {
        Router(network: RoadNetwork([graph()]), rules: rules, hazards: hazards, now: now)
    }

    /// 2024-04-26 20:00 UTC: 3 PM in Omaha, seasonal roads still closed.
    static let now = Date(timeIntervalSince1970: 1_714_161_600)

    static func storm(_ x: Double, _ y: Double, toward: Double?, mph: Double?, age: TimeInterval = 0, polygon: GeoShape? = nil) -> TrackedStorm {
        TrackedStorm(id: "s", title: "Test storm", source: .typed, points: [p(x, y)], time: now.addingTimeInterval(-age), towardDegrees: toward,
                     speedMPH: mph, polygon: polygon)
    }

    static func xy(_ g: GeoPoint) -> (x: Double, y: Double) { ((g.lon - lon0) / dLon, (g.lat - lat0) / dLat) }
}

enum Fixtures {
    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")))
    }

    /// Real radar storms over the Plains and Midwest, cut from NOAA's archived ProbSevere files: at least 20% severe or 5%
    /// tornado, with their outlines. Every 10 minutes of April 26-27, 2024, or 23:00 UTC on the 12 busiest days of April to July 2026.
    static func outlines(_ name: String) throws -> [(time: Date, storms: [TrackedStorm])] {
        struct File: Decodable { var time: Double; var cells: [Cell] }
        struct Cell: Decodable { var id: String; var ps: Double, pt: Double, e: Double, s: Double; var ring: [[Double]] }
        return try JSONDecoder().decode([File].self, from: data(name)).map { f in
            let time = Date(timeIntervalSince1970: f.time)
            return (time, f.cells.compactMap { c in
                // Meters per second toward the east and the south.
                let mph = hypot(c.e, c.s) * 2.23694, toward = Geo.normalizeDegrees(atan2(c.e, -c.s) * 180 / .pi)
                return TrackedStorm.radar(id: "radar-\(c.id)", title: "Radar storm", outline: c.ring.map { GeoPoint(lat: $0[1], lon: $0[0]) }, time: time,
                                          towardDegrees: mph < 1 ? nil : toward, speedMPH: mph, tornado: c.pt >= 20)
            })
        }
    }

    /// Real NWS tornado warnings and their updates: Omaha/Valley, April 26-27, 2024, and Grand Forks, June 20-21, 2025
    /// (from Iowa State's archive; the story text is left out).
    static func warnings() throws -> [WeatherAlert] {
        String(decoding: try data("tornado-warnings.txt"), as: UTF8.self).components(separatedBy: "\u{3}").flatMap(NWSTextProduct.parse)
    }
}
