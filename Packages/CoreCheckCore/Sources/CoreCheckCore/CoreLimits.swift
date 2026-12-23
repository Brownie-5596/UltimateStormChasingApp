import Foundation
import ChaseKit

/// Your limits. They can be stricter than the "Stay out" list, never looser: `limits` holds them to it whatever is saved.
public struct CoreCheckSettings: ModuleSettings {
    public static let moduleID = CoreCheckInfo.moduleID
    public static let defaults = CoreCheckSettings()

    /// Estimated hail (inches) that means stay out.
    public var hailInches: Double
    /// Chance of a tornado (percent) that counts as rotation.
    public var tornadoPercent: Double
    /// Warned wind (mph) that means stay out.
    public var windMPH: Double
    /// Radar data older than this many minutes means stay out.
    public var oldMinutes: Double
    /// Stay out of every core after dark, not only ones with rotation.
    public var neverAtNight: Bool
    /// Gravel through the core counts like dirt.
    public var pavedOnly: Bool
    /// Say it once when a storm you're near or inside turns to "Stay out".
    public var speak: Bool

    public init(hailInches: Double = CoreLimits.hail, tornadoPercent: Double = CoreLimits.tornado, windMPH: Double = CoreLimits.wind,
                oldMinutes: Double = CoreLimits.oldMinutes, neverAtNight: Bool = false, pavedOnly: Bool = false, speak: Bool = true) {
        self.hailInches = hailInches
        self.tornadoPercent = tornadoPercent
        self.windMPH = windMPH
        self.oldMinutes = oldMinutes
        self.neverAtNight = neverAtNight
        self.pavedOnly = pavedOnly
        self.speak = speak
    }

    public var limits: CoreLimits { CoreLimits(self) }
}

/// The numbers the verdict uses. Checked against storms of 2026 (docs/decisions/2E.md).
public struct CoreLimits: Hashable, Sendable {
    // The "Stay out" list. Settings can only go below these.
    public static let hail = 1.75, tornado = 5.0, wind = 70.0, oldMinutes = 5.0
    /// Low-level turning that counts as rotation: strongest, and 98th percentile (per second).
    static let shear = 0.010, shear98 = 0.008
    /// Chance of severe wind that counts as destructive wind.
    static let windPercent = 70.0

    // Any of these is at least "High risk".
    static let someTornado = 3.0, someShear = 0.008, someShear98 = 0.006
    static let someHail = 0.5, someHailPercent = 10.0, someWindPercent = 10.0
    /// kg/m², and km of 50 dBZ echo above freezing: deep cores can drop hail before MESH shows it.
    static let someVIL = 30.0, someTop = 5.0
    /// The lowest beam is this high (thousands of feet): low-level rotation can't be seen.
    static let highBeam = 10.0
    /// Another storm this close to your road counts like the one you're checking (miles).
    static let nextTo = 3.0

    public var hail: Double, tornado: Double, wind: Double, oldMinutes: Double
    public var neverAtNight: Bool, pavedOnly: Bool

    public init(_ s: CoreCheckSettings) {
        func strict(_ v: Double, _ list: Double, least: Double) -> Double { v.isFinite ? max(least, min(v, list)) : list }
        hail = strict(s.hailInches, Self.hail, least: 0.5)
        tornado = strict(s.tornadoPercent, Self.tornado, least: 1)
        wind = strict(s.windMPH, Self.wind, least: 40)
        // NOAA's file is already 2 to 4 minutes old when it arrives, so under 4 would be "Stay out" nearly always.
        oldMinutes = strict(s.oldMinutes, Self.oldMinutes, least: 4)
        neverAtNight = s.neverAtNight
        pavedOnly = s.pavedOnly
    }
}

/// MESH in words. It's rarely exact and tends to run high, but the reported hail was sometimes much bigger.
public enum HailWords {
    /// What the hail could really be. Of 2,000 hail reports in 2026 storms, about 9 in 10 were no bigger than this.
    public static func couldBe(_ mesh: Double) -> Double { max(mesh * 2, mesh + 0.5) }

    static func round(_ v: Double) -> Double { (v * 4).rounded() / 4 }

    /// "about 1 in, could be 2 in"
    public static func estimate(_ mesh: Double) -> String {
        let could = Swift.max(0.5, round(couldBe(mesh)))
        guard mesh >= 0.2 else { return "none or very small, could be \(inches(could))" }
        return "about \(inches(Swift.max(0.25, round(mesh)))), could be \(inches(could))"
    }

    /// "1.75 in", "1 in"
    public static func inches(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return (r == r.rounded() ? String(Int(r)) : String(format: "%g", r)) + " in"
    }
}
