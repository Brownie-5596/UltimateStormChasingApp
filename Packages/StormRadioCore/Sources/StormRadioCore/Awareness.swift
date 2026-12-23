import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Notices when alerts stop arriving (no cell signal, NWS outage) so silence isn't mistaken for "all clear".
public struct ConnectionWatch: Sendable {
    /// When the "no connection" message was given (nil = connection is fine).
    public private(set) var lostSince: Date?

    public init() {}

    /// Call after each alert download attempt. Returns an announcement when no alert data has arrived for `minutes`
    /// (once), and once more when it is back. `problem` says why (server down or no internet); `onBackup` says the
    /// backup source is supplying warnings meanwhile.
    public mutating func check(lastSuccess: Date?, startedAt: Date, now: Date, minutes: Int,
                               problem: AlertDownloadProblem? = nil, onBackup: Bool = false) -> Announcement? {
        guard minutes > 0 else { lostSince = nil; return nil }
        let reference = max(lastSuccess ?? startedAt, startedAt)
        if now.timeIntervalSince(reference) >= Double(minutes) * 60 {
            guard lostSince == nil else { return nil }
            lostSince = now
            let (title, text) = Self.lostMessage(minutes: minutes, problem: problem, onBackup: onBackup)
            return Announcement(date: now, category: .system, title: title, spokenText: text, detailText: text,
                                mode: .toneThenSpeak, tone: .doubleBeep, priority: 7, canInterrupt: false, notify: true, kind: "connection")
        }
        guard let since = lostSince else { return nil }
        lostSince = nil
        let down = Int((now.timeIntervalSince(since) / 60 + Double(minutes)).rounded())
        let text = "Connection restored after about \(down) minute\(down == 1 ? "" : "s"). Alerts are up to date."
        return Announcement(date: now, category: .system, title: "Connection restored", spokenText: text, detailText: text,
                            mode: .speak, priority: 4, notify: false, kind: "connection")
    }

    /// The title and spoken text when alerts stop arriving.
    public static func lostMessage(minutes: Int, problem: AlertDownloadProblem?, onBackup: Bool) -> (String, String) {
        let span = "\(minutes) minute\(minutes == 1 ? "" : "s")"
        let backup = "Tornado, severe thunderstorm, flash flood and snow squall warnings are coming from the backup source, "
            + "the Iowa Environmental Mesonet. New blizzard, winter storm and other county-wide alerts won't come in until it's back."
        let missing = "You may not hear new warnings until it's back."
        switch problem {
        case .noInternet:
            return ("No internet connection",
                    "No internet connection. Ultimate Chase hasn't been able to download alerts for \(span). "
                    + "You may not hear new warnings until the connection comes back.")
        case .serverError, .serverNotAnswering:
            return ("The N W S alert server isn't answering",
                    "The N W S alert server isn't answering. Your internet is working. Ultimate Chase hasn't had new "
                    + "alerts from it for \(span). " + (onBackup ? backup : missing))
        case .other, nil:
            return ("No connection to the N W S",
                    "Ultimate Chase hasn't been able to download alerts for \(span). "
                    + (onBackup ? backup : "You may not hear new warnings until the connection comes back."))
        }
    }
}

/// Why an alert download failed, in the terms the spoken message and the retry use.
public enum AlertDownloadProblem: Equatable, Sendable {
    /// The server answered with an error (5xx: it's having trouble; 4xx: it refused).
    case serverError(Int)
    /// The server didn't answer in time, or the connection to it dropped, while the internet works.
    case serverNotAnswering
    /// No internet connection at all.
    case noInternet
    case other(String)

    public init(_ error: Error) {
        if let h = error as? HTTPError { self = .serverError(h.status); return }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff,
                 NSURLErrorCallIsActive, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                self = .noInternet
            case NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost,
                 NSURLErrorBadServerResponse:
                self = .serverNotAnswering
            default:
                self = .other(error.localizedDescription)
            }
            return
        }
        self = .other(error.localizedDescription)
    }

    /// Plain words for screens: "The N W S server answered with error 503."
    public var text: String {
        switch self {
        case .serverError(let code): return "The N W S alert server answered with error \(code). Your internet is working."
        case .serverNotAnswering: return "The N W S alert server isn't answering. Your internet is working."
        case .noInternet: return "No internet connection."
        case .other(let s): return s
        }
    }
}

/// How soon to try the NWS alerts again after a failure: sooner than the normal interval after a server error
/// (5 seconds, then 15), then back to normal.
public enum AlertRetry {
    public static let delays: [TimeInterval] = [5, 15]

    /// Seconds until the next quick retry, or nil to wait the normal interval. `failuresInARow` counts this one.
    public static func delay(after problem: AlertDownloadProblem?, failuresInARow: Int) -> TimeInterval? {
        guard let problem, failuresInARow >= 1, failuresInARow <= delays.count else { return nil }
        switch problem {
        case .serverError(let code) where code >= 500: return delays[failuresInARow - 1]
        case .serverNotAnswering: return delays[failuresInARow - 1]
        default: return nil
        }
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
