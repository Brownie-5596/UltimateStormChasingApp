import Foundation
import StormRadioCore
import RadioPlusShared

/// Builds the widget snapshot and Live Activity state from what the radio knows.
public enum RadioSnapshotBuilder {
    /// What the builder needs from one of the radio's active alerts (`ActiveAlertInfo`).
    public struct AlertInput: Hashable, Sendable {
        public var event: String
        public var miles: Double?
        public var bearing: Double?
        public var inside: Bool
        public var inRange: Bool
        public var priority: Int
        public var ends: Date?
        public var area: String?

        public init(event: String, miles: Double?, bearing: Double?, inside: Bool, inRange: Bool, priority: Int, ends: Date?, area: String? = nil) {
            self.event = event
            self.miles = miles
            self.bearing = bearing
            self.inside = inside
            self.inRange = inRange
            self.priority = priority
            self.ends = ends
            self.area = area
        }

        public init(_ i: ActiveAlertInfo) {
            self.init(event: i.alert.event, miles: i.distanceMiles, bearing: i.bearing, inside: i.inside, inRange: i.inRange,
                      priority: i.priority, ends: i.alert.endTime, area: i.alert.areaNames.first)
        }
    }

    /// The alert to show: one you're inside first, then the highest priority, then the nearest (in range only).
    public static func nearestAlert(_ alerts: [AlertInput], heading: Double?, color: (String) -> String) -> SnapshotAlert? {
        let pick = alerts.filter { $0.inRange || $0.inside }.sorted { a, b in
            if a.inside != b.inside { return a.inside }
            if a.priority != b.priority { return a.priority > b.priority }
            return (a.miles ?? .infinity) < (b.miles ?? .infinity)
        }.first
        guard let a = pick else { return nil }
        var detail: String
        if a.inside {
            detail = "Your location"
        } else if let d = a.miles, let b = a.bearing {
            detail = "\(Int(d.rounded())) mi \(Compass.abbreviation(for: b))"
            if let h = heading { detail += " · \(RelativeDirection.of(bearing: b, heading: h).short)" }
        } else {
            detail = a.area ?? ""
        }
        return SnapshotAlert(title: a.event, detail: detail, ends: a.ends, colorHex: color(a.event), inside: a.inside)
    }

    public static func make(alerts: [AlertInput], monitoring: Bool, profileName: String, you: GeoPoint?, heading: Double?,
                            now: Date, timeZone: TimeZone, sunsetReminderMinutes: Int, quiet: QuietHours, stormArrival: SnapshotPing?,
                            lastMessage: Announcement?, calendar: Calendar = .current, color: (String) -> String) -> RadioSnapshot {
        var sunset: Date?
        var sunrise: Date?
        if let p = you {
            sunset = SunTimes.nextSunset(after: now, at: p, timeZone: timeZone)
            let today = SunTimes.day(now, at: p, timeZone: timeZone)
            sunrise = today.sunrise.flatMap { $0 > now ? $0 : nil }
                ?? SunTimes.day(now.addingTimeInterval(86_400), at: p, timeZone: timeZone).sunrise
        }
        var pings: [SnapshotPing] = []
        if let a = stormArrival { pings.append(a) }
        if sunsetReminderMinutes > 0, let s = sunset {
            pings.append(SnapshotPing(title: "Sunset reminder", date: s.addingTimeInterval(-Double(sunsetReminderMinutes) * 60)))
        }
        let quietWindow = quiet.window(containing: now, calendar: calendar)
        if let w = quietWindow { pings.append(SnapshotPing(title: "Quiet hours end", date: w.end)) }
        else if let s = quiet.nextStart(after: now, calendar: calendar) { pings.append(SnapshotPing(title: "Quiet hours start", date: s)) }
        let inRange = alerts.filter { $0.inRange || $0.inside }
        return RadioSnapshot(updated: now, monitoring: monitoring, profileName: profileName,
                             nearestAlert: nearestAlert(alerts, heading: heading, color: color), alertCount: inRange.count,
                             sunset: sunset, sunrise: sunrise, nextPing: monitoring ? SnapshotPing.next(pings, after: now) : nil,
                             lastMessage: lastMessage.map { SnapshotPing(title: $0.title, date: $0.date) },
                             quietUntil: quietWindow?.end)
    }
}
