import Foundation
import StormRadioCore

/// When deer move most.
public struct DeerTime: Hashable, Sendable {
    public enum Part: String, Sendable { case dawn, dusk }
    public var part: Part?
    /// October to early December, when the most deer are hit.
    public var rut: Bool

    /// An hour before to an hour after sunrise, and half an hour before to two hours after sunset.
    public static func at(_ p: GeoPoint, _ now: Date) -> DeerTime {
        // The sun's own time zone is close enough to pick the right day.
        let zone = TimeZone(secondsFromGMT: Int((p.lon / 15).rounded()) * 3600) ?? .current
        let day = SunTimes.day(now, at: p, timeZone: zone)
        var part: Part?
        if let r = day.sunrise, now >= r.addingTimeInterval(-3600), now <= r.addingTimeInterval(3600) { part = .dawn }
        if let s = day.sunset, now >= s.addingTimeInterval(-1800), now <= s.addingTimeInterval(7200) { part = .dusk }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let m = cal.component(.month, from: now), d = cal.component(.day, from: now)
        return DeerTime(part: part, rut: m == 10 || m == 11 || (m == 12 && d <= 10))
    }
}
