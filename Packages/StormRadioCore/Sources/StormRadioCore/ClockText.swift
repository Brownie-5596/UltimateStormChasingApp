import Foundation

/// Clock times on screen, with the day when it isn't today: winter alerts often start or end tomorrow.
public enum ClockText {
    /// "6:00 AM", "Thu 6:00 AM" on another day, "Jan 2, 6:00 AM" a week or more away.
    public static func short(_ date: Date, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        if cal.isDate(date, inSameDayAs: now) { f.dateFormat = "h:mm a" }
        else if abs(date.timeIntervalSince(now)) < 6 * 86400 { f.dateFormat = "EEE h:mm a" }
        else { f.dateFormat = "MMM d, h:mm a" }
        return f.string(from: date)
    }
}
