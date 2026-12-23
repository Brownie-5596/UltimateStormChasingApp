import Foundation
import StormRadioCore

/// One NOAA/CIMSS ProbSevere v3 storm object.
public struct ProbSevereCell: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var probSevere: Double
    public var probTor: Double
    public var probHail: Double
    public var probWind: Double
    /// Inches
    public var mesh: Double?
    /// Lightning flashes per minute
    public var flashRate: Double?
    public var flashDensity: Double?
    public var mlCAPE: Double?
    public var srh01: Double?
    public var ebShear: Double?
    public var outline: [GeoPoint]
    public var center: GeoPoint
    /// Motion toward (knots), from MOTION_EAST / MOTION_SOUTH (m/s), when given.
    public var motion: WindVector?

    /// Heading the storm moves toward, degrees.
    public var headingDegrees: Double? { motion.flatMap { $0.speed > 1 ? $0.towardDirection : nil } }
    public var speedMph: Double? { motion.map { $0.speed * Geo.mphPerKnot } }
}

public struct ProbSevereSnapshot: Codable, Hashable, Sendable {
    public var valid: Date?
    public var cells: [ProbSevereCell]
}

public enum ProbSevere {
    /// Directory listing of the operational feed (newest file is taken from it).
    public static let listingURL = URL(string: "https://mrms.ncep.noaa.gov/ProbSevere/PROBSEVERE/")!
    /// Backup source (same objects, through CIMSS RealEarth).
    public static let realEarthURL = URL(string: "https://realearth.ssec.wisc.edu/api/shapes?products=PROBSEVEREV3")!

    /// The newest `MRMS_PROBSEVERE_YYYYMMDD_HHMMSS.json` in the listing.
    public static func latestFile(inListing data: Data) -> URL? {
        guard let html = String(data: data, encoding: .utf8) else { return nil }
        var best: String?
        var search = html[...]
        while let r = search.range(of: "MRMS_PROBSEVERE_") {
            let rest = search[r.lowerBound...]
            let name = String(rest.prefix(while: { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }))
            if name.hasSuffix(".json"), name > (best ?? "") { best = name }
            search = search[r.upperBound...]
        }
        return best.map { listingURL.appendingPathComponent($0) }
    }

    public static func parse(_ data: Data) throws -> ProbSevereSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else { throw DashboardParseError.format("ProbSevere") }
        let valid = (root["validTime"] as? String).flatMap { s in
            DashboardDates.utc(String(s.prefix(15)), format: "yyyyMMdd_HHmmss")
        }
        let cells: [ProbSevereCell] = features.compactMap { f in
            guard let props = f["properties"] as? [String: Any],
                  let geom = f["geometry"] as? [String: Any],
                  let rings = geom["coordinates"] as? [[[Any]]], let ring = rings.first else { return nil }
            let outline = ring.compactMap { c -> GeoPoint? in
                guard c.count >= 2, let lon = num(c[0]), let lat = num(c[1]) else { return nil }
                return GeoPoint(lat: lat, lon: lon)
            }
            guard outline.count >= 3 else { return nil }
            var motion: WindVector?
            if let e = num(props["MOTION_EAST"]), let s = num(props["MOTION_SOUTH"]) {
                motion = WindVector(u: e * WindVector.knotsPerMS, v: -s * WindVector.knotsPerMS)
            }
            let id = (props["ID"] as? String) ?? num(props["ID"]).map { String(Int($0)) } ?? UUID().uuidString
            return ProbSevereCell(id: id, probSevere: num(props["ProbSevere"]) ?? 0, probTor: num(props["ProbTor"]) ?? 0,
                                  probHail: num(props["ProbHail"]) ?? 0, probWind: num(props["ProbWind"]) ?? 0,
                                  mesh: num(props["MESH"]), flashRate: num(props["FLASH_RATE"]),
                                  flashDensity: num(props["FLASH_DENSITY"]), mlCAPE: num(props["MLCAPE"]),
                                  srh01: num(props["SRH01KM"]), ebShear: num(props["EBSHEAR"]),
                                  outline: outline, center: middle(of: outline), motion: motion)
        }
        return ProbSevereSnapshot(valid: valid, cells: cells)
    }

    /// The middle of a storm's outline, by area. (The file's own MLAT/MLON can't be used: its longitude is cut to whole
    /// degrees, up to 55 miles off.) A bent storm's middle can fall outside it: then the nearest place on its edge.
    static func middle(of outline: [GeoPoint]) -> GeoPoint {
        let shape = GeoShape(ring: outline)
        guard let c = Geo.centroid(shape) else { return outline[0] }
        return Geo.distance(from: c, to: shape)?.nearest ?? c
    }

    /// A cell's position relative to you.
    public struct Nearby: Hashable, Sendable {
        public var cell: ProbSevereCell
        public var miles: Double
        /// Bearing from you to the storm, degrees.
        public var bearing: Double
        /// Minutes until the storm's path passes closest to you, and how close (if it's moving toward you).
        public var closestMinutes: Double?
        public var closestMiles: Double?
    }

    /// Cells within `miles`, strongest threat first (ProbTor counts double).
    public static func nearby(_ cells: [ProbSevereCell], to p: GeoPoint, within miles: Double = 150) -> [Nearby] {
        cells.compactMap { c in
            let d = Geo.distanceMiles(p, c.center)
            guard d <= miles else { return nil }
            var closestMin: Double?, closestMi: Double?
            if let m = c.motion, m.speed > 2 {
                // Flat-earth closest approach in miles.
                let xy = Geo.project(c.center, origin: p)
                let vx = m.u * Geo.mphPerKnot, vy = m.v * Geo.mphPerKnot   // mph
                let t = -(xy.x * vx + xy.y * vy) / (vx * vx + vy * vy)       // hours
                if t > 0 && t < 3 {
                    let cx = xy.x + vx * t, cy = xy.y + vy * t
                    closestMin = t * 60
                    closestMi = (cx * cx + cy * cy).squareRoot()
                }
            }
            return Nearby(cell: c, miles: d, bearing: Geo.bearing(from: p, to: c.center),
                          closestMinutes: closestMin, closestMiles: closestMi)
        }
        .sorted { ($0.cell.probSevere + $0.cell.probTor) > ($1.cell.probSevere + $1.cell.probTor) }
    }
}
