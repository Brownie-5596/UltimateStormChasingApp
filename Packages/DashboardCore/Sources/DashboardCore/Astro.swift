import Foundation
import StormRadioCore

// Sun, moon and Galactic Center positions. The moon formulas are a port of suncalc.js
// (https://github.com/mourner/suncalc, BSD-2-Clause, (c) 2011-2015 Vladimir Agafonkin), accurate to a fraction of a
// degree, which is plenty for planning a photo.

/// Where something is in the sky. Azimuth is a compass bearing (0 = north, 90 = east); altitude in degrees.
public struct SkyPosition: Codable, Hashable, Sendable {
    public var azimuth: Double
    public var altitude: Double
}

public struct MoonInfo: Codable, Hashable, Sendable {
    public var position: SkyPosition
    /// 0…1 lit
    public var illumination: Double
    /// 0 new, 0.25 first quarter, 0.5 full, 0.75 last quarter
    public var phase: Double

    public var phaseName: String {
        switch phase {
        case ..<0.03, 0.97...: return "New moon"
        case ..<0.22: return "Waxing crescent"
        case ..<0.28: return "First quarter"
        case ..<0.47: return "Waxing gibbous"
        case ..<0.53: return "Full moon"
        case ..<0.72: return "Waning gibbous"
        case ..<0.78: return "Last quarter"
        default: return "Waning crescent"
        }
    }
}

public enum Astro {
    static let rad = Double.pi / 180
    static let dayMs = 86_400.0
    static let j1970 = 2440588.0
    static let j2000 = 2451545.0
    static let e = rad * 23.4397

    static func toDays(_ d: Date) -> Double { d.timeIntervalSince1970 / dayMs - 0.5 + j1970 - j2000 }

    static func rightAscension(_ l: Double, _ b: Double) -> Double { atan2(sin(l) * cos(e) - tan(b) * sin(e), cos(l)) }
    static func declination(_ l: Double, _ b: Double) -> Double { asin(sin(b) * cos(e) + cos(b) * sin(e) * sin(l)) }
    static func siderealTime(_ d: Double, _ lw: Double) -> Double { rad * (280.16 + 360.9856235 * d) - lw }
    static func altitude(_ h: Double, _ phi: Double, _ dec: Double) -> Double {
        asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(h))
    }
    /// From south, westward (suncalc) → compass degrees.
    static func compassAzimuth(_ h: Double, _ phi: Double, _ dec: Double) -> Double {
        let a = atan2(sin(h), cos(h) * sin(phi) - tan(dec) * cos(phi))
        return Geo.normalizeDegrees(a / rad + 180)
    }
    static func refraction(_ h0: Double) -> Double {
        let h = max(h0, 0)
        return 0.0002967 / tan(h + 0.00312536 / (h + 0.08901179))
    }

    static func sunCoords(_ d: Double) -> (dec: Double, ra: Double) {
        let m = rad * (357.5291 + 0.98560028 * d)
        let c = rad * (1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m))
        let l = m + c + rad * 102.9372 + .pi
        return (declination(l, 0), rightAscension(l, 0))
    }

    static func moonCoords(_ d: Double) -> (ra: Double, dec: Double, dist: Double) {
        let l0 = rad * (218.316 + 13.176396 * d)
        let m = rad * (134.963 + 13.064993 * d)
        let f = rad * (93.272 + 13.229350 * d)
        let l = l0 + rad * 6.289 * sin(m)
        let b = rad * 5.128 * sin(f)
        return (rightAscension(l, b), declination(l, b), 385_001 - 20_905 * cos(m))
    }

    /// The sun's position (no refraction; within about a degree near the horizon).
    public static func sun(_ date: Date, at p: GeoPoint) -> SkyPosition {
        let lw = rad * -p.lon, phi = rad * p.lat, d = toDays(date)
        let c = sunCoords(d)
        let h = siderealTime(d, lw) - c.ra
        return SkyPosition(azimuth: compassAzimuth(h, phi, c.dec), altitude: altitude(h, phi, c.dec) / rad)
    }

    public static func moon(_ date: Date, at p: GeoPoint) -> MoonInfo {
        let lw = rad * -p.lon, phi = rad * p.lat, d = toDays(date)
        let c = moonCoords(d)
        let h = siderealTime(d, lw) - c.ra
        var alt = altitude(h, phi, c.dec)
        alt += refraction(alt)
        let s = sunCoords(d)
        let sdist = 149_598_000.0
        let ph = acos(sin(s.dec) * sin(c.dec) + cos(s.dec) * cos(c.dec) * cos(s.ra - c.ra))
        let inc = atan2(sdist * sin(ph), c.dist - sdist * cos(ph))
        let angle = atan2(cos(s.dec) * sin(s.ra - c.ra), sin(s.dec) * cos(c.dec) - cos(s.dec) * sin(c.dec) * cos(s.ra - c.ra))
        return MoonInfo(position: SkyPosition(azimuth: compassAzimuth(h, phi, c.dec), altitude: alt / rad),
                        illumination: (1 + cos(inc)) / 2,
                        phase: 0.5 + 0.5 * inc * (angle < 0 ? -1 : 1) / .pi)
    }

    /// Galactic Center (Sagittarius A*, RA 17h45m40s, Dec −29.008°, J2000): the bright core of the Milky Way.
    public static func galacticCenter(_ date: Date, at p: GeoPoint) -> SkyPosition {
        let ra = rad * 266.4167, dec = rad * -29.0078
        let lw = rad * -p.lon, phi = rad * p.lat, d = toDays(date)
        let h = siderealTime(d, lw) - ra
        return SkyPosition(azimuth: compassAzimuth(h, phi, dec), altitude: altitude(h, phi, dec) / rad)
    }

    /// Times between `start` and `end` when `altitude(t)` crosses `threshold` (rising = going above).
    /// Scans every `step` seconds, then narrows each crossing to about 30 s.
    public static func crossings(from start: Date, to end: Date, step: TimeInterval = 600, threshold: Double,
                                 altitude f: (Date) -> Double) -> [(time: Date, rising: Bool)] {
        var out: [(Date, Bool)] = []
        var t0 = start
        var a0 = f(t0) - threshold
        while t0 < end {
            let t1 = min(t0.addingTimeInterval(step), end)
            let a1 = f(t1) - threshold
            if (a0 < 0) != (a1 < 0) {
                var lo = t0, hi = t1, alo = a0
                while hi.timeIntervalSince(lo) > 30 {
                    let mid = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
                    let am = f(mid) - threshold
                    if (am < 0) == (alo < 0) { lo = mid; alo = am } else { hi = mid }
                }
                out.append((lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2), a1 >= 0))
            }
            t0 = t1
            a0 = a1
        }
        return out
    }

    public static func moonRiseSet(from start: Date, hours: Double = 24, at p: GeoPoint) -> (rise: Date?, set: Date?) {
        let c = crossings(from: start, to: start.addingTimeInterval(hours * 3600), threshold: 0.133) { moon($0, at: p).position.altitude }
        return (c.first { $0.rising }?.time, c.first { !$0.rising }?.time)
    }
}

// MARK: - Milky Way planner

/// One night's Milky Way core window.
public struct MilkyWayNight: Codable, Hashable, Sendable {
    /// Astronomical dusk and dawn (sun 18° down); nil in summer far north when it never gets fully dark.
    public var dark: Date?
    public var dawn: Date?
    public var moonRise: Date?
    public var moonSet: Date?
    public var moonIllumination: Double
    public var moonPhaseName: String
    /// Highest the core gets while it's dark tonight (degrees), nil if it stays below the horizon all night.
    public var coreMaxAltitude: Double?
    /// Best moment: highest core with no moon (or a thin one) while dark.
    public var best: Date?
    public var bestAzimuth: Double?
    public var bestAltitude: Double?
    /// Stretches when the core is up (≥ `minAltitude`), it's dark and the moon is down or under 30 % lit.
    public var windows: [DateInterval]
    /// Highest the core ever gets at this latitude (90 − latitude − 29°).
    public var latitudeLimit: Double

    public var verdict: String {
        if windows.isEmpty {
            if coreMaxAltitude == nil { return "The core stays below the horizon during darkness tonight." }
            return "The core is up while it's dark, but the moon washes it out."
        }
        return "Good window tonight."
    }
}

public enum MilkyWay {
    /// Plans the night that starts on `date`'s evening (scan from 12:00 local noon for 24 hours).
    public static func plan(night start: Date, at p: GeoPoint, minAltitude: Double = 8) -> MilkyWayNight {
        let end = start.addingTimeInterval(24 * 3600)
        let sunX = Astro.crossings(from: start, to: end, threshold: -18) { Astro.sun($0, at: p).altitude }
        let dark = sunX.first { !$0.rising }?.time
        let dawn = sunX.first { $0.rising && $0.time > (dark ?? start) }?.time
        let moonRS = Astro.moonRiseSet(from: start, hours: 24, at: p)
        let moonNow = Astro.moon(dark ?? start, at: p)
        var windows: [DateInterval] = []
        var coreMax: Double?
        var best: (Date, SkyPosition)?
        if let dark, let dawn, dawn > dark {
            var t = dark
            var open: Date?
            while t <= dawn {
                let gc = Astro.galacticCenter(t, at: p)
                let moon = Astro.moon(t, at: p)
                if gc.altitude > 0 { coreMax = max(coreMax ?? -90, gc.altitude) }
                let moonOK = moon.position.altitude < 0 || moon.illumination < 0.3
                let good = gc.altitude >= minAltitude && moonOK
                if good {
                    if open == nil { open = t }
                    if best == nil || gc.altitude > best!.1.altitude { best = (t, gc) }
                } else if let o = open {
                    windows.append(DateInterval(start: o, end: t))
                    open = nil
                }
                t = t.addingTimeInterval(300)
            }
            if let o = open { windows.append(DateInterval(start: o, end: dawn)) }
        }
        return MilkyWayNight(dark: dark, dawn: dawn, moonRise: moonRS.rise, moonSet: moonRS.set,
                             moonIllumination: moonNow.illumination, moonPhaseName: moonNow.phaseName,
                             coreMaxAltitude: coreMax, best: best?.0, bestAzimuth: best?.1.azimuth,
                             bestAltitude: best?.1.altitude, windows: windows,
                             latitudeLimit: 90 - abs(p.lat) - 29.0078)
    }
}
