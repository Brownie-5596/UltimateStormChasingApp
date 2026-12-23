import Foundation
import StormRadioCore
import MapCore
import RoadsCore

/// How muddy an unpaved road probably is. Always an estimate.
public struct MudCall: Hashable, Sendable {
    public enum Level: Int, Codable, Sendable, Comparable {
        case none, possible, likely
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    public var level: Level
    /// Something needed for this is missing or old, so "none" would be a guess: never shown as clear.
    public var unsure: Bool
    public var frozen: Bool
    public var reasons: [String]

    public init(level: Level, unsure: Bool = false, frozen: Bool = false, reasons: [String] = []) {
        self.level = level; self.unsure = unsure; self.frozen = frozen; self.reasons = reasons
    }

    /// Nothing found, and everything needed was checked.
    public var isClear: Bool { level == .none && !unsure && !frozen }

    public var title: String {
        switch level {
        case .likely: return "Likely muddy"
        case .possible: return "Could be muddy"
        case .none: return frozen ? "Frozen ground, so not muddy" : unsure ? "Mud not checked here" : "Probably not muddy"
        }
    }
}

public enum Mud {
    /// Rain still in the ground: the last day counts fully, the days before less (faster drying in summer).
    static func wetness(day1: Double, day2: Double, day3: Double, now: Date) -> Double {
        let summer = GroundInfo.summer(now)
        return day1 + max(0, day2 - day1) * (summer ? 0.4 : 0.6) + max(0, day3 - day2) * (summer ? 0.15 : 0.35)
    }

    static func soilFactor(_ s: Soil?) -> Double {
        guard let s else { return 1 }
        return [0.5, 0.9, 1.25, 1.5][min(3, max(0, s.clay))] + [-0.2, 0, 0.2][min(2, max(0, s.drainage))]
    }

    static func surfaceFactor(_ c: RoadClass) -> Double {
        switch c {
        case .paved: return 0
        case .gravel: return 0.5
        case .dirt: return 1
        case .minmaint, .trail: return 1.3
        // Most rural roads of unknown surface are gravel.
        case .unknown: return 0.5
        }
    }

    /// `muddyMark`: you marked it muddy (hours ago). `wetMark`: you once marked it impassable when wet.
    public static func assess(surface: RoadClass, soil: Soil?, rain: RainGrid?, at p: GeoPoint, ground: GroundInfo, muddyMark: Double? = nil, wetMark: Bool = false,
                              now: Date) -> MudCall {
        if surface == .paved { return MudCall(level: .none, reasons: ["Paved"]) }
        var reasons: [String] = []
        // Your own report beats the estimate for three days, unless it froze since.
        let recentMark = (muddyMark ?? .infinity) <= 72
        if ground.state == .frozen {
            return MudCall(level: .none, frozen: true, reasons: [ground.why.prefix(1).uppercased() + ground.why.dropFirst()] + (recentMark ? ["You marked it muddy: ruts may be frozen hard"] : []))
        }
        if recentMark, let h = muddyMark { reasons.append("You marked it muddy \(HazardWords.ago(h * 3600))") }

        var level = MudCall.Level.none, unsure = ground.state == .unknown
        if let r = rain, r.isUsable(now), let d1 = r.at(p, hours: 24), let d2 = r.at(p, hours: 48), let d3 = r.at(p, hours: 72) {
            let share = ground.rainShare
            let fell = max(d1, d2, d3)
            // Not known whether it was rain or snow: count it, but say so and don't call it "likely".
            let wet = wetness(day1: d1, day2: d2, day3: d3, now: now) * (share ?? 1)
            let score = wet * soilFactor(soil) * surfaceFactor(surface) * (wetMark ? 1.5 : 1)
            level = score >= 0.5 ? .likely : score >= 0.2 ? .possible : .none
            // Fine on normal soil, but the worst soil would be muddy.
            if soil == nil, level == .none, wet * 1.7 * surfaceFactor(surface) >= 0.2 { unsure = true }
            if share == nil, fell >= 0.05 { unsure = true; level = min(level, .possible) }
            if fell >= 0.05 {
                reasons.append(String(format: "%.1f inches in 3 days, %.1f in the last 24 hours", max(d1, d2, d3), d1) + ((share ?? 1) < 0.7 ? " (some or all of it snow)" : ""))
            } else { reasons.append("Hardly any rain in 3 days") }
            if !r.isCurrent(now) {
                unsure = true
                reasons.append("Rain checked \(HazardWords.ago(now.timeIntervalSince(r.validAt)))")
            }
        } else {
            unsure = true
            reasons.append("Rain not known here")
        }
        if ground.state == .thawing {
            level = max(level, soilFactor(soil) * surfaceFactor(surface) >= 0.8 ? .likely : .possible)
            reasons.append("Thawing: \(ground.why)")
        }
        if ground.state == .unknown { reasons.append("Ground temperature not known: it may be frozen") }
        if recentMark { level = .likely }
        reasons.append(soil.map { "\($0.label) soil" } ?? "Soil not known")
        if surface == .unknown { reasons.append("Road surface not known") }
        if wetMark { reasons.append("You marked it impassable when wet") }
        return MudCall(level: level, unsure: unsure, reasons: reasons)
    }
}
