import Foundation
import StormRadioCore

/// Quiet hours: between `start` and `end` (local time), only new warnings and messages at or above
/// `breakthroughPriority` are played.
/// Everything else still goes to the feed (and its notification), silently.
public struct QuietHours: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// Minutes after midnight.
    public var startMinute: Int
    public var endMinute: Int
    /// Weekdays it applies to (1 = Sunday … 7 = Saturday), by the day quiet hours start.
    public var weekdays: [Int]
    /// Messages at or above this priority still play. New warnings always play (`isNewWarning`).
    public var breakthroughPriority: Int
    /// When quiet hours end, say how many messages came in meanwhile.
    public var summaryAtEnd: Bool

    public init(enabled: Bool = false, startMinute: Int = 22 * 60 + 30, endMinute: Int = 6 * 60 + 30, weekdays: [Int] = Array(1...7),
                breakthroughPriority: Int = 8, summaryAtEnd: Bool = true) {
        self.enabled = enabled
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.weekdays = weekdays
        self.breakthroughPriority = breakthroughPriority
        self.summaryAtEnd = summaryAtEnd
    }

    /// The quiet window containing `date`, if any.
    public func window(containing date: Date, calendar: Calendar = .current) -> DateInterval? {
        guard enabled, startMinute != endMinute else { return nil }
        let dayStart = calendar.startOfDay(for: date)
        let overnight = endMinute < startMinute
        // A window starting today, or (overnight) one that started yesterday.
        for offset in overnight ? [0, -1] : [0] {
            guard let day = calendar.date(byAdding: .day, value: offset, to: dayStart),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let s = calendar.date(byAdding: .minute, value: startMinute, to: day),
                  let e = calendar.date(byAdding: .minute, value: endMinute + (overnight ? 24 * 60 : 0), to: day) else { continue }
            if date >= s && date < e { return DateInterval(start: s, end: e) }
        }
        return nil
    }

    public func isQuiet(at date: Date, calendar: Calendar = .current) -> Bool { window(containing: date, calendar: calendar) != nil }

    /// When the next quiet window starts (for the widget's "next ping"), within a week.
    public func nextStart(after date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled, startMinute != endMinute else { return nil }
        let dayStart = calendar.startOfDay(for: date)
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: dayStart),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let s = calendar.date(byAdding: .minute, value: startMinute, to: day), s > date else { continue }
            return s
        }
        return nil
    }

    /// A warning that just started to matter to you: newly issued, now in range, you drove into it, or a storm is headed
    /// your way. Quiet hours never silence these (a blizzard warning is only priority 5). Its updates and endings, and
    /// advisories and watches, follow the priority setting.
    public static func isNewWarning(_ a: Announcement) -> Bool {
        guard let event = a.kind, event.hasSuffix("Warning") else { return false }
        switch a.category {
        case .warning, .path: return true
        case .location: return a.title.hasPrefix("Entered")
        default: return false
        }
    }

    /// Lets the message through, or turns it into a silent feed entry. Never drops anything.
    public func apply(_ a: Announcement, now: Date, calendar: Calendar = .current) -> Announcement {
        guard a.priority < breakthroughPriority, !Self.isNewWarning(a), a.mode != .off, isQuiet(at: now, calendar: calendar) else { return a }
        var out = a
        out.mode = .notifyOnly
        return out
    }

    /// "Quiet hours are over. 3 messages came in; they're in the feed."
    public static func summary(held: Int) -> String? {
        guard held > 0 else { return nil }
        return held == 1 ? "Quiet hours are over. One message came in. It's in the feed."
                         : "Quiet hours are over. \(held) messages came in. They're in the feed."
    }

    /// "10:30 PM to 6:30 AM"
    public static func clockText(_ minute: Int) -> String {
        let h = (minute / 60) % 24, m = minute % 60
        let h12 = h % 12 == 0 ? 12 : h % 12
        return m == 0 ? "\(h12) \(h < 12 ? "AM" : "PM")" : String(format: "%d:%02d %@", h12, m, h < 12 ? "AM" : "PM")
    }
}
