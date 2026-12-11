import Foundation
import ChaseKit
import StormRadioCore

/// Fatigue tracker: hours awake, hours driving, time since your last stop, and the "drive home" check.
public struct FatigueStatus: Equatable, Sendable {
    public var awakeHours: Double?
    public var drivingHours: Double
    /// Minutes since your last stop of 10 minutes or more (or since the chase started).
    public var minutesSinceStop: Double
    /// Moving right now (last point under 5 minutes old and over 5 mph).
    public var moving: Bool
    public var driveHome: DriveHome?

    public struct DriveHome: Equatable, Sendable {
        public var homeName: String
        public var miles: Double
        public var hours: Double
    }
}

public enum Fatigue {
    /// Rough road distance from a straight line.
    public static let roadFactor = 1.25

    public static func status(chaseStart: Date, wakeTime: Date?, points: [TrackPoint], homes: [HomePlace], homeMph: Double,
                              now: Date = Date()) -> FatigueStatus {
        let pts = points.filter { $0.time >= chaseStart && $0.time <= now }.sorted { $0.time < $1.time }
        let driving = ChaseStats.drivingSeconds(pts) / 3600
        let lastStopEnd = ChaseStats.stops(pts).last?.end ?? chaseStart
        // A stop that's still going on (parked now) resets the clock to now.
        var sinceStop = now.timeIntervalSince(lastStopEnd) / 60
        var moving = false
        if let last = pts.last, now.timeIntervalSince(last.time) < 300 {
            let prev = pts.count > 1 ? pts[pts.count - 2] : nil
            moving = (ChaseStats.mph(last, previous: prev) ?? 0) >= ChaseStats.movingMph
        }
        if let last = pts.last, now.timeIntervalSince(last.time) >= ChaseStats.stopMinutes * 60 { sinceStop = 0 }
        var home: FatigueStatus.DriveHome?
        if let here = pts.last, let h = homes.map({ ($0, Geo.distanceMiles($0.point, here.point)) }).min(by: { $0.1 < $1.1 }) {
            let miles = h.1 * roadFactor
            home = .init(homeName: h.0.name, miles: miles, hours: miles / max(20, homeMph))
        }
        return FatigueStatus(awakeHours: wakeTime.map { max(0, now.timeIntervalSince($0) / 3600) }, drivingHours: driving,
                             minutesSinceStop: max(0, sinceStop), moving: moving, driveHome: home)
    }

    /// "Drive home to Omaha is about 4 and a half hours. You've been up 15 hours, so you'd get home after 19 and a
    /// half hours awake." Spoken-friendly.
    public static func homeCheckText(_ s: FatigueStatus) -> String {
        guard let h = s.driveHome else { return "Set a home in Settings, Chasing, Chase log, to get the drive home check." }
        var text = "Drive home to \(h.homeName) is about \(hoursText(h.hours)), \(Int(h.miles.rounded())) miles."
        if let awake = s.awakeHours {
            let total = awake + h.hours
            text += " You've been up \(hoursText(awake)), so you'd get home after \(hoursText(total)) awake."
            if total >= 18 { text += " That's a long day. Think about a motel or a nap first." }
        }
        return text
    }

    /// "about 4 and a half hours", "45 minutes".
    public static func hoursText(_ h: Double) -> String {
        if h < 1 {
            let m = max(5, Int((h * 60 / 5).rounded()) * 5)
            return "\(m) minutes"
        }
        let half = (h * 2).rounded() / 2
        let whole = Int(half)
        if half - Double(whole) >= 0.5 { return "\(whole) and a half hours" }
        return whole == 1 ? "1 hour" : "\(whole) hours"
    }
}

/// Which gentle reminders are due. Keeps when each was last given so they don't repeat too often.
public struct FatigueAdvisor: Codable, Equatable, Sendable {
    public var lastAwakeReminder: Date?
    public var lastBreakReminder: Date?

    public init() {}

    public enum Reminder: Equatable, Sendable {
        case awake(hours: Double)
        case takeBreak(minutesDriving: Double)

        public var text: String {
            switch self {
            case .awake(let h):
                return "You've been up \(Fatigue.hoursText(h)). Check how you feel before the next drive."
            case .takeBreak(let m):
                return "You've been driving for \(Fatigue.hoursText(m / 60)) without a stop. Time for a short break when it's safe."
            }
        }
    }

    public mutating func due(_ s: FatigueStatus, settings: ChaseLogSettings, now: Date = Date()) -> [Reminder] {
        guard settings.fatigueReminders else { return [] }
        var out: [Reminder] = []
        if let awake = s.awakeHours, awake >= settings.awakeWarnHours,
           lastAwakeReminder.map({ now.timeIntervalSince($0) >= 3600 }) ?? true {
            lastAwakeReminder = now
            out.append(.awake(hours: awake))
        }
        if s.moving, s.minutesSinceStop >= settings.breakEveryHours * 60,
           lastBreakReminder.map({ now.timeIntervalSince($0) >= 30 * 60 }) ?? true {
            lastBreakReminder = now
            out.append(.takeBreak(minutesDriving: s.minutesSinceStop))
        }
        return out
    }
}

/// Starting and ending chases by themselves when you leave home / come back.
public enum AutoChase {
    public enum Action: Equatable, Sendable {
        case none
        case start
        /// End the open chase at this time (when you got back).
        case stop(at: Date)
    }

    /// - Parameters:
    ///   - backHomeSince: when the track first came back inside the home area (kept by the caller).
    public static func decide(settings: ChaseLogSettings, monitoring: Bool, profileName: String, last: TrackPoint?,
                              openChase: ChaseRecord?, backHomeSince: Date?, now: Date = Date()) -> Action {
        guard let last, now.timeIntervalSince(last.time) < 600, !settings.homes.isEmpty else { return .none }
        let home = settings.isHome(last.point)
        if let chase = openChase {
            guard chase.autoStarted, settings.autoStopMinutes > 0, home, let since = backHomeSince else { return .none }
            return now.timeIntervalSince(since) >= Double(settings.autoStopMinutes) * 60 ? .stop(at: since) : .none
        }
        guard settings.autoStart, monitoring, !home else { return .none }
        let want = settings.autoStartProfileContains.trimmingCharacters(in: .whitespaces).lowercased()
        guard want.isEmpty || profileName.lowercased().contains(want) else { return .none }
        return .start
    }
}
