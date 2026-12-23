import Foundation
import StormRadioCore
import HazardsCore

/// The states' road reports and the black ice estimate (spec 08, `HazardsCore`) for the router. A state whose reports
/// are old, incomplete, from the backup or not loaded makes closures and winter roads "not checked", and what it did
/// report still counts: a closed road stays closed until a newer report says otherwise.
public struct StateRoadHazards: RoadHazardProviding {
    let store: HazardStore
    let winter: WinterStore

    public init(store: HazardStore = .shared, winter: WinterStore = .shared) {
        self.store = store
        self.winter = winter
    }

    public func roadHazards(near point: GeoPoint, miles: Double, now: Date) async -> RoadHazards { read(near: point, miles: miles, now: now) }

    /// The states that matter for a place.
    public static func states(near p: GeoPoint, miles: Double) -> [HazardState] { HazardState.near(p, miles: miles) }

    public func read(near point: GeoPoint, miles: Double, now: Date) -> RoadHazards {
        let states = Self.states(near: point, miles: miles)
        var items: [RoadHazards.Item] = [], problems: [String] = [], oldest = now
        for s in states {
            let status = store.status(s)
            if let p = Self.problem(status, now: now) { problems.append(p) }
            guard let roads = status.roads, status.isKept(now: now), let age = status.age(now: now) else { continue }
            oldest = min(oldest, now.addingTimeInterval(-age))
            let old = status.freshness(now: now).isCurrent ? nil : RouteWords.ago(age)
            for r in roads.reports where Self.isNear(r, point, miles: miles) {
                if let i = Self.item(r, old: old, now: now) { items.append(i) }
            }
        }
        let check: RoadHazards.Check
        if states.isEmpty { check = .notChecked(why: "no state road reports here") }
        else if !problems.isEmpty { check = .notChecked(why: problems.joined(separator: "; ")) }
        else { check = .current(asOf: oldest) }

        // Thin ice is worked out from weather stations. Without readings there's no estimate, and in winter that's said.
        let obs = winter.obs.filter { $0.isFresh(now) && Geo.distanceMiles($0.point, point) <= miles + Self.iceMiles }
        items += obs.compactMap(Self.ice)
        var winterCheck = check
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago") ?? .current
        if obs.isEmpty, check.isCurrent, ![5, 6, 7, 8, 9].contains(cal.component(.month, from: now)) {
            winterCheck = .partial(asOf: oldest, missing: "black ice wasn't estimated, because no weather station readings are loaded")
        }
        return RoadHazards(checks: [.closures: check, .winter: winterCheck], items: items, area: .init(center: point, miles: miles))
    }

    // MARK: Can a state be trusted?

    /// Why a state's reports can't be called checked, or nil when they're complete and current.
    static func problem(_ s: RoadFeedStatus, now: Date) -> String? {
        guard !s.isTrustworthy(now: now) else { return nil }
        let name = s.state.name
        guard let roads = s.roads, let age = s.age(now: now) else { return "\(name)'s road reports aren't loaded" }
        if !s.freshness(now: now).isCurrent { return "\(name)'s road reports are from \(RouteWords.ago(age))" }
        if roads.backup { return "\(name)'s come from a backup without all closures" }
        if !roads.missing.isEmpty { return "\(name)'s are missing \(roads.missing.joined(separator: " and "))" }
        if let u = roads.undrawn { return "\(name) also reports \(u.joined(separator: ", ")), without a place" }
        return "\(name)'s are incomplete"
    }

    private static func isNear(_ r: RoadReport, _ p: GeoPoint, miles: Double) -> Bool {
        // The box around it, since a long straight line may only have points at its ends.
        let all = r.lines.flatMap { $0 } + r.areas.flatMap(\.outer) + (r.point.map { [$0] } ?? [])
        guard let b = Geo.bounds(all) else { return false }
        let q = GeoPoint(lat: min(max(p.lat, b.minLat), b.maxLat), lon: min(max(p.lon, b.minLon), b.maxLon))
        return Geo.distanceMiles(p, q) <= miles
    }

    // MARK: One report

    /// What a report means for driving. Nil = nothing (a dry road). `old`: the age, when it isn't current.
    static func item(_ r: RoadReport, old: String?, now: Date) -> RoadHazards.Item? {
        let kind: RoadHazards.Kind, effect: RoadHazards.Item.Effect
        var what: String
        switch (r.kind, r.condition) {
        case (.closed, _), (.condition, .closed):
            // The states mark some closed interchange ramps as the highway itself being closed.
            let maybeRamp = r.lines.isEmpty && r.place?.range(of: "^(At|Near) .*\\bramp\\b", options: [.regularExpression, .caseInsensitive]) != nil
            (kind, effect, what) = maybeRamp ? (.closures, .slows(3), "Road or ramp closed") : (.closures, .blocks, "Closed")
        case (.noTravel, _), (.condition, .noTravel):
            // Not closed, and you may already be in the area. Counted as three times as slow, so it's the last choice.
            (kind, effect, what) = (.closures, .slows(3), "No travel advised")
        case (.ramp, _): (kind, effect, what) = (.closures, .mention, "Ramp closed")
        case (.crash, _): (kind, effect, what) = (.closures, .mention, "Crash")
        case (.stuck, _): (kind, effect, what) = (.closures, .mention, "Stalled or stuck vehicle")
        case (.incident, _): (kind, effect, what) = (.closures, .mention, "Incident")
        case (.condition, let c):
            var slow = c == .ice || r.ice ? 1.6 : c == .covered ? 1.35 : c == .partlyCovered ? 1.15 : 1
            what = r.ice && c < .ice ? "Ice or slick spots" : c.label
            if r.lowVisibility {
                slow = max(slow, 1.35)
                what = c > .normal || r.ice ? "\(what), poor visibility" : "Blowing snow or poor visibility"
            }
            guard slow > 1 else { return nil }
            (kind, effect) = (.winter, .slows(slow))
        }
        let planned = r.isPlanned(now: now)
        let name = r.route ?? (r.areas.isEmpty ? nil : r.title)
        var title = planned ? "Announced, not in effect yet: \(what.lowercased())" : what
        if let name { title += ": \(name)" }
        if kind == .closures, let place = r.place { title += name == nil ? ": \(place)" : ", \(place)" }
        else if name == nil { title += ": \(r.title)" }
        if let old { title += " (as of \(old))" }
        return RoadHazards.Item(id: "511-\(r.id)", kind: kind, effect: planned ? .mention : effect, title: title, lines: r.lines, areas: r.areas,
                                point: r.point, road: .init(key: r.route.flatMap { RoadKeys.highways(in: $0, state: r.state.rawValue).first } ?? r.routeKey, name: r.route, direction: r.direction))
    }

    // MARK: Black ice

    static let iceMiles = 10.0

    private static func ice(_ o: RoadOb) -> RoadHazards.Item? {
        let risk = BlackIce.assess(o).risk
        guard risk != .none else { return nil }
        // The same words for every station, so a route says it once.
        let title = risk == .roads ? "Black ice likely on roads here (an estimate from weather stations)"
            : "Black ice likely on bridges here (an estimate from weather stations)"
        return RoadHazards.Item(id: "ice-\(o.id)", kind: .winter, effect: risk == .roads ? .slows(1.3) : .mention, title: title,
                                areas: [GeoPolygon(outer: Geo.circle(center: o.point, radiusMiles: iceMiles, segments: 24))])
    }
}
