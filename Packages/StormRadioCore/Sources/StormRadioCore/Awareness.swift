import Foundation

/// Notices when alerts stop arriving (no cell signal, NWS outage) so silence isn't mistaken for "all clear".
public struct ConnectionWatch: Sendable {
    /// When the "no connection" message was given (nil = connection is fine).
    public private(set) var lostSince: Date?

    public init() {}

    /// Call after each alert download attempt. Returns an announcement when no alert data has arrived for `minutes`
    /// (once), and once more when it is back.
    public mutating func check(lastSuccess: Date?, startedAt: Date, now: Date, minutes: Int) -> Announcement? {
        guard minutes > 0 else { lostSince = nil; return nil }
        let reference = max(lastSuccess ?? startedAt, startedAt)
        if now.timeIntervalSince(reference) >= Double(minutes) * 60 {
            guard lostSince == nil else { return nil }
            lostSince = now
            let text = "Storm Radio has not been able to download alerts for \(minutes) minute\(minutes == 1 ? "" : "s"). "
                + "You may not hear new warnings until the connection comes back."
            return Announcement(date: now, category: .system, title: "No connection to the N W S", spokenText: text, detailText: text,
                                mode: .toneThenSpeak, tone: .doubleBeep, priority: 7, canInterrupt: false, notify: true, kind: "connection")
        }
        guard let since = lostSince else { return nil }
        lostSince = nil
        let down = Int((now.timeIntervalSince(since) / 60 + Double(minutes)).rounded())
        let text = "Connection restored after about \(down) minute\(down == 1 ? "" : "s"). Alerts are up to date."
        return Announcement(date: now, category: .system, title: "Connection restored", spokenText: text, detailText: text,
                            mode: .speak, priority: 4, notify: false, kind: "connection")
    }
}

/// Sunrise and sunset from the NOAA solar equations (within a couple of minutes; no network needed).
public enum SunTimes {
    public struct Day: Sendable, Equatable {
        public var sunrise: Date?
        public var sunset: Date?
    }

    /// Sunrise and sunset on the calendar day containing `date` (in `timeZone`) at a point.
    /// Both are nil during polar day/night.
    public static func day(_ date: Date, at p: GeoPoint, timeZone: TimeZone) -> Day {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let ymd = cal.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let base = utc.date(from: ymd), let doy = cal.ordinality(of: .day, in: .year, for: date) else { return Day() }
        let g = 2 * Double.pi / 365 * Double(doy - 1)
        let eqTime = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
        let decl = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g) + 0.000907 * sin(2 * g)
            - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
        let lat = p.lat * .pi / 180
        let cosHA = cos(90.833 * .pi / 180) / (cos(lat) * cos(decl)) - tan(lat) * tan(decl)
        guard cosHA >= -1, cosHA <= 1 else { return Day() }
        let ha = acos(cosHA) * 180 / .pi
        let rise = 720 - 4 * (p.lon + ha) - eqTime
        let set = 720 - 4 * (p.lon - ha) - eqTime
        return Day(sunrise: base.addingTimeInterval(rise * 60), sunset: base.addingTimeInterval(set * 60))
    }

    /// The next sunset after `now`: today's, or tomorrow's once today's has passed.
    public static func nextSunset(after now: Date, at p: GeoPoint, timeZone: TimeZone) -> Date? {
        if let s = day(now, at: p, timeZone: timeZone).sunset, s > now { return s }
        return day(now.addingTimeInterval(86_400), at: p, timeZone: timeZone).sunset
    }

    /// "Sunset in 30 minutes, at 8:21 PM."
    public static func reminderText(sunset: Date, now: Date, timeZone: TimeZone) -> String {
        let mins = max(1, Int((sunset.timeIntervalSince(now) / 60).rounded()))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "h:mm a"
        return "Sunset in \(Spoken.duration(minutes: mins)), at \(f.string(from: sunset))."
    }
}
