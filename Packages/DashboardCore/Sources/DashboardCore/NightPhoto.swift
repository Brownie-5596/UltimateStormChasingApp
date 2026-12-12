import Foundation
import StormRadioCore

// MARK: - Sprite finder

/// A group of storms close together (an MCS or line), treated as one sprite target.
public struct StormComplex: Hashable, Identifiable, Sendable {
    public var id: String
    public var cells: [ProbSevereCell]
    public var center: GeoPoint
    /// Total lightning (flashes per minute) of the cells.
    public var flashRate: Double
}

public struct SpriteTarget: Hashable, Identifiable, Sendable {
    public var id: String { complex.id }
    public var complex: StormComplex
    public var miles: Double
    /// Compass bearing to aim, degrees.
    public var bearing: Double
    /// Aim this high (degrees above the horizon): sprite bottoms (~50 km), bright bodies (~70 km), tops (~90 km).
    public var aimLow: Double
    public var aimMid: Double
    public var aimHigh: Double
    /// The anvil (~15 km up) reaches this high, so aim above it.
    public var anvilTop: Double
    /// 0…100, higher is better.
    public var score: Double
    public var notes: [String]
}

public struct SpriteConditions: Hashable, Sendable {
    public var sunAltitude: Double
    public var moon: MoonInfo
    public var isDark: Bool { sunAltitude < -12 }

    public init(sunAltitude: Double, moon: MoonInfo) {
        self.sunAltitude = sunAltitude
        self.moon = moon
    }

    public var summary: String {
        var s = sunAltitude < -18 ? "Fully dark" : (sunAltitude < -12 ? "Dark enough" : "Too bright: wait for darkness")
        if moon.position.altitude > 0 {
            s += ". \(moon.phaseName), \(Int((moon.illumination * 100).rounded()))% lit and up"
        } else {
            s += ". Moon down"
        }
        return s + "."
    }
}

public enum SpriteFinder {
    public static let earthRadiusKm = 6371.0

    /// Elevation angle (degrees) of something `heightKm` above a point `distanceKm` away along the ground
    /// (spherical Earth, no refraction).
    public static func elevationAngle(distanceKm d: Double, heightKm h: Double) -> Double {
        let r = earthRadiusKm, a = d / r
        return atan2(cos(a) - r / (r + h), sin(a)) * 180 / .pi
    }

    /// Joins cells within `linkMiles` of each other into complexes.
    public static func complexes(_ cells: [ProbSevereCell], linkMiles: Double = 40) -> [StormComplex] {
        var groups: [[ProbSevereCell]] = []
        for c in cells {
            let touching = groups.indices.filter { g in groups[g].contains { Geo.distanceMiles($0.center, c.center) <= linkMiles } }
            if touching.isEmpty {
                groups.append([c])
            } else {
                var merged = [c]
                for g in touching.reversed() { merged += groups.remove(at: g) }
                groups.append(merged)
            }
        }
        return groups.map { g in
            let w = g.map { max($0.flashRate ?? 0, 0.1) }
            let total = w.reduce(0, +)
            let lat = zip(g, w).map { $0.center.lat * $1 }.reduce(0, +) / total
            let lon = zip(g, w).map { $0.center.lon * $1 }.reduce(0, +) / total
            return StormComplex(id: g.map(\.id).sorted().joined(separator: "+"), cells: g,
                                center: GeoPoint(lat: lat, lon: lon), flashRate: g.compactMap(\.flashRate).reduce(0, +))
        }
    }

    /// Storm complexes `minMiles`…`maxMiles` away, best first. Sprites come mostly from big, lightning-heavy
    /// storm systems (positive strikes in the trailing rain area), so lightning counts most.
    public static func targets(cells: [ProbSevereCell], from you: GeoPoint, minMiles: Double = 100, maxMiles: Double = 300,
                               conditions: SpriteConditions) -> [SpriteTarget] {
        complexes(cells).compactMap { cx in
            let miles = Geo.distanceMiles(you, cx.center)
            guard miles >= minMiles * 0.8, miles <= maxMiles * 1.1 else { return nil }
            let km = miles * Geo.kmPerMile
            var notes: [String] = []
            var score = min(60, cx.flashRate * 2)                         // 30 fl/min → 60
            score += min(15, Double(cx.cells.count) * 3)                   // bigger systems
            if miles >= 125 && miles <= 250 { score += 15 } else { score += 5; notes.append(miles < 125 ? "A bit close: the anvil may block the view" : "Far: sprites will be small and low") }
            if !conditions.isDark { score -= 30; notes.append("Not dark yet") }
            if conditions.moon.position.altitude > 0 {
                score -= 15 * conditions.moon.illumination
                let moonGap = abs(Geo.normalizeDegrees(conditions.moon.position.azimuth - Geo.bearing(from: you, to: cx.center) + 180) - 180)
                if moonGap < 40 && conditions.moon.illumination > 0.3 { score -= 10; notes.append("The moon is in the same part of the sky") }
            }
            if cx.flashRate < 5 { notes.append("Not much lightning yet") }
            return SpriteTarget(complex: cx, miles: miles, bearing: Geo.bearing(from: you, to: cx.center),
                                aimLow: elevationAngle(distanceKm: km, heightKm: 50),
                                aimMid: elevationAngle(distanceKm: km, heightKm: 70),
                                aimHigh: elevationAngle(distanceKm: km, heightKm: 90),
                                anvilTop: elevationAngle(distanceKm: km, heightKm: 15),
                                score: max(0, min(100, score)), notes: notes)
        }
        .sorted { $0.score > $1.score }
    }

    /// Points along the line of sight (for the clear-sky check), skipping the ends.
    public static func sightline(from a: GeoPoint, to b: GeoPoint, count: Int = 5) -> [GeoPoint] {
        let miles = Geo.distanceMiles(a, b), bearing = Geo.bearing(from: a, to: b)
        return (1...count).map { i in Geo.destination(from: a, bearingDegrees: bearing, miles: miles * Double(i) / Double(count + 1)) }
    }

    public enum Sightline: String, Sendable {
        case clear, partly, blocked, unknown

        public var text: String {
            switch self {
            case .clear: return "Sky looks clear between you and the storm"
            case .partly: return "Some cloud tops in the way"
            case .blocked: return "Cloud tops block the view"
            case .unknown: return "Clear-sky check not available"
            }
        }
    }

    /// Infrared brightness temperatures (K) along the line: warm (≥ 260 K at night) means little cloud.
    /// A rough rule, not a cloud mask.
    public static func sightline(temperaturesK t: [Double]) -> Sightline {
        guard !t.isEmpty else { return .unknown }
        let cold = t.filter { $0 < 250 }.count
        let cool = t.filter { $0 < 260 }.count
        if cold >= 2 { return .blocked }
        if cool >= 1 { return .partly }
        return .clear
    }
}

// MARK: - Structure light

public struct StructureLight: Hashable, Sendable {
    public var sun: SkyPosition
    /// Which side of the storm faces the sun (compass degrees from the storm).
    public var litSide: Double
    /// Look toward this bearing for front-lit structure (sun at your back).
    public var lookToward: Double
    /// Right flank (updraft / inflow side of a right mover), compass degrees from the storm, if motion is known.
    public var updraftSide: Double?
    /// Your current light on the storm: "front-lit", "side-lit", "backlit", or nil without a storm bearing.
    public var current: String?
    public var goldenHour: Bool
    public var advice: [String]
}

public enum StructureLightPlanner {
    /// - Parameters:
    ///   - stormBearing: bearing from you to the storm, if you have one picked.
    ///   - stormHeading: direction the storm moves toward.
    public static func plan(sun: SkyPosition, stormBearing: Double?, stormHeading: Double?) -> StructureLight {
        let lit = Geo.normalizeDegrees(sun.azimuth)
        let look = Geo.normalizeDegrees(sun.azimuth + 180)
        let updraft = stormHeading.map { Geo.normalizeDegrees($0 + 110) }
        var advice: [String] = []
        let golden = sun.altitude > -4 && sun.altitude < 12
        if sun.altitude < -6 {
            advice.append("The sun is down: no direct light on the storm. Lightning and town lights only.")
        } else {
            advice.append("Light falls on the storm's \(Compass.name(for: lit, style: .sixteen)) side. Get on that side of it and look \(Compass.name(for: look, style: .sixteen)), sun at your back.")
            if golden { advice.append("Golden hour: warm, low light; the base and striations show best now.") }
            if sun.altitude > 45 { advice.append("High sun: flat light. Contrast improves after the sun drops below about 30 degrees.") }
        }
        if let h = stormHeading, sun.altitude >= -6 {
            let pathGap = angleBetween(lit, h)
            if pathGap < 60 {
                advice.append("The sunny side is also where the storm is headed: keep an escape route and don't sit in its path.")
            }
            if let u = updraft {
                let gap = angleBetween(lit, u)
                if gap < 60 {
                    advice.append("The updraft side (right flank, \(Compass.name(for: u, style: .sixteen))) faces the sun: the best structure light you can get.")
                } else if gap > 120 {
                    advice.append("The updraft side (\(Compass.name(for: u, style: .sixteen))) is in shadow: expect a backlit, silhouetted base from there.")
                }
            }
        }
        var current: String?
        if let b = stormBearing {
            let gap = angleBetween(b, sun.azimuth)   // 0 = the sun is behind the storm
            current = gap < 60 ? "backlit" : (gap < 120 ? "side-lit" : "front-lit")
        }
        return StructureLight(sun: sun, litSide: lit, lookToward: look, updraftSide: updraft, current: current,
                              goldenHour: golden, advice: advice)
    }

    static func angleBetween(_ a: Double, _ b: Double) -> Double {
        abs(Geo.normalizeDegrees(a - b + 180) - 180)
    }
}

// MARK: - Post-storm sky

public enum SkyHintKind: String, Codable, Sendable {
    case rainbow, mammatus, sunsetLight, crepuscular
}

public struct SkyHint: Hashable, Identifiable, Sendable {
    public var id: String { kind.rawValue }
    public var kind: SkyHintKind
    /// 0…1
    public var likelihood: Double
    public var title: String
    public var detail: String
    public var lookToward: Double?
    /// Degrees above the horizon to look (top of a rainbow), if useful.
    public var lookUp: Double?

    public var likelihoodText: String { likelihood >= 0.66 ? "Likely" : (likelihood >= 0.33 ? "Possible" : "Unlikely") }
}

public enum PostStormSky {
    /// Hints for a storm at `stormBearing`/`stormMiles` from you, moving toward `stormHeading`.
    public static func hints(sun: SkyPosition, minutesToSunset: Double?, stormBearing: Double, stormMiles: Double,
                             stormHeading: Double?, strongStorm: Bool) -> [SkyHint] {
        var out: [SkyHint] = []
        let antiSun = Geo.normalizeDegrees(sun.azimuth + 180)
        let departing = stormHeading.map { StructureLightPlanner.angleBetween($0, stormBearing) < 90 } ?? true
        let rainOnAntiSun = StructureLightPlanner.angleBetween(stormBearing, antiSun) < 50

        // Rainbow: sun below 42°, rain opposite the sun, you in the clear behind the storm.
        if sun.altitude > 0 && sun.altitude < 42 && rainOnAntiSun && stormMiles < 40 {
            var l = 0.45
            if departing { l += 0.25 }
            if sun.altitude < 20 { l += 0.15 }
            out.append(SkyHint(kind: .rainbow, likelihood: min(1, l), title: "Rainbow",
                               detail: "Rain is opposite the sun. Look \(Compass.name(for: antiSun, style: .sixteen)); the top of the bow will be about \(Int((42 - sun.altitude).rounded()))° up.",
                               lookToward: antiSun, lookUp: 42 - sun.altitude))
        }
        // Mammatus: under the back edge of a departing strong storm's anvil, best in low sun.
        if departing && stormMiles >= 5 && stormMiles <= 60 {
            var l = strongStorm ? 0.45 : 0.25
            if sun.altitude > -6 && sun.altitude < 15 { l += 0.25 }
            out.append(SkyHint(kind: .mammatus, likelihood: min(1, l), title: "Mammatus",
                               detail: "Look back \(Compass.name(for: stormBearing, style: .sixteen)) at the underside of the anvil as the storm leaves." +
                                   (sun.altitude < 15 && sun.altitude > -6 ? " Low sun will light them from underneath." : ""),
                               lookToward: stormBearing, lookUp: nil))
        }
        // Sunset light on the towers.
        if let m = minutesToSunset, m > -15 && m < 75 {
            let gap = StructureLightPlanner.angleBetween(stormBearing, sun.azimuth)
            if gap > 110 {
                out.append(SkyHint(kind: .sunsetLight, likelihood: m < 40 ? 0.8 : 0.55, title: "Sunset light on the storm",
                                   detail: "The storm is opposite the setting sun: its towers should glow orange and pink. Look \(Compass.name(for: stormBearing, style: .sixteen)).",
                                   lookToward: stormBearing, lookUp: nil))
            } else if gap < 60 {
                out.append(SkyHint(kind: .crepuscular, likelihood: 0.45, title: "Backlit storm and sun rays",
                                   detail: "The sun sets behind the storm: silhouettes and crepuscular rays. Look \(Compass.name(for: stormBearing, style: .sixteen)).",
                                   lookToward: stormBearing, lookUp: nil))
            }
        }
        return out.sorted { $0.likelihood > $1.likelihood }
    }
}

// MARK: - Lightning safety

public enum LightningSafety {
    /// Thunder travels about 1 mile in 5 seconds.
    public static func miles(flashToBangSeconds s: Double) -> Double { s * 343 / 1609.344 }

    /// NWS: if you can hear thunder (within about 10 miles) you are close enough to be struck.
    public static func isClose(miles: Double) -> Bool { miles <= 10 }

    /// Time left before it's safe to go back out (zero when safe), restarting at each close strike.
    public static func remaining(since lastStrike: Date?, minutes: Int = 30, now: Date = Date()) -> TimeInterval {
        guard let lastStrike else { return 0 }
        return max(0, lastStrike.addingTimeInterval(Double(minutes) * 60).timeIntervalSince(now))
    }

    /// "Safe to go back out" / "Stay inside: 12:30 left"
    public static func status(since lastStrike: Date?, minutes: Int = 30, now: Date = Date()) -> String {
        let r = remaining(since: lastStrike, minutes: minutes, now: now)
        guard r > 0 else { return lastStrike == nil ? "No close strikes logged" : "Safe to go back out" }
        let m = Int(r) / 60, s = Int(r) % 60
        return String(format: "Stay in the truck: %d:%02d left", m, s)
    }
}
