import Foundation

/// Opening hours in OpenStreetMap's format, for the common forms: `24/7`, `Mo-Fr 06:00-22:00; Sa 07:00-20:00; Su off`,
/// `Mo-Su 18:00-02:00`. Anything else doesn't parse, and then the hours are unknown, never guessed.
public struct OpeningHours: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        /// Open; closes in this many minutes (nil: not within a day).
        case open(closesIn: Int?)
        /// Closed; opens in this many minutes (nil: not within a week).
        case closed(opensIn: Int?)

        public var isOpen: Bool { if case .open = self { return true }; return false }
    }

    static let day = 1440, week = 1440 * 7
    /// Open stretches in minutes from Monday 00:00, sorted, joined, within 0…10080.
    let spans: [Range<Int>]

    /// Hours on public holidays, when they're listed ("PH off" is an empty list). Nil: nothing is said about them.
    let holidays: [Range<Int>]?

    public var always: Bool { spans == [0..<Self.week] && (holidays == nil || holidays == [0..<Self.day]) }

    static let dayNames = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]

    public init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        var days = [[(Int, Int)]](repeating: [], count: 7)
        var any = false, ph: [(Int, Int)]?
        for part in t.split(separator: ";") {
            let rule = part.trimmingCharacters(in: .whitespaces)
            if rule.isEmpty { continue }
            if rule == "24/7" {
                days = [[(Int, Int)]](repeating: [(0, Self.day)], count: 7)
                any = true
                continue
            }
            if ["24/7 closed", "24/7 off"].contains(rule.lowercased()) {
                days = [[(Int, Int)]](repeating: [], count: 7)
                any = true
                continue
            }
            guard let (which, times, onHolidays) = Self.rule(rule) else { return nil }
            if onHolidays { ph = times }
            // Holiday-only rules say nothing about a normal week.
            guard !which.isEmpty else { continue }
            any = true
            for d in which { days[d] = times }
        }
        guard any else { return nil }
        var raw: [(Int, Int)] = []
        for (d, list) in days.enumerated() {
            for (a, b) in list {
                let s = d * Self.day + a, e = d * Self.day + b
                if e <= Self.week { raw.append((s, e)) } else {
                    raw.append((s, Self.week))
                    raw.append((0, e - Self.week))       // Sunday night into Monday
                }
            }
        }
        var joined: [(Int, Int)] = []
        for r in raw.sorted(by: { $0 < $1 }) {
            if let l = joined.last, r.0 <= l.1 { joined[joined.count - 1].1 = max(l.1, r.1) } else { joined.append(r) }
        }
        spans = joined.map { $0.0..<$0.1 }
        holidays = ph.map { $0.map { $0.0..<$0.1 }.sorted { $0.lowerBound < $1.lowerBound } }
    }

    /// "Mo-Fr,Su 06:00-12:00,13:00-22:00" → days, times, and whether it's for public holidays too. Nil when any of it isn't understood.
    private static func rule(_ s: String) -> (Set<Int>, [(Int, Int)], Bool)? {
        var dayPart = "", timePart = ""
        // Days come first, times start at the first digit or "off"/"closed".
        let lower = s.lowercased()
        if lower.hasSuffix("off") || lower.hasSuffix("closed") {
            dayPart = String(s.dropLast(lower.hasSuffix("off") ? 3 : 6))
        } else if let i = s.firstIndex(where: \.isNumber) {
            dayPart = String(s[..<i])
            timePart = String(s[i...])
        } else { return nil }
        dayPart = dayPart.trimmingCharacters(in: CharacterSet(charactersIn: " :"))

        var which = Set<Int>(), ph = false
        if dayPart.isEmpty {
            which = Set(0..<7)
        } else {
            for piece in dayPart.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if piece == "PH" { ph = true; continue }
                if piece == "SH" { continue }
                let ends = piece.split(separator: "-").map { dayNames.firstIndex(of: String($0)) }
                guard (1...2).contains(ends.count), let a = ends[0], let b = ends[ends.count - 1] else { return nil }
                var d = a
                which.insert(d)
                while d != b { d = (d + 1) % 7; which.insert(d) }
            }
        }
        var times: [(Int, Int)] = []
        for piece in timePart.split(separator: ",") {
            let ends = piece.trimmingCharacters(in: .whitespaces).split(separator: "-").map { minutes(String($0)) }
            guard ends.count == 2, let a = ends[0], var b = ends[1], a < day else { return nil }
            if b <= a { b += day }                        // past midnight
            guard b <= 2 * day else { return nil }
            times.append((a, b))
        }
        if times.isEmpty && !timePart.isEmpty { return nil }
        return (which, times, ph)
    }

    private static func minutes(_ s: String) -> Int? {
        let p = s.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, p[1].count == 2, let h = Int(p[0]), let m = Int(p[1]), (0...26).contains(h), (0..<60).contains(m) else { return nil }
        return h * 60 + m
    }

    public func state(at date: Date, timeZone: TimeZone) -> State {
        if always { return .open(closesIn: nil) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        if let holidays, Self.publicHoliday(date, cal) {
            let c = cal.dateComponents([.hour, .minute], from: date)
            let now = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            if let s = holidays.first(where: { $0.contains(now) }) { return .open(closesIn: s.upperBound - now) }
            return .closed(opensIn: holidays.first { $0.lowerBound > now }.map { $0.lowerBound - now })
        }
        let c = cal.dateComponents([.weekday, .hour, .minute], from: date)
        let now = ((c.weekday ?? 1) + 5) % 7 * Self.day + (c.hour ?? 0) * 60 + (c.minute ?? 0)
        if let s = spans.first(where: { $0.contains(now) }) {
            var left = s.upperBound - now
            if s.upperBound == Self.week, let first = spans.first, first.lowerBound == 0 { left += first.upperBound }
            return .open(closesIn: left <= Self.day ? left : nil)
        }
        let next = spans.first { $0.lowerBound > now }.map { $0.lowerBound - now } ?? spans.first.map { $0.lowerBound + Self.week - now }
        return .closed(opensIn: next)
    }

    /// The federal holidays, which "PH" in a place's hours means.
    static func publicHoliday(_ date: Date, _ cal: Calendar) -> Bool {
        let c = cal.dateComponents([.month, .day, .weekday], from: date)
        guard let m = c.month, let d = c.day, let w = c.weekday else { return false }
        switch (m, d) {
        case (1, 1), (6, 19), (7, 4), (11, 11), (12, 25): return true
        case (1, 15...21), (2, 15...21), (5, 25...31), (9, 1...7), (10, 8...14): return w == 2
        case (11, 22...28): return w == 5
        default: return false
        }
    }

    /// Days when posted hours often don't hold (in the place's own time zone).
    public static func holiday(on date: Date, timeZone: TimeZone) -> String? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.month, .day, .weekday], from: date)
        guard let m = c.month, let d = c.day else { return nil }
        switch (m, d) {
        case (1, 1): return "New Year's Day"
        case (7, 4): return "July 4"
        case (12, 24): return "Christmas Eve"
        case (12, 25): return "Christmas Day"
        case (12, 31): return "New Year's Eve"
        case (11, 22...28) where c.weekday == 5: return "Thanksgiving"
        default: return nil
        }
    }

    /// "45 min", "3 hr".
    static func spanText(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes < 120 ? "1 hr \(minutes - 60) min" : "\(Int((Double(minutes) / 60).rounded())) hr"
    }
}
