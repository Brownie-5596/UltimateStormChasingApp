import Foundation
import StormRadioCore

/// What Feed › Local already read aloud, and what to read next.
///
/// A post about people in danger is an item of its own here: neither the closure of its road nor an earlier rescue there makes
/// it silent. Only another post about people in danger, read from the same group in the last 30 minutes, does.
public struct LocalSpokenMemory: Sendable {
    public static let dangerWindow: TimeInterval = 30 * 60

    private var handled: Set<String> = []
    private var dangerRead: [(at: Date, reports: Set<String>)] = []

    public init() {}

    /// Counts everything here as handled, so it isn't read as a backlog.
    public mutating func skip(_ clusters: [LocalCluster]) {
        for c in clusters {
            handled.insert(c.speechKey)
            for r in c.reports { handled.insert(Self.key(r)) }
        }
    }

    /// What to read now, people in danger first.
    public func candidates(_ shown: [LocalCluster], policy: LocalSpeechPolicy, ranker: UrgencyRanker, you: GeoPoint?, now: Date) -> [LocalCluster] {
        var danger: [LocalCluster] = [], other: [LocalCluster] = []
        for c in shown {
            let posts = c.reports.filter { Self.inDanger($0, ranker) }
            let fresh = posts.filter { !handled.contains(Self.key($0)) }.map { Self.alone($0, ranker) }
                .filter { policy.shouldSpeak($0, alreadySpoken: [], you: you, now: now) }
            if !fresh.isEmpty, !readLately(c, now: now) {
                danger.append(fresh.max { ($0.trust, $0.shownAt) < ($1.trust, $1.shownAt) }!)
            }
            // The rest of the group, for what it says itself.
            let ids = Set(posts.map(\.id)), rest = c.reports.filter { !ids.contains($0.id) }
            guard !rest.isEmpty, !handled.contains(c.speechKey) else { continue }
            let own = posts.isEmpty ? c : LocalCluster(id: c.id, reports: rest, urgency: rest.map { ranker.rank($0) }.max { $0.level < $1.level }!)
            if policy.shouldSpeak(own, alreadySpoken: [], you: you, now: now) { other.append(own) }
        }
        return danger + other
    }

    /// Call after `reading` was put in the queue. `left`: the candidates there was no room for. People in danger and closures
    /// among those are read at the next check; everything else in `all` counts as handled.
    public mutating func read(_ reading: [LocalCluster], left: [LocalCluster], all: [LocalCluster], now: Date) {
        let waiting = left.filter { Self.isDanger($0) || $0.isLiveClosure }
        let keep = Set(waiting.map(\.id))
        for c in all {
            let read = reading.first { r in Self.isDanger(r) && c.reports.contains { Self.key($0) == r.id } }
            if let read {
                dangerRead.append((now, Set(c.reports.map(\.id))))
                // It said the road is closed, too.
                if read.road != nil { handled.insert(c.speechKey) }
            }
            if !keep.contains(c.id) { handled.insert(c.speechKey) }
            if !c.reports.contains(where: { keep.contains(Self.key($0)) }) {
                for r in c.reports { handled.insert(Self.key(r)) }
            }
        }
        dangerRead.removeAll { now.timeIntervalSince($0.at) >= Self.dangerWindow }
    }

    private func readLately(_ c: LocalCluster, now: Date) -> Bool {
        dangerRead.contains { d in now.timeIntervalSince(d.at) < Self.dangerWindow && c.reports.contains { d.reports.contains($0.id) } }
    }

    private static let prefix = "danger-"
    private static func key(_ r: LocalReport) -> String { prefix + r.id }
    private static func isDanger(_ c: LocalCluster) -> Bool { c.id.hasPrefix(prefix) }
    private static func alone(_ r: LocalReport, _ ranker: UrgencyRanker) -> LocalCluster {
        LocalCluster(id: key(r), reports: [r], urgency: ranker.rank(r))
    }

    private static func inDanger(_ r: LocalReport, _ ranker: UrgencyRanker) -> Bool {
        !r.isOld && r.road?.status != .reopened && ranker.rank(r).level == .critical
    }
}
