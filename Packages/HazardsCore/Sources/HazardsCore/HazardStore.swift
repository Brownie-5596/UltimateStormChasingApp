import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// What the map layers read: the last road reports of each state and their ages. Safe from any thread.
public final class HazardStore: @unchecked Sendable {
    public static let shared = HazardStore()
    public init() {}

    private let lock = NSLock()
    private var _statuses: [HazardState: RoadFeedStatus] = [:]
    private var _indexes: [HazardState: RoadIndex] = [:]
    private var _byID: [String: RoadReport] = [:]
    private var _settings = HazardsSettings()

    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    public var settings: HazardsSettings {
        get { locked { _settings } }
        set { locked { _settings = newValue } }
    }

    var indexes: [HazardState: RoadIndex] { locked { _indexes } }
    /// The highways you're on, from every state's road report ("I94", "ND18").
    public func currentRoutes(_ ctx: AheadContext) -> Set<String> { indexes.values.reduce(into: []) { $0.formUnion($1.currentRoutes(ctx)) } }
    public var statuses: [HazardState: RoadFeedStatus] { locked { _statuses } }
    public func status(_ s: HazardState) -> RoadFeedStatus { locked { _statuses[s] ?? RoadFeedStatus(state: s) } }
    public func report(_ id: String) -> RoadReport? { locked { _byID[id] } }

    /// A good download, or a saved copy read at startup. Builds the lookup, so call it off the main thread.
    public func set(_ roads: StateRoads, triedAt: Date? = nil) {
        let index = RoadIndex(reports: roads.reports)
        locked {
            let state = roads.state
            if let old = _statuses[state]?.roads {
                guard old.checked <= roads.checked else { return }
                for r in old.reports { _byID[r.id] = nil }
            }
            var s = _statuses[state] ?? RoadFeedStatus(state: state)
            s.roads = roads
            if let triedAt { s.lastTry = triedAt; s.error = nil }
            _statuses[state] = s
            _indexes[state] = index
            for r in roads.reports { _byID[r.id] = r }
        }
    }

    /// A failed try: what we had stays, with its age.
    public func fail(_ state: HazardState, _ message: String, at now: Date) {
        locked {
            var s = _statuses[state] ?? RoadFeedStatus(state: state)
            s.lastTry = now
            s.error = message
            _statuses[state] = s
        }
    }

    /// Everything still worth showing, with each state's age.
    public func shown(now: Date) -> [(roads: StateRoads, old: Bool)] {
        locked { Array(_statuses.values) }.sorted { $0.state.rawValue < $1.state.rawValue }.compactMap { s in
            guard let roads = s.roads, s.isKept(now: now) else { return nil }
            return (roads, !s.freshness(now: now).isCurrent)
        }
    }

    // MARK: Driving alerts

    public func roadAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        let (indexes, statuses, s) = locked { (_indexes, _statuses, _settings) }
        guard s.closedAhead || s.noTravelAhead else { return [] }
        var out: [DrivingAlert] = []
        for (state, index) in indexes {
            // Old closures still count (with their age): a road that was closed an hour ago probably still is.
            guard let status = statuses[state], status.isKept(now: now), let age = status.age(now: now) else { continue }
            for hit in index.ahead(ctx, now: now, sameRoadMiles: s.sameRoadMiles, straightMiles: s.straightMiles)
            where hit.report.kind == .closed ? s.closedAhead : s.noTravelAhead {
                out.append(RoadAheadWords.alert(hit, age: age, layerID: layerID))
            }
        }
        return out
    }

    // MARK: Status for people

    /// The map banner: only when something near you couldn't be checked. Nil when all is well.
    public func problemText(states: [HazardState], now: Date) -> String? {
        let bad = states.map(status).filter { $0.lastTry != nil && !$0.isTrustworthy(now: now) }
        guard !bad.isEmpty else { return nil }
        let parts = bad.map { s -> String in
            guard let age = s.age(now: now), let roads = s.roads else { return "\(s.state.rawValue) couldn't be checked" }
            if !s.freshness(now: now).isCurrent { return "\(s.state.rawValue) is from \(HazardWords.ago(age))" }
            if let u = roads.undrawn { return "\(s.state.rawValue) also reports \(u.joined(separator: ", ")), which the map can't draw" }
            return roads.backup ? "\(s.state.rawValue) is from a backup without all closures" : "\(s.state.rawValue) is incomplete"
        }
        return "Road reports: \(parts.joined(separator: "; ")). Roads may be closed without showing here."
    }
}

// MARK: - Map data

public enum RoadGeoJSON {
    static func props(_ r: RoadReport, old: Bool, now: Date) -> [String: JSONValue] {
        ["id": .string(r.id), "kind": .string(r.kind.rawValue), "cond": .int(r.condition.rawValue), "dim": .int(old || r.isPlanned(now: now) ? 1 : 0),
         "label": .string(r.route ?? "")]
    }

    /// Lines, areas and icons for some kinds of reports.
    public static func build(_ shown: [(roads: StateRoads, old: Bool)], now: Date, lines: Bool = true, where keep: (RoadReport) -> Bool) -> Data {
        var g = GeoJSONBuilder()
        for (roads, old) in shown {
            for r in roads.reports where keep(r) {
                let p = props(r, old: old, now: now)
                if lines {
                    for l in r.lines { g.line(l, properties: p) }
                    if !r.areas.isEmpty { g.shape(GeoShape(polygons: r.areas), properties: p) }
                }
                if !lines || r.kind == .closed || r.kind == .noTravel, let m = r.marker { g.point(m, properties: p) }
            }
        }
        return g.data
    }

    public static func closures(_ s: [(roads: StateRoads, old: Bool)], now: Date) -> Data {
        build(s, now: now) { $0.kind == .closed || $0.kind == .noTravel }
    }

    public static func conditions(_ s: [(roads: StateRoads, old: Bool)], now: Date, showNormal: Bool) -> Data {
        build(s, now: now) { $0.kind == .condition && ($0.condition > .normal || (showNormal && $0.condition == .normal)) }
    }

    public static func incidents(_ s: [(roads: StateRoads, old: Bool)], now: Date) -> Data {
        build(s, now: now, lines: false) { $0.kind == .crash || $0.kind == .incident || $0.kind == .ramp }
    }
}
