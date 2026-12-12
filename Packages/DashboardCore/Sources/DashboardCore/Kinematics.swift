import Foundation
import StormRadioCore

/// A wind as east (u) and north (v) components, knots.
public struct WindVector: Codable, Hashable, Sendable {
    public var u: Double
    public var v: Double

    public init(u: Double, v: Double) {
        self.u = u
        self.v = v
    }

    /// From a meteorological direction (where the wind comes from) and a speed.
    public init(fromDirection d: Double, speed s: Double) {
        let r = d * .pi / 180
        u = -s * sin(r)
        v = -s * cos(r)
    }

    public var speed: Double { (u * u + v * v).squareRoot() }

    /// Where the wind (or storm) comes from, degrees.
    public var fromDirection: Double {
        guard speed > 0.01 else { return 0 }
        return Geo.normalizeDegrees(atan2(-u, -v) * 180 / .pi)
    }

    /// Where it is heading, degrees (storm motion "toward").
    public var towardDirection: Double { Geo.normalizeDegrees(fromDirection + 180) }

    public static func + (a: WindVector, b: WindVector) -> WindVector { WindVector(u: a.u + b.u, v: a.v + b.v) }
    public static func - (a: WindVector, b: WindVector) -> WindVector { WindVector(u: a.u - b.u, v: a.v - b.v) }
    public static func * (a: WindVector, k: Double) -> WindVector { WindVector(u: a.u * k, v: a.v * k) }

    static let knotsPerMS = 1.943844
}

public struct WindLevel: Codable, Hashable, Sendable {
    /// m above ground
    public var heightAGL: Double
    public var wind: WindVector

    public init(heightAGL: Double, wind: WindVector) {
        self.heightAGL = heightAGL
        self.wind = wind
    }
}

/// Storm motion estimate.
public struct StormMotion: Codable, Hashable, Sendable {
    public var rightMover: WindVector
    public var leftMover: WindVector
    public var meanWind: WindVector
}

/// Winds by height above ground, lowest first, with the usual shear numbers.
public struct WindProfile: Codable, Hashable, Sendable {
    public var levels: [WindLevel]

    public init(_ levels: [WindLevel]) {
        var seen = Set<Double>()
        self.levels = levels.filter { $0.heightAGL >= 0 }.sorted { $0.heightAGL < $1.heightAGL }
            .filter { seen.insert(($0.heightAGL).rounded()).inserted }
    }

    public var isEmpty: Bool { levels.isEmpty }
    public var top: Double { levels.last?.heightAGL ?? 0 }
    public var bottom: Double { levels.first?.heightAGL ?? 0 }

    /// The profile reaches from near the ground (≤ `nearGround` m) to at least `h` m.
    public func covers(_ h: Double, nearGround: Double = 500) -> Bool { !levels.isEmpty && bottom <= nearGround && top >= h - 1 }

    /// Wind at a height (linear), clamped to the lowest level below it.
    public func wind(at h: Double) -> WindVector? {
        guard let first = levels.first, let last = levels.last else { return nil }
        if h <= first.heightAGL { return first.wind }
        if h >= last.heightAGL { return h - last.heightAGL < 1 ? last.wind : nil }
        for i in 1..<levels.count where levels[i].heightAGL >= h {
            let a = levels[i - 1], b = levels[i]
            let f = (h - a.heightAGL) / max(b.heightAGL - a.heightAGL, 1e-6)
            return a.wind + (b.wind - a.wind) * f
        }
        return nil
    }

    /// Mean wind of a layer (height-weighted, 100 m samples).
    public func meanWind(from z0: Double, to z1: Double) -> WindVector? {
        var sum = WindVector(u: 0, v: 0), n = 0.0
        var z = z0
        while z <= z1 + 0.01 {
            guard let w = wind(at: z) else { return nil }
            sum = sum + w
            n += 1
            z += 100
        }
        return n > 0 ? sum * (1 / n) : nil
    }

    /// Bulk shear (knots) between the lowest level and `h` m.
    public func bulkShear(to h: Double, from z0: Double = 0) -> Double? {
        guard covers(h), let a = wind(at: z0), let b = wind(at: h) else { return nil }
        return (b - a).speed
    }

    /// Bunkers (2000) internal dynamics storm motion: 7.5 m/s off the 0–6 km mean wind, right of the shear.
    public var bunkers: StormMotion? {
        guard covers(6000), let mean = meanWind(from: 0, to: 6000),
              let low = meanWind(from: 0, to: 500), let high = meanWind(from: 5500, to: 6000) else { return nil }
        let shear = high - low
        let s = shear.speed
        guard s > 0.1 else { return StormMotion(rightMover: mean, leftMover: mean, meanWind: mean) }
        let d = 7.5 * WindVector.knotsPerMS
        let perp = WindVector(u: shear.v / s, v: -shear.u / s)
        return StormMotion(rightMover: mean + perp * d, leftMover: mean - perp * d, meanWind: mean)
    }

    /// Storm-relative helicity (m²/s²) from the ground to `h` m for a storm motion (knots).
    public func srh(to h: Double, storm: WindVector) -> Double? {
        guard covers(h) else { return nil }
        var heights = [0.0] + levels.map(\.heightAGL).filter { $0 > 0 && $0 < h } + [h]
        heights = Array(Set(heights)).sorted()
        let k = 1 / WindVector.knotsPerMS
        var total = 0.0
        for i in 1..<heights.count {
            guard let a = wind(at: heights[i - 1]), let b = wind(at: heights[i]) else { return nil }
            let ua = (a.u - storm.u) * k, va = (a.v - storm.v) * k
            let ub = (b.u - storm.u) * k, vb = (b.v - storm.v) * k
            total += ub * va - ua * vb
        }
        return total
    }

    /// The everyday numbers: shear 0–1/0–3/0–6 km, SRH 0–1/0–3 km for the right mover, Bunkers motion.
    public var summary: KinematicSummary {
        let motion = bunkers
        return KinematicSummary(
            shear01: bulkShear(to: 1000), shear03: bulkShear(to: 3000), shear06: bulkShear(to: 6000),
            srh01: motion.flatMap { srh(to: 1000, storm: $0.rightMover) },
            srh03: motion.flatMap { srh(to: 3000, storm: $0.rightMover) },
            motion: motion, top: top, bottom: bottom)
    }
}

public struct KinematicSummary: Codable, Hashable, Sendable {
    public var shear01: Double?
    public var shear03: Double?
    public var shear06: Double?
    public var srh01: Double?
    public var srh03: Double?
    public var motion: StormMotion?
    /// m above ground covered by the winds
    public var top: Double
    public var bottom: Double
}

// MARK: - Composite indices (Thompson et al. 2003/2012 fixed-layer versions)

public enum Composites {
    /// Significant tornado parameter, fixed layer: (sbCAPE/1500)(2000−LCL)/1000 (SRH1/150)(shear6/20 m/s).
    public static func stp(sbCAPE: Double, lclHeight: Double, srh01: Double, shear06Knots: Double) -> Double {
        let shear = shear06Knots / WindVector.knotsPerMS
        let lclTerm = lclHeight < 1000 ? 1 : (lclHeight > 2000 ? 0 : (2000 - lclHeight) / 1000)
        let shearTerm = shear < 12.5 ? 0 : min(shear, 30) / 20
        return max(0, sbCAPE / 1500 * lclTerm * srh01 / 150 * shearTerm)
    }

    /// Supercell composite using MU CAPE, 0–3 km SRH and 0–6 km shear (a stand-in for the effective layer).
    public static func scp(muCAPE: Double, srh03: Double, shear06Knots: Double) -> Double {
        let shear = shear06Knots / WindVector.knotsPerMS
        let shearTerm = shear < 10 ? 0 : min(shear, 20) / 20
        return max(0, muCAPE / 1000 * srh03 / 50 * shearTerm)
    }
}
