import Foundation
import ChaseKit
import StormRadioCore
import MapCore
import LocalCore

/// Station readings, blowing snow areas, cameras and places to stop, for the winter layers. Safe from any thread.
public final class WinterStore: @unchecked Sendable {
    public static let shared = WinterStore()

    public struct Timed<T: Codable & Sendable>: Codable, Sendable {
        public var value: T
        public var at: Date
        public init(_ value: T, at: Date) { self.value = value; self.at = at }
    }

    private let lock = NSLock()
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private var _obs: [URL: [RoadOb]] = [:]
    private var _drift: Timed<[DriftArea]>?
    private var _refuges: [String: [Refuge]] = [:]
    private var _cameras: [HazardState: [RoadCamera]] = [:]
    private var _stuck: [LocalReport] = []
    private var _position: HazardPosition?

    private let roads: HazardStore
    private let bridges: () -> BridgeList
    private let towns: () -> [LocalTown]

    public init(roads: HazardStore = .shared, bridges: @escaping () -> BridgeList = { .shared }, towns: @escaping () -> [LocalTown] = { LocalGazetteer.shared.towns }) {
        self.roads = roads
        self.bridges = bridges
        self.towns = towns
    }

    public func setObs(_ obs: [RoadOb], from url: URL) { locked { _obs[url] = obs } }
    public var obs: [RoadOb] { locked { _obs.values.flatMap { $0 } } }

    public var drift: Timed<[DriftArea]>? {
        get { locked { _drift } }
        set { locked { _drift = newValue } }
    }

    /// `key` is a state, or "shelters".
    public func setRefuges(_ r: [Refuge], key: String) { locked { _refuges[key] = r } }
    /// Without the rest areas a state's alerts call closed (the alert's spot is up to half a mile off).
    public var refuges: [Refuge] {
        let closed = roads.closedStops
        return locked { _refuges.values.flatMap { $0 } }.filter { r in r.kind != .restArea || !closed.contains { Geo.distanceMiles($0, r.point) <= 1.5 } }
    }

    public func setCameras(_ c: [RoadCamera], state: HazardState) { locked { _cameras[state] = c } }
    public var cameras: [RoadCamera] { locked { _cameras.values.flatMap { $0 } } }
    public func camera(_ id: String) -> RoadCamera? { cameras.first { $0.id == id } }

    public var stuck: [LocalReport] {
        get { locked { _stuck } }
        set { locked { _stuck = newValue } }
    }

    /// Where the map's hazards are worked out from. Cards say so when it's old.
    public var position: HazardPosition? {
        get { locked { _position } }
        set { locked { _position = newValue } }
    }

    /// Any fresh station with likely ice or very low visibility. An old position only matters on the map then.
    public func anyIceOrWhiteout(now: Date) -> Bool {
        let all = obs
        return !Whiteout.low(all, limit: roads.settings.whiteoutMiles, now: now).isEmpty || all.contains { $0.isFresh(now) && BlackIce.assess($0).risk != .none }
    }

    // MARK: Driving alerts

    /// "Black ice likely on the bridge ahead".
    public func iceAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        guard roads.settings.iceAhead else { return [] }
        let here = roads.currentRoad(ctx, now: now)
        let station = BlackIce.risk(at: ctx.position, obs: obs, now: now)
        let reported = here.reports.first { $0.ice }
        guard station != nil || reported != nil else { return [] }
        var why = ""
        if let reported, let route = reported.route { why = " The state reports ice or slick spots on \(RoadText.spokenRoute(route))." }
        else if let s = station?.ob.surfaceF { why = " Pavement nearby is \(Int(s.rounded())) degrees." }
        else if let a = station?.ob.airF { why = " It's \(Int(a.rounded())) degrees with moisture around." }
        let state = here.state ?? CountyDirectory.nearest(to: ctx.position).flatMap { HazardState(rawValue: $0.state) } ?? .nd
        var out: [DrivingAlert] = []
        if let b = bridges().next(ctx, routes: here.routes, state: state, miles: 1) {
            // One id for all bridges: said once, then quiet for a while, or every creek would talk.
            out.append(DrivingAlert(id: "\(layerID).bridge", title: "Black ice likely on the bridge ahead · \(AheadOfMe.shortDistance(b.miles))",
                                    spoken: "Black ice is likely on the bridge ahead, \(AheadOfMe.spokenDistance(b.miles)).\(why)", miles: b.miles,
                                    systemImage: "thermometer.snowflake", color: IceLayer.colors[1], priority: 2, layerID: layerID))
        }
        if station?.call.risk == .roads || reported != nil {
            out.append(DrivingAlert(id: "\(layerID).road", title: "Black ice likely on this road", spoken: "Black ice is likely on this road.\(why)", miles: 0,
                                    systemImage: "thermometer.snowflake", color: IceLayer.colors[2], priority: 1, layerID: layerID))
        }
        return out
    }

    /// `ctx` when driving: then a closure on your own highway also counts for places further along it.
    public func whiteout(you: GeoPoint, ctx: AheadContext? = nil, now: Date) -> WhiteoutCall? {
        let limit = roads.settings.whiteoutMiles, obs = self.obs
        guard Whiteout.station(near: you, obs: obs, limit: limit, now: now) != nil else { return nil }
        return Whiteout.call(you: you, obs: obs, refuges: refuges, towns: towns(), limit: limit, now: now, pastClosure: roads.wayCheck(from: you, ctx: ctx, now: now))
    }

    /// The places to stop near you, whatever the weather (the settings page and the map card's "All places" list).
    public func places(near you: GeoPoint, count: Int = 12, now: Date = Date()) -> [WhiteoutCall.Choice] {
        Whiteout.choices(near: you, refuges: refuges, towns: towns(), count: count, pastClosure: roads.wayCheck(from: you, ctx: nil, now: now))
    }

    public func whiteoutAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        guard roads.settings.whiteoutAlert, let c = whiteout(you: ctx.position, ctx: ctx, now: now) else { return [] }
        return [Whiteout.alert(c, heading: ctx.heading, layerID: layerID)]
    }

    // MARK: Map data

    public func iceGeoJSON(you: HazardPosition?, now: Date) -> Data {
        var g = GeoJSONBuilder()
        let all = obs.filter { $0.isFresh(now) }
        for o in all {
            let c = BlackIce.assess(o)
            guard c.risk != .none else { continue }
            let p: [String: JSONValue] = ["id": .string(o.id), "risk": .int(c.risk.rawValue)]
            g.shape(GeoShape(ring: Geo.circle(center: o.point, radiusMiles: 10, segments: 32)), properties: p)
            g.point(o.point, properties: p)
        }
        // Single bridges only around you: there are 60,000.
        if let you {
            for b in bridges().near(you.point, miles: you.bridgeMiles(now)) {
                guard let r = BlackIce.risk(at: b.point, obs: all, now: now) else { continue }
                g.point(b.point, properties: ["bridge": .string(b.road), "id": .string(r.ob.id), "risk": .int(r.call.risk.rawValue)])
            }
        }
        return g.data
    }

    public func whiteoutGeoJSON(you: HazardPosition?, now: Date) -> Data {
        var g = GeoJSONBuilder()
        let limit = roads.settings.whiteoutMiles
        for o in Whiteout.low(obs, limit: limit, now: now) {
            g.point(o.point, properties: ["kind": "low", "id": .string(o.id), "label": .string("vis \(Whiteout.shortVisibility(o.visibilityMiles!))")])
        }
        if let you, let c = whiteout(you: you.point, now: now) {
            for x in c.choices {
                g.point(x.refuge.point, properties: ["kind": .string(x.refuge.kind.rawValue), "id": .string(x.id), "name": .string(x.refuge.name),
                                                     "note": .string((x.pastClosure ? "Seems to be past a road reported closed. " : "") + (x.refuge.note ?? "")), "label": .string(x.refuge.name)])
            }
        }
        return g.data
    }

    public func driftGeoJSON(shown: [(roads: StateRoads, old: Bool)], now: Date) -> Data {
        var g = GeoJSONBuilder()
        for a in drift?.value ?? [] where (a.end ?? now) >= now && (a.start ?? now) <= now.addingTimeInterval(36 * 3600) {
            g.shape(GeoShape(polygons: a.areas), properties: ["level": .int(a.level), "id": .string(a.id)])
        }
        for (roads, old) in shown {
            for r in roads.reports where r.lowVisibility {
                for l in r.lines { g.line(l, properties: RoadGeoJSON.props(r, old: old, now: now)) }
            }
        }
        return g.data
    }

    public func cameraGeoJSON() -> Data {
        var g = GeoJSONBuilder()
        for c in cameras { g.point(c.point, properties: ["id": .string(c.id)]) }
        return g.data
    }

    /// 511 stuck vehicles plus local reports.
    public func stuckGeoJSON(shown: [(roads: StateRoads, old: Bool)], now: Date) -> Data {
        var g = GeoJSONBuilder()
        for (roads, old) in shown {
            for r in roads.reports where r.kind == .stuck { if let m = r.marker { g.point(m, properties: RoadGeoJSON.props(r, old: old, now: now)) } }
        }
        for r in stuck {
            guard let p = r.place?.point else { continue }
            g.point(p, properties: ["local": .string(r.id), "kind": "stuck", "dim": .int(now.timeIntervalSince(r.postedAt) > 2 * 3600 ? 1 : 0)])
        }
        return g.data
    }

    static func localCard(_ r: LocalReport, now: Date, layerID: String) -> MapDetailCard {
        var actions: [MapDetailCard.Action] = []
        if let p = r.place?.point { actions.append(.init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(p))) }
        if let u = r.url.flatMap(URL.init(string:)), u.scheme == "https" { actions.append(.init("Open the post", systemImage: "safari", .openURL(u))) }
        return MapDetailCard(id: r.id, title: "Maybe a stuck driver", subtitle: "\(r.source), \(HazardWords.ago(now.timeIntervalSince(r.postedAt)))",
                             systemImage: "car.side.rear.and.exclamationmark", color: "#FF9500",
                             rows: [.init("Where", r.place?.label ?? ""), .init("Note", "From the words in a report. It may be wrong or already cleared.")],
                             text: r.text, actions: actions, layerID: layerID)
    }
}

extension HazardStore {
    var closedStops: [GeoPoint] { statuses.values.flatMap { $0.roads?.closedStops ?? [] } }

    /// Does a place seem to be past a road reported closed or in a no travel area? The real route isn't known, so this
    /// looks along the straight line there, and at closures ahead on your own road when the place is that way too.
    func wayCheck(from you: GeoPoint, ctx: AheadContext?, now: Date) -> (GeoPoint) -> Bool {
        let kept = statuses.filter { $0.value.isKept(now: now) }
        var closures: [RoadIndex.Entry] = [], ahead: Double?
        for (s, index) in indexes where kept[s] != nil {
            closures += index.blocked.filter { !$0.report.isPlanned(now: now) && RoadIndex.near($0, you, miles: 45) }
            if let ctx {
                for h in index.ahead(ctx, now: now, sameRoadMiles: 20, straightMiles: 5) where h.place != .crossing { ahead = min(ahead ?? h.miles, h.miles) }
            }
        }
        let found = closures, first = ahead
        // Areas you're already in don't tell places apart.
        let areas = found.filter { !$0.report.areas.isEmpty }.map { GeoShape(polygons: $0.report.areas) }.filter { !Geo.contains($0, you) }
        return { p in
            if let ctx, let first, Geo.distanceMiles(you, p) >= first - 0.5, RoadIndex.angle(Geo.bearing(from: you, to: p), ctx.heading) <= 60 { return true }
            if areas.contains(where: { Geo.contains($0, p) }) { return true }
            let end = Geo.project(p, origin: you), zero = Geo.LocalXY(x: 0, y: 0)
            let box = (s: min(you.lat, p.lat) - 0.01, n: max(you.lat, p.lat) + 0.01, w: min(you.lon, p.lon) - 0.01, e: max(you.lon, p.lon) + 0.01)
            return found.contains { c in
                guard c.south <= box.n, c.north >= box.s, c.west <= box.e, c.east >= box.w else { return false }
                if c.report.lines.isEmpty, c.report.areas.isEmpty, let q = c.report.point { return LineTools.distance(Geo.project(q, origin: you), zero, end).miles <= 0.25 }
                for l in c.report.lines + c.report.areas.map(\.outer) {
                    let q = l.map { Geo.project($0, origin: you) }
                    if zip(q, q.dropFirst()).contains(where: { LineTools.close($0, $1, zero, end, miles: 0.25) }) { return true }
                }
                return false
            }
        }
    }

    /// The road you're on, from the newest reports: its route numbers, and what the state says about it (only while
    /// that's recent).
    func currentRoad(_ ctx: AheadContext, now: Date) -> (routes: Set<String>, reports: [RoadReport], state: HazardState?) {
        var routes = Set<String>(), reports: [RoadReport] = [], state: HazardState?
        for (s, index) in indexes {
            let here = index.current(ctx)
            guard !here.isEmpty else { continue }
            routes.formUnion(here.compactMap(\.routeKey))
            state = s
            if let age = status(s).age(now: now), age <= 3 * 3600 { reports += here }
        }
        return (routes, reports, state)
    }
}
