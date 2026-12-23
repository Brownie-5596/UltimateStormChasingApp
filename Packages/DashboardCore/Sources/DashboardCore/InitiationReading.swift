import Foundation
import ChaseKit

/// What the Initiation timing panel says about one feed item at a given moment: local times with UTC beside them, how
/// old it is, and whether "no storms" is a real answer or just nothing to go on.
public struct InitiationReading: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case storms, already, quiet
        /// The models couldn't be read. Never shown like `quiet`.
        case unreadable
        /// No run reaches these hours yet.
        case notYet
        /// An item without the forecast part: only its own summary can be shown.
        case summaryOnly
    }

    public struct Row: Hashable, Sendable {
        public var run: String
        public var text: String
        public var problem: Bool
    }

    /// The tool checks every hour, so an older one means a check was missed.
    public static let staleAfter: TimeInterval = 90 * 60
    /// A time further ahead than this means a wrong clock, so the age can't be trusted.
    static let clockSlack: TimeInterval = 10 * 60

    public var kind: Kind
    public var headline: String
    public var details: [String]
    /// "Checked Mon 10:00 AM (15Z) · 12 min old", with a warning in front when stale.
    public var ageLine: String
    public var isStale: Bool
    public var rows: [Row]
    /// Models that couldn't be reached or aren't up yet, as the tool says it.
    public var problems: [String]

    public init(_ item: InitiationTimingItem, now: Date, timeZone tz: TimeZone) {
        let f = item.forecast
        let hrrr = (item.models ?? []).filter { $0.model == "HRRR" }
        let used = f?.runs ?? 0, hits = f?.runsWithStorm ?? 0
        let end = Self.date(item.windowEnd)

        if f == nil {
            kind = .summaryOnly
        } else if used == 0 {
            let failed = hrrr.contains { $0.status == "missing" }
                || (item.problems ?? []).contains { $0.contains("reached") && $0.contains("HRRR") }
            kind = failed ? .unreadable : .notYet
        } else if hrrr.filter({ $0.status == "already" }).count * 2 >= used {
            kind = .already
        } else {
            kind = f?.storm == true ? .storms : .quiet
        }

        details = []
        let count = "\(hits) of \(used) HRRR runs \(hits == 1 ? "has" : "have") a storm."
        switch kind {
        case .storms:
            if let a = Self.date(f?.early), let b = Self.date(f?.late) {
                headline = "Storms expected \(Self.span(Self.halfHour(a), Self.halfHour(b), tz: tz))"
            } else {
                headline = "Storms expected"
            }
            if let t = Self.date(f?.time) { details.append("Most likely around \(Self.both(Self.halfHour(t), tz: tz)).") }
            details.append(count)
            if let h = item.trendHours, abs(h) >= 1 {
                details.append("Over the last runs HRRR has moved \(h > 0 ? "later" : "earlier") by about \(Int(abs(h).rounded())) h.")
            }
        case .already:
            headline = "Models have storms from the first hour checked on"
            details.append(count)
        case .quiet:
            headline = "No storms expected" + (end.map { " through \(Self.both($0, tz: tz, day: true))" } ?? "")
            details.append(count)
        case .unreadable:
            headline = "No answer: the models couldn't be read"
            details.append("This doesn't mean no storms.")
        case .notYet:
            headline = "No answer yet: no HRRR run reaches these hours"
            details.append("This doesn't mean no storms.")
        case .summaryOnly:
            headline = item.summary ?? "No summary"
        }

        if let made = Self.date(item.generatedAt) {
            let age = now.timeIntervalSince(made)
            let checked = "Checked \(Self.local(made, tz: tz, day: true)) (\(Self.utc(made)))"
            if item.replay == true {
                (isStale, ageLine) = (true, "REPLAY of a past day · \(checked)")
            } else if age < -Self.clockSlack {
                (isStale, ageLine) = (true, "AGE UNKNOWN: the PC's clock looks wrong · \(checked)")
            } else {
                let over = end.map { $0 < now } ?? false
                isStale = over || age > Self.staleAfter
                ageLine = (over ? "OVER: these hours have passed · " : isStale ? "OLD FORECAST · " : "")
                    + "\(checked) · \(OfflineStore.ageText(since: made, now: now))"
            }
        } else {
            (isStale, ageLine) = (true, "AGE UNKNOWN")
        }

        rows = (item.models ?? []).map { m in
            var run = [m.model ?? "Model", m.run ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            if let t = Self.date(m.runTime) { run += " (\(Self.local(t, tz: tz)))" }
            if m.status == "missing" { return Row(run: run, text: "Couldn't be read", problem: true) }
            guard let t = Self.date(m.ciTime40dBZ) else {
                return Row(run: run, text: m.status == "quiet" ? "No storm" : "–", problem: false)
            }
            return Row(run: run, text: (m.status == "already" ? "Already there at " : "") + Self.both(t, tz: tz), problem: false)
        }
        problems = item.problems ?? []
    }

    // MARK: Times

    /// When the item was made, if it says so and that isn't in the future: the only age that counts, not the download's.
    public static func madeAt(_ item: InitiationTimingItem, now: Date = Date()) -> Date? {
        guard item.replay != true, let d = date(item.generatedAt), d.timeIntervalSince(now) < clockSlack else { return nil }
        return d
    }

    static func date(_ s: String?) -> Date? { s.flatMap { ISO8601DateFormatter().date(from: $0) } }

    static func halfHour(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 1800).rounded() * 1800) }

    /// "4:30 PM (2130Z)"
    static func both(_ d: Date, tz: TimeZone, day: Bool = false) -> String { "\(local(d, tz: tz, day: day)) (\(utc(d)))" }

    /// "Wed 4:00 PM to 6:30 PM (21Z to 2330Z)": a late-evening check is about the next day, so it names the day.
    static func span(_ a: Date, _ b: Date, tz: TimeZone) -> String {
        a == b ? "around \(both(a, tz: tz, day: true))" : "\(local(a, tz: tz, day: true)) to \(local(b, tz: tz)) (\(utc(a)) to \(utc(b)))"
    }

    static func local(_ d: Date, tz: TimeZone, day: Bool = false) -> String { text(d, tz, day ? "EEE h:mm a" : "h:mm a") }

    static func utc(_ d: Date) -> String {
        let z = TimeZone(identifier: "UTC")!
        return text(d, z, "mm") == "00" ? text(d, z, "HH") + "Z" : text(d, z, "HHmm") + "Z"
    }

    private static func text(_ d: Date, _ tz: TimeZone, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = format
        return f.string(from: d)
    }

    // MARK: Picture

    /// The picture's bytes when the feed carries it inside (`data:image/png;base64,…`). Slow enough to keep off the main thread.
    public static func embeddedPicture(_ url: String) -> Data? {
        guard url.hasPrefix("data:image/"), let comma = url.firstIndex(of: ","), url[..<comma].hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(url[url.index(after: comma)...]))
    }
}
