import Foundation

/// Spec 12 (Radio additions): where something is relative to the way you're driving ("ahead and to your left",
/// "behind you"). Eight 45° sectors; "ahead" is within 22.5° either side of your heading.
public enum RelativeDirection: String, CaseIterable, Codable, Sendable {
    case ahead, aheadRight, right, behindRight, behind, behindLeft, left, aheadLeft

    /// Slowest speed (meters per second, about 5 mph) at which the GPS course is trusted.
    public static let minimumSpeed: Double = 2.2

    /// `bearing`: from you to the thing (degrees true). `heading`: the way you're driving (degrees true).
    public static func of(bearing: Double, heading: Double) -> RelativeDirection {
        var d = (bearing - heading).truncatingRemainder(dividingBy: 360)
        if d < -180 { d += 360 }
        if d >= 180 { d -= 360 }
        let a = abs(d)
        let right = d > 0
        if a <= 22.5 { return .ahead }
        if a <= 67.5 { return right ? .aheadRight : .aheadLeft }
        if a <= 112.5 { return right ? .right : .left }
        if a <= 157.5 { return right ? .behindRight : .behindLeft }
        return .behind
    }

    /// Your heading when you're moving fast enough for the GPS course to mean something, else nil (then speak
    /// compass directions only).
    public static func heading(course: Double?, speedMetersPerSecond: Double?) -> Double? {
        guard let c = course, c >= 0, let v = speedMetersPerSecond, v >= minimumSpeed else { return nil }
        return Geo.normalizeDegrees(c)
    }

    /// "ahead and to your left", or nil when there's no heading or bearing.
    public static func phrase(bearing: Double?, heading: Double?) -> String? {
        guard let b = bearing, let h = heading else { return nil }
        return of(bearing: b, heading: h).spoken
    }

    public var spoken: String {
        switch self {
        case .ahead: return "ahead of you"
        case .aheadRight: return "ahead and to your right"
        case .right: return "to your right"
        case .behindRight: return "behind you and to your right"
        case .behind: return "behind you"
        case .behindLeft: return "behind you and to your left"
        case .left: return "to your left"
        case .aheadLeft: return "ahead and to your left"
        }
    }

    /// For titles and the widget: "ahead-left".
    public var short: String {
        switch self {
        case .ahead: return "ahead"
        case .aheadRight: return "ahead-right"
        case .right: return "right"
        case .behindRight: return "behind-right"
        case .behind: return "behind"
        case .behindLeft: return "behind-left"
        case .left: return "left"
        case .aheadLeft: return "ahead-left"
        }
    }
}
