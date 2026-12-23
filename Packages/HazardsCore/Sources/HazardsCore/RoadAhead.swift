import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// A closed road (or "no travel advised") found ahead.
public struct RoadAheadHit: Hashable, Sendable {
    public enum Place: Int, Sendable {
        /// You're on it.
        case on
        /// The road you're on, or the one straight ahead, runs into it.
        case ahead
        /// It only crosses your road ahead (matters if you plan to turn).
        case crossing
    }

    public var report: RoadReport
    public var place: Place
    public var miles: Double
    /// The same for closed pieces that touch, so one long closure is one alert, and a second one further on is its own.
    public var group: String

    public init(report: RoadReport, place: Place, miles: Double, group: String? = nil) {
        self.report = report
        self.place = place
        self.miles = miles
        self.group = group ?? report.id
    }
}

/// Finds closures ahead of you. Built off the main thread after each download and then only read.
///
/// The state feeds give the road's shape and name, so the road you're on is found from the same feed: a closure 8
/// miles up your own highway is found even around curves. Where that isn't known, the straight line ahead is used.
public struct RoadIndex: Sendable {
    struct Entry: Sendable {
        var report: RoadReport
        var key: String?
        var south: Double, west: Double, north: Double, east: Double
        var group = ""
    }

    /// Everything closed or "no travel advised".
    let blocked: [Entry]
    /// Every known road shape with a route number, to tell which road you're on.
    let roads: [Entry]

    public static let empty = RoadIndex(reports: [])

    public init(reports: [RoadReport]) {
        func entry(_ r: RoadReport) -> Entry? {
            let pts = r.lines.flatMap { $0 } + r.areas.flatMap(\.outer) + [r.point].compactMap { $0 }
            guard let f = pts.first else { return nil }
            var e = Entry(report: r, key: r.routeKey, south: f.lat, west: f.lon, north: f.lat, east: f.lon)
            for p in pts {
                e.south = min(e.south, p.lat); e.north = max(e.north, p.lat)
                e.west = min(e.west, p.lon); e.east = max(e.east, p.lon)
            }
            return e
        }
        blocked = Self.grouped(reports.filter { $0.kind == .closed || $0.kind == .noTravel }.compactMap(entry))
        roads = reports.filter { !$0.lines.isEmpty }.compactMap(entry).filter { $0.key != nil }
    }

    /// Gives closed pieces of one highway that touch the same group, named after the first of their ids.
    static func grouped(_ entries: [Entry]) -> [Entry] {
        var out = entries, parent = Array(entries.indices)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
        func ends(_ r: RoadReport) -> [GeoPoint] { r.lines.flatMap { [$0.first, $0.last].compactMap { $0 } } + [r.lines.isEmpty ? r.point : nil].compactMap { $0 } }
        func touch(_ a: Entry, _ b: Entry) -> Bool {
            let x = ends(a.report), y = ends(b.report)
            return x.contains { p in near(b, p, miles: 0.1) && (LineTools.distance(from: p, to: b.report.lines) <= 0.1 || y.contains { Geo.distanceMiles($0, p) <= 0.1 }) }
        }
        let same = Dictionary(grouping: entries.indices.filter { entries[$0].key != nil && entries[$0].report.areas.isEmpty }) {
            "\(entries[$0].report.state.rawValue)|\(entries[$0].key!)|\(entries[$0].report.kind.rawValue)"
        }
        for list in same.values where list.count > 1 {
            for (n, i) in list.enumerated() {
                for j in list.dropFirst(n + 1) where root(i) != root(j) {
                    let a = entries[i], b = entries[j]
                    if let x = a.report.direction, let y = b.report.direction, x != y { continue }
                    if touch(a, b) || touch(b, a) { parent[root(j)] = root(i) }
                }
            }
        }
        var names: [Int: String] = [:]
        for i in entries.indices { let r = root(i); names[r] = min(names[r] ?? entries[i].report.id, entries[i].report.id) }
        for i in entries.indices { out[i].group = names[root(i)]! }
        return out
    }

    static func near(_ e: Entry, _ p: GeoPoint, miles: Double) -> Bool {
        let dLat = miles / 69, dLon = miles / (69 * max(0.2, cos(p.lat * .pi / 180)))
        return e.south - dLat <= p.lat && e.north + dLat >= p.lat && e.west - dLon <= p.lon && e.east + dLon >= p.lon
    }

    static func angle(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    /// Reported for the other side of the road only. Highways wander, so only a clearly opposite direction counts.
    static func isOtherWay(_ r: RoadReport, heading: Double) -> Bool { r.direction.map { angle($0, heading) > 120 } ?? false }

    /// In your own frame: y = miles ahead, x = miles to the right.
    static func frame(_ p: GeoPoint, _ ctx: AheadContext) -> Geo.LocalXY {
        let (along, offset) = AheadOfMe.alongAndOffset(p, ctx)
        return Geo.LocalXY(x: offset, y: along)
    }

    /// Angle between a piece of road and your heading, either way along it (0…90).
    static func tilt(_ a: Geo.LocalXY, _ b: Geo.LocalXY) -> Double {
        abs(atan2(abs(b.x - a.x), abs(b.y - a.y))) * 180 / .pi
    }

    /// The nearest part of a–b that is ahead, within `max` miles and inside a cone `side + spread × miles` wide.
    static func clip(_ a: Geo.LocalXY, _ b: Geo.LocalXY, side: Double, spread: Double, max: Double) -> Double? {
        var lo = 0.0, hi = 1.0
        // Keep the part of 0…1 where f ≤ 0; f is linear from f0 to f1.
        func keep(_ f0: Double, _ f1: Double) {
            if f0 <= 0 && f1 <= 0 { return }
            if f0 > 0 && f1 > 0 { lo = 1; hi = 0; return }
            let t = f0 / (f0 - f1)
            if f0 > 0 { lo = Swift.max(lo, t) } else { hi = Swift.min(hi, t) }
        }
        keep(0.01 - a.y, 0.01 - b.y)
        keep(a.y - max, b.y - max)
        keep(a.x - side - spread * a.y, b.x - side - spread * b.y)
        keep(-a.x - side - spread * a.y, -b.x - side - spread * b.y)
        guard lo <= hi else { return nil }
        func dist(_ t: Double) -> Double {
            let x = a.x + t * (b.x - a.x), y = a.y + t * (b.y - a.y)
            return (x * x + y * y).squareRoot()
        }
        return Swift.min(dist(lo), dist(hi))
    }

    /// The route numbers of the road you're driving on (several where highways share pavement; empty on county roads).
    public func currentRoutes(_ ctx: AheadContext) -> Set<String> { Set(currentEntries(ctx).compactMap(\.key)) }

    /// What the state says about the piece of road you're on.
    public func current(_ ctx: AheadContext) -> [RoadReport] { currentEntries(ctx).map(\.report).filter { !Self.isOtherWay($0, heading: ctx.heading) } }

    private func currentEntries(_ ctx: AheadContext) -> [Entry] {
        let origin = Geo.LocalXY(x: 0, y: 0)
        return roads.filter { e in
            guard Self.near(e, ctx.position, miles: 0.1) else { return false }
            for line in e.report.lines {
                var a = Self.frame(line[0], ctx)
                for p in line.dropFirst() {
                    let b = Self.frame(p, ctx)
                    if LineTools.distance(origin, a, b).miles <= 0.06, Self.tilt(a, b) <= 35 { return true }
                    a = b
                }
            }
            return false
        }
    }

    /// Closures ahead, nearest first; one for each road.
    public func ahead(_ ctx: AheadContext, now: Date, sameRoadMiles: Double, straightMiles: Double) -> [RoadAheadHit] {
        let mine = currentRoutes(ctx)
        var best: [String: RoadAheadHit] = [:]
        for e in blocked where Self.near(e, ctx.position, miles: max(sameRoadMiles, straightMiles) + 0.5) {
            let r = e.report
            guard !r.isPlanned(now: now), !Self.isOtherWay(r, heading: ctx.heading) else { continue }
            guard let (place, miles) = Self.find(e, ctx, mine: mine, sameRoad: sameRoadMiles, straight: straightMiles) else { continue }
            let hit = RoadAheadHit(report: r, place: place, miles: miles, group: e.group)
            let key = "\(r.kind.rawValue)|\(e.key ?? r.id)"
            if let old = best[key], (old.place.rawValue, old.miles) <= (place.rawValue, miles) { continue }
            best[key] = hit
        }
        return best.values.sorted { ($0.place.rawValue, $0.miles, $0.report.id) < ($1.place.rawValue, $1.miles, $1.report.id) }
    }

    private static func find(_ e: Entry, _ ctx: AheadContext, mine: Set<String>, sameRoad: Double, straight: Double) -> (RoadAheadHit.Place, Double)? {
        let r = e.report
        let same = e.key.map(mine.contains) ?? false
        // On a known highway, another road beside it (a frontage road, an old highway) needs to line up better.
        let strict = !mine.isEmpty && !same
        let side = strict ? 0.03 : 0.05, spread = strict ? 0.02 : 0.04
        let straight = strict ? min(straight, 2.5) : straight
        if !r.areas.isEmpty {
            let shape = GeoShape(polygons: r.areas)
            if Geo.contains(shape, ctx.position) { return (.on, 0) }
            var far = ctx
            far.lookaheadMiles = straight
            return AheadOfMe.firstCrossing(r.areas.map(\.outer), ctx: far, closeRings: true).map { (.ahead, $0.miles) }
        }
        if r.lines.isEmpty {
            guard let p = r.point.map({ frame($0, ctx) }) else { return nil }
            if same { return clip(p, p, side: 0.1, spread: 1.7, max: sameRoad).map { (.ahead, $0) } }
            return clip(p, p, side: 0.08, spread: 0.05, max: straight).map { (strict && e.key != nil ? .crossing : .ahead, $0) }
        }
        let origin = Geo.LocalXY(x: 0, y: 0)
        var ahead: Double?, crossing: Double?
        for line in r.lines where line.count >= 2 {
            var a = frame(line[0], ctx)
            for p in line.dropFirst() {
                let b = frame(p, ctx)
                defer { a = b }
                // A road that cuts across your highway at a slant only crosses it.
                let slant = strict && tilt(a, b) > 12 && min(a.x, b.x) < -0.05 && max(a.x, b.x) > 0.05
                let lined = tilt(a, b) <= 35 && !slant
                if lined, LineTools.distance(origin, a, b).miles <= (strict ? 0.025 : 0.05) { return (.on, 0) }
                if same, let m = clip(a, b, side: 0.05, spread: 1.7, max: sameRoad) { ahead = min(ahead ?? m, m) }
                if lined, let m = clip(a, b, side: side, spread: spread, max: straight) { ahead = min(ahead ?? m, m) }
                if !lined, !same, (a.x <= 0) != (b.x <= 0) {
                    let y = a.y + (b.y - a.y) * (-a.x) / (b.x - a.x)
                    if y > 0.02, y <= min(2, straight) { crossing = min(crossing ?? y, y) }
                }
            }
        }
        if let ahead { return (.ahead, ahead) }
        return crossing.map { (.crossing, $0) }
    }
}

/// Turns what's ahead into the map's driving alerts.
public enum RoadAheadWords {
    static let nearMiles = 2.0

    public static func alert(_ hit: RoadAheadHit, age: TimeInterval?, layerID: String) -> DrivingAlert {
        let r = hit.report
        let closed = r.kind == .closed
        let area = !r.areas.isEmpty
        let name = r.route ?? (area ? nil : "the road")
        let spokenName = r.route.map(RoadText.spokenRoute) ?? "the road"
        // The states mark some closed interchange ramps as "road closed" on the highway itself.
        let maybeRamp = closed && r.lines.isEmpty && (r.place.map { RoadText.matches("^(At|Near) .*\\bramp\\b", $0) } ?? false)
        let what = maybeRamp ? "road or ramp closed" : closed ? "road closed" : "no travel advised"
        let far = hit.miles > nearMiles
        // Asked again when it gets near, so a miss the first time isn't the only chance.
        let stage = hit.place == .on ? "on" : hit.place == .crossing ? "cross" : far ? "far" : "near"
        let id = "\(layerID).\(r.kind.rawValue).\(hit.group).\(stage)"
        let old = age.map { $0 > RoadFeedStatus.currentFor } ?? false
        let ageShort = old ? " · from \(HazardWords.ago(age!))" : ""
        let ageSpoken = old ? " That report is \(HazardWords.spokenAge(age!)) old." : ""
        var title: String, spoken: String
        switch hit.place {
        case .on:
            title = area ? (closed ? "Roads closed in this area" : "In a no travel advised area") : "\(name!): \(what) here"
            spoken = area ? (closed ? "Careful. Roads are reported closed in \(r.place ?? "this area")." : "You're in a no travel advised area.")
                : closed ? "Careful. \(Spoken.capitalizeFirst(spokenName)) is reported closed where you are." : "No travel is advised on \(spokenName)."
        case .ahead:
            title = "\(Spoken.capitalizeFirst(what)) ahead" + (name.map { r.route == nil ? "" : " on \($0)" } ?? "") + " · \(AheadOfMe.shortDistance(hit.miles))"
            spoken = "\(Spoken.capitalizeFirst(what)) ahead" + (r.route == nil ? "" : " on \(spokenName)") + ", \(AheadOfMe.spokenDistance(hit.miles))."
        case .crossing:
            title = "\(Spoken.capitalizeFirst(name ?? "Crossroad")): \(what) at the crossing · \(AheadOfMe.shortDistance(hit.miles))"
            spoken = "\(Spoken.capitalizeFirst(spokenName)), \(AheadOfMe.spokenDistance(hit.miles)), is reported \(closed ? "closed" : "no travel advised")."
        }
        title += ageShort
        spoken += ageSpoken
        return DrivingAlert(id: id, title: title, spoken: spoken, miles: hit.miles, systemImage: closed ? "nosign" : "exclamationmark.octagon.fill",
                            color: closed ? RoadCondition.closed.color : RoadCondition.noTravel.color,
                            priority: hit.place == .crossing ? 1 : 3, speak: hit.place != .crossing, layerID: layerID)
    }
}
