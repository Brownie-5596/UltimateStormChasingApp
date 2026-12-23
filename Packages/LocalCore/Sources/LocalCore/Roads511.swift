import Foundation
import StormRadioCore

/// A closure from a state's 511, in the few words this module needs. The app fills these in from the road reports it
/// already downloads (spec 08).
public struct OfficialClosure: Hashable, Sendable, Identifiable {
    public var id: String
    /// "ND".
    public var state: String
    /// "US 81".
    public var route: String?
    /// "US81", "I29", "ND5".
    public var routeKey: String?
    public var title: String
    public var place: String?
    public var noTravel: Bool
    public var updated: Date?
    /// The closed stretch, or its point.
    public var lines: [[GeoPoint]]

    public init(id: String, state: String, route: String? = nil, routeKey: String? = nil, title: String, place: String? = nil,
                noTravel: Bool = false, updated: Date? = nil, lines: [[GeoPoint]] = []) {
        self.id = id
        self.state = state
        self.route = route
        self.routeKey = routeKey
        self.title = title
        self.place = place
        self.noTravel = noTravel
        self.updated = updated
        self.lines = lines
    }

    /// Miles from a point to the closed stretch.
    public func miles(to p: GeoPoint) -> Double? {
        var best: Double?
        func keep(_ d: Double) { best = min(best ?? d, d) }
        for l in lines {
            let xy = l.map { Geo.project($0, origin: p) }
            for (i, b) in xy.enumerated() {
                keep((b.x * b.x + b.y * b.y).squareRoot())
                guard i > 0 else { continue }
                let a = xy[i - 1]
                let dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
                guard len > 0 else { continue }
                let t = max(0, min(1, -(a.x * dx + a.y * dy) / len))
                let x = a.x + t * dx, y = a.y + t * dy
                keep((x * x + y * y).squareRoot())
            }
        }
        return best
    }
}

/// What the app knows from 511 right now.
public struct Official511: Sendable {
    public var closures: [OfficialClosure]
    /// States whose road reports are complete and current, so "not in 511" can be said.
    public var currentStates: Set<String>

    public init(closures: [OfficialClosure] = [], currentStates: Set<String> = []) {
        self.closures = closures
        self.currentStates = currentStates
    }

    /// How a road post compares with the state's own road reports.
    public enum Match: Hashable, Sendable {
        /// 511 lists the same closure.
        case listed(OfficialClosure)
        /// The post says it's open again, but 511 still lists it closed.
        case stillListed(OfficialClosure)
        /// 511 is current and doesn't list it.
        case notListed(state: String)
        /// 511 lists the same road closed, but on another stretch as far as the app can tell (a post often names only
        /// the ends of a long closure).
        case listedElsewhere(OfficialClosure)
        /// 511 is current and doesn't list it, but the post only gives the source's own area, which can cross a state line.
        case notListedNearby(state: String)
        /// A road 511 doesn't cover: county roads and town streets.
        case notCovered(state: String)
        /// 511 for that state couldn't be checked, or isn't current.
        case notChecked(state: String?)
        /// 511 lists a closure near there that names no road, so it may be this one.
        case listedUnnamed(OfficialClosure)

        public var text: String {
            switch self {
            case .listed(let c): return "511 also lists it: \(c.title)"
            case .stillListed(let c): return "511 still lists it closed: \(c.title)"
            case .notListed(let s): return "Not in \(s) 511"
            case .listedElsewhere(let c): return "\(c.state) 511 lists \(c.route ?? "this road") closed, maybe another stretch: \(c.title)"
            case .notListedNearby(let s): return "Not in \(s) 511, but the post doesn't say where"
            case .notCovered(let s): return "Not in \(s) 511, which mostly covers state highways"
            case .notChecked(let s): return s.map { "\($0) 511 couldn't be checked" } ?? "511 not checked: no place given"
            case .listedUnnamed(let c): return "\(c.state) 511 lists a closure there without a road name: \(c.title)"
            }
        }

        public var closure: OfficialClosure? {
            switch self {
            case .listed(let c), .stillListed(let c), .listedElsewhere(let c), .listedUnnamed(let c): return c
            default: return nil
            }
        }
    }

    /// The same road? "HWY2" (the post only said "Highway 2") matches US 2 or ND 2, never a county road.
    public static func sameRoute(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        if a == b { return true }
        func number(_ s: String) -> Substring { s.drop { !$0.isNumber } }
        guard number(a) == number(b), !number(a).isEmpty else { return false }
        return (a.hasPrefix("HWY") || b.hasPrefix("HWY")) && !a.hasPrefix("CR") && !b.hasPrefix("CR")
    }

    /// How far apart the post's place and the closed stretch may be: a town post names the nearest town, not the spot.
    static func reach(_ p: LocalPlacePrecision?) -> Double {
        switch p {
        case .exact: return 10
        case .town: return 20
        case .county: return 35
        default: return 60
        }
    }

    /// nil when the group isn't about a road, or when a post says it reopened and 511 doesn't list it.
    public func match(_ c: LocalCluster) -> Match? {
        guard let road = c.road else { return nil }
        let place = c.place
        guard let state = place?.state ?? place?.resolvedCounty?.state else { return .notChecked(state: nil) }
        let reopened = road.status == .reopened
        let key = road.routeKey
        // Only a named road can be matched: a closure somewhere near isn't the same closure.
        if let key {
            let near = closures.filter { $0.state == state && Self.sameRoute(key, $0.routeKey) }.compactMap { cl -> (OfficialClosure, Double)? in
                guard let p = c.point else { return (cl, 0) }
                guard let d = cl.miles(to: p), d <= Self.reach(place?.precision) else { return nil }
                return (cl, d)
            }
            if let best = near.min(by: { ($0.0.noTravel ? 1 : 0, $0.1) < ($1.0.noTravel ? 1 : 0, $1.1) })?.0 {
                return reopened ? .stillListed(best) : .listed(best)
            }
            // The same road, closed somewhere else in the state: say that, never "not in 511".
            let elsewhere = closures.filter { $0.state == state && !$0.noTravel && Self.sameRoute(key, $0.routeKey) }
            if let p = c.point, let other = elsewhere.min(by: { ($0.miles(to: p) ?? 999) < ($1.miles(to: p) ?? 999) }) { return .listedElsewhere(other) }
        }
        // A closure without a road's name (South Dakota has them) could be this one: never "not in 511" then.
        let unnamed = closures.filter { cl in
            guard cl.state == state, cl.routeKey == nil else { return false }
            guard let p = c.point, let d = cl.miles(to: p) else { return true }
            return d <= Self.reach(place?.precision)
        }
        if let one = unnamed.first { return .listedUnnamed(one) }
        guard currentStates.contains(state) else { return .notChecked(state: state) }
        // Next to a post that says it reopened, "not in 511" would read as "it's open".
        if c.reopenReport != nil { return nil }
        if place?.precision?.isRough == true { return .notListedNearby(state: state) }
        return key == nil || key!.hasPrefix("CR") ? .notCovered(state: state) : .notListed(state: state)
    }
}
