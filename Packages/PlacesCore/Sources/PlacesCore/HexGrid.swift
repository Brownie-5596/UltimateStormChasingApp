import Foundation
import StormRadioCore

/// The chaseability hexagons, the same formulas as data/pipelines/places/hexgrid.py: pointy-top hexagons 2 km from
/// middle to corner on a flat map centered on 44° N, 100° W. `testSameIdsAsThePipeline` checks that they agree.
public enum HexGrid {
    static let size = 2.0, lat0 = 44.0, lon0 = -100.0
    static let kx = cos(44.0 * .pi / 180) * 111.320, ky = 110.574
    static let sq3 = 3.0.squareRoot()

    public static func cell(_ p: GeoPoint) -> Int {
        let x = (p.lon - lon0) * kx, y = (p.lat - lat0) * ky
        let q = (sq3 / 3 * x - y / 3) / size, r = (2 / 3 * y) / size, s = -q - r
        var rq = floor(q + 0.5), rr = floor(r + 0.5)
        let rs = floor(s + 0.5)
        let dq = abs(rq - q), dr = abs(rr - r), ds = abs(rs - s)
        if dq > dr && dq > ds { rq = -rr - rs } else if dr > ds { rr = -rq - rs }
        return (Int(rq) + 1000) * 2000 + Int(rr) + 1000
    }

    public static func center(_ id: Int) -> GeoPoint {
        let q = Double(id / 2000 - 1000), r = Double(id % 2000 - 1000)
        return GeoPoint(lat: size * 1.5 * r / ky + lat0, lon: size * sq3 * (q + r / 2) / kx + lon0)
    }

    /// The hexagons a line of points passes through (points closer than a hexagon apart, as a driven track is).
    public static func cells(along line: [GeoPoint]) -> Set<Int> {
        var out = Set(line.map(cell))
        for (a, b) in zip(line, line.dropFirst()) {
            let steps = Int(Geo.distanceMiles(a, b) / 0.5)
            guard steps > 1, steps < 1000 else { continue }
            for k in 1..<steps {
                let f = Double(k) / Double(steps)
                out.insert(cell(GeoPoint(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f)))
            }
        }
        return out
    }
}
