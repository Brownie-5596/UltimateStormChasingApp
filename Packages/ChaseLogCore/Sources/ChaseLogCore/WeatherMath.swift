import Foundation

/// Wind chill, frostbite times, dewpoint and heat index.
public enum WeatherMath {
    /// NWS wind chill (°F, mph): 35.74 + 0.6215 T − 35.75 V^0.16 + 0.4275 T V^0.16.
    /// Only defined at or below 50 °F with wind over 3 mph; nil otherwise.
    public static func windChillF(tempF t: Double, windMph v: Double) -> Double? {
        guard t <= 50, v > 3 else { return nil }
        let p = pow(v, 0.16)
        return 35.74 + 0.6215 * t - 35.75 * p + 0.4275 * t * p
    }

    /// What it feels like: the wind chill where it's defined, else the air temperature.
    public static func feelsLikeColdF(tempF: Double, windMph: Double) -> Double {
        windChillF(tempF: tempF, windMph: windMph) ?? tempF
    }

    public static func fToC(_ f: Double) -> Double { (f - 32) * 5 / 9 }
    public static func cToF(_ c: Double) -> Double { c * 9 / 5 + 32 }
    public static func kmhToMph(_ k: Double) -> Double { k / 1.609344 }
    public static func msToMph(_ m: Double) -> Double { m * 2.236936 }
    public static func paToInHg(_ pa: Double) -> Double { pa / 3386.389 }

    /// Dewpoint from temperature and relative humidity (Magnus formula).
    public static func dewpointF(tempF: Double, humidity: Double) -> Double? {
        guard humidity > 0, humidity <= 100 else { return nil }
        let t = fToC(tempF)
        let a = 17.625, b = 243.04
        let g = log(humidity / 100) + a * t / (b + t)
        return cToF(b * g / (a - g))
    }

    /// Relative humidity from temperature and dewpoint (Magnus formula), percent.
    public static func humidity(tempF: Double, dewpointF: Double) -> Double? {
        guard dewpointF <= tempF + 0.5 else { return nil }
        let t = fToC(tempF), td = fToC(dewpointF)
        let a = 17.625, b = 243.04
        return min(100, 100 * exp(a * td / (b + td) - a * t / (b + t)))
    }

    /// NWS heat index (Rothfusz regression with the NWS adjustments). nil below 80 °F.
    public static func heatIndexF(tempF t: Double, humidity rh: Double) -> Double? {
        guard t >= 80 else { return nil }
        let simple = 0.5 * (t + 61 + (t - 68) * 1.2 + rh * 0.094)
        if (simple + t) / 2 < 80 { return simple }
        var hi = -42.379 + 2.04901523 * t + 10.14333127 * rh - 0.22475541 * t * rh - 0.00683783 * t * t
            - 0.05481717 * rh * rh + 0.00122874 * t * t * rh + 0.00085282 * t * rh * rh - 0.00000199 * t * t * rh * rh
        if rh < 13, t >= 80, t <= 112 { hi -= ((13 - rh) / 4) * sqrt((17 - abs(t - 95)) / 17) }
        if rh > 85, t >= 80, t <= 87 { hi += ((rh - 85) / 10) * ((87 - t) / 5) }
        return hi
    }
}

/// How fast exposed skin can freeze, from Environment Canada's wind chill bands (wind chill in °C).
public enum FrostbiteRisk: Int, Codable, Comparable, Sendable {
    case low, moderate, high, veryHigh, severe, extreme

    public static func < (a: FrostbiteRisk, b: FrostbiteRisk) -> Bool { a.rawValue < b.rawValue }

    public init(windChillF: Double) {
        let c = WeatherMath.fToC(windChillF)
        switch c {
        case ..<(-54.5): self = .extreme
        case ..<(-47.5): self = .severe
        case ..<(-39.5): self = .veryHigh
        case ..<(-27.5): self = .high
        case ..<(-9.5): self = .moderate
        default: self = .low
        }
    }

    /// Shortest frostbite time in the band, minutes (nil = frostbite not expected).
    public var minutesLow: Double? {
        switch self {
        case .low, .moderate: return nil
        case .high: return 10
        case .veryHigh: return 5
        case .severe: return 2
        case .extreme: return 1
        }
    }

    /// "10 to 30 minutes".
    public var frostbiteText: String {
        switch self {
        case .low: return "Frostbite unlikely"
        case .moderate: return "Frostbite unlikely; cold over long periods"
        case .high: return "Frostbite possible in 10 to 30 minutes"
        case .veryHigh: return "Frostbite possible in 5 to 10 minutes"
        case .severe: return "Frostbite possible in 2 to 5 minutes"
        case .extreme: return "Frostbite possible in under 2 minutes"
        }
    }

    public var title: String {
        switch self {
        case .low: return "Low risk"
        case .moderate: return "Moderate risk"
        case .high: return "High risk"
        case .veryHigh: return "Very high risk"
        case .severe: return "Severe risk"
        case .extreme: return "Extreme risk"
        }
    }

    /// Environment Canada: in sustained winds over 50 km/h (31 mph) frostbite can come faster than shown.
    public static func windMakesItFaster(windMph: Double) -> Bool { windMph > 31 }
}

/// Plan for time outside: when to warn and when to say "warm up now".
public struct OutsidePlan: Equatable, Sendable {
    /// Minutes until the "warm up now" reminder.
    public var warmUpMinutes: Double
    /// Minutes until the heads-up before it (nil = no heads-up).
    public var headsUpMinutes: Double?
    public var risk: FrostbiteRisk

    /// No temperature entered: nothing is known about the risk, so only the plain reminder.
    public init(defaultMinutes: Double) {
        risk = .low
        warmUpMinutes = defaultMinutes
        headsUpMinutes = nil
    }

    /// - Parameter defaultMinutes: when frostbite isn't expected, remind after this long anyway.
    public init(windChillF: Double, windMph: Double, defaultMinutes: Double) {
        risk = FrostbiteRisk(windChillF: windChillF)
        if var m = risk.minutesLow {
            if FrostbiteRisk.windMakesItFaster(windMph: windMph) { m = max(1, m * 0.75) }
            warmUpMinutes = m
            headsUpMinutes = m >= 4 ? m / 2 : nil
        } else {
            warmUpMinutes = defaultMinutes
            headsUpMinutes = nil
        }
    }
}
