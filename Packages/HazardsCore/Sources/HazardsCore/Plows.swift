import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// Where a plow was at one time, with the picture it took there if there is one.
public struct PlowFix: Codable, Hashable, Sendable {
    public var at: Date
    public var point: GeoPoint
    public var picture: URL?
    public init(at: Date, point: GeoPoint, picture: URL? = nil) { self.at = at; self.point = point; self.picture = picture }
}

/// One state plow truck and where it has been, oldest first.
public struct Plow: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var state: HazardState
    /// "US 20", as the state says it.
    public var route: String?
    /// "East".
    public var heading: String?
    /// "salt and brine", when the state says it's spreading.
    public var spreading: String?
    public var fixes: [PlowFix]

    public var last: PlowFix? { fixes.last }
    /// Newest first.
    public var pictures: [PlowFix] { fixes.reversed().filter { $0.picture != nil } }
}

public enum PlowFeeds {
    /// No feed was found for South Dakota.
    public static let states: [HazardState] = [.nd, .mn, .ia, .ne, .ks]

    static let iowa = "https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services/"

    /// Iowa's pictures are a second list, with the truck's place and time for the past hour. Only near you: it's long.
    public static func requests(_ s: HazardState, near p: GeoPoint?) -> [(url: URL, body: Data?)] {
        switch s {
        case .nd: return [(URL(string: "https://travelfiles.dot.nd.gov/geojson/trucks/trucks_trails.json")!, nil)]
        case .mn: return [(URL(string: "https://api-511x-mn.carsprogram.org/avl/map-features")!, nil)]
        case .ia:
            var out = [URL(string: iowa + "AVL_Direct_View/FeatureServer/0/query?where=1%3D1&outFields=LABEL,XPOSITION,YPOSITION,HEADING,ROUTE_NAME,ACTIVE_MATERIAL,MODIFIEDDT&returnGeometry=false&f=json")!]
            if let p {
                let box = String(format: "%.1f,%.1f,%.1f,%.1f", p.lon - 1.6, p.lat - 1.2, p.lon + 1.6, p.lat + 1.2)
                out.append(URL(string: iowa + "AVL_Images_Past_1HR_View/FeatureServer/0/query?where=1%3D1&outFields=PHOTO_ANUMBER,PHOTO_LATITUDE,PHOTO_LONGITUDE,PHOTO_FILEDATE,SECURE_PHOTO_URL,ROUTE_NAME&returnGeometry=false&geometry=\(box)&geometryType=esriGeometryEnvelope&inSR=4326&orderByFields=PHOTO_FILEDATE%20DESC&resultRecordCount=2000&f=json")!)
            }
            return out.map { ($0, nil) }
        case .ne, .ks:
            let query = "query MapFeatures($input: MapFeaturesArgs!){ mapFeaturesQuery(input:$input){ mapFeatures{ title uri __typename features{ geometry } "
                + "... on Plow { heading lastUpdated{ timestamp } views(limit:5, plowType:\"plowCameras\"){ uri ... on PlowCameraView { url lastUpdated{ timestamp } } } } } error{ message type } } }"
            return CastleRock.url(s).map { [($0, CastleRock.request(s, layers: ["plowCameras"], query: query))] } ?? []
        case .sd: return []
        }
    }

    public static func parse(_ data: Data, state: HazardState) throws -> [Plow] {
        let feed = "\(state.name)'s plow list"
        switch state {
        case .nd:
            // "messageTime" is UTC. The number next to it is 6 hours off.
            var trucks: [String: [(PlowFix, [String: Any])]] = [:]
            for f in try J.features(data, feed) {
                guard let p = f["properties"] as? [String: Any], let id = J.text(p["vehicleId"]), let at = J.local(p["messageTime"], zone: "UTC"),
                      let point = J.geometry(f["geometry"]).point else { continue }
                let file = J.text(p["cameraFileName"])?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
                trucks[id, default: []].append((PlowFix(at: at, point: point, picture: file.flatMap { URL(string: "https://travelfiles.dot.nd.gov/truck_images/\($0)") }), p))
            }
            return trucks.compactMap { id, list in
                let newest = list.max { $0.0.at < $1.0.at }?.1
                return make(id, state, nil, J.num(newest?["heading"]).map(compass), nil, list.map(\.0))
            }
        case .mn:
            return try J.features(data, feed).compactMap { f in
                guard let p = f["properties"] as? [String: Any], let id = J.text(p["vehicleName"]) ?? J.text(p["id"]) else { return nil }
                var fixes = ((p["statuses"] as? [[String: Any]]) ?? []).compactMap { s in fix(J.position(s["coordinates"]), J.millis(s["timestamp"]), s["imageRef"]) }
                if let now = fix(J.position([p["longitude"] ?? 0, p["latitude"] ?? 0]), J.millis(p["timestamp"]), p["imageRef"]) { fixes.append(now) }
                return make(id, state, J.text(p["routeDesignator"]), J.text(p["headingString"]), nil, fixes)
            }
        case .ia:
            guard let list = try J.object(data, feed)["features"] as? [[String: Any]] else { throw HazardFeedError.notTheFeed(feed) }
            var trucks: [String: (route: String?, heading: String?, spreading: String?, at: Date, fixes: [PlowFix])] = [:]
            for f in list {
                guard let a = f["attributes"] as? [String: Any], let id = J.text(a["LABEL"]) ?? J.text(a["PHOTO_ANUMBER"]),
                      let x = fix(J.position([a["XPOSITION"] ?? a["PHOTO_LONGITUDE"] ?? 0, a["YPOSITION"] ?? a["PHOTO_LATITUDE"] ?? 0]),
                                  J.millis(a["MODIFIEDDT"]) ?? J.millis(a["PHOTO_FILEDATE"]), a["SECURE_PHOTO_URL"]) else { continue }
                var t = trucks[id] ?? (nil, nil, nil, .distantPast, [])
                t.fixes.append(x)
                if x.at > t.at {
                    let material = ["SOLID": "salt or sand", "LIQUID": "brine", "LIQUID_SOLID": "salt and brine"][J.text(a["ACTIVE_MATERIAL"]) ?? ""]
                    // "US 20 W": the letter is the side of the road.
                    t = (J.text(a["ROUTE_NAME"])?.replacingOccurrences(of: " [NSEW]$", with: "", options: .regularExpression), J.num(a["HEADING"]).map(compass), material, x.at, t.fixes)
                }
                trucks[id] = t
            }
            return trucks.compactMap { make($0.key, state, $0.value.route, $0.value.heading, $0.value.spreading, $0.value.fixes) }
        case .ne, .ks:
            return try CastleRock.items(data, feed).items.compactMap { m in
                guard m["__typename"] as? String == "Plow", let uri = J.text(m["uri"]) else { return nil }
                func time(_ v: Any?) -> Date? { J.millis((v as? [String: Any])?["timestamp"]) }
                let point = J.geometry(((m["features"] as? [[String: Any]]) ?? []).first?["geometry"]).point
                // "plow/2814-i/38.87589-97.66126": where the picture was taken.
                var fixes = ((m["views"] as? [[String: Any]]) ?? []).compactMap { v -> PlowFix? in
                    guard let place = J.text(v["uri"])?.split(separator: "/").last.map(String.init), let dash = place.dropFirst().firstIndex(of: "-") else { return nil }
                    return fix(J.position([String(place[dash...]), String(place[..<dash])]), time(v["lastUpdated"]), v["url"])
                }
                if let now = fix(point, time(m["lastUpdated"]), nil), !fixes.contains(where: { $0.at == now.at }) { fixes.append(now) }
                return make(uri.split(separator: "/").dropFirst().joined(separator: "/"), state, J.text(m["title"]).flatMap(RoadText.route(fromTitle:)), J.text(m["heading"]), nil, fixes)
            }
        case .sd: return []
        }
    }

    private static func fix(_ p: GeoPoint?, _ at: Date?, _ picture: Any?) -> PlowFix? {
        guard let p, let at else { return nil }
        return PlowFix(at: at, point: p, picture: CameraFeeds.link(picture))
    }

    private static func make(_ id: String, _ s: HazardState, _ route: String?, _ heading: String?, _ spreading: String?, _ fixes: [PlowFix]) -> Plow? {
        guard !fixes.isEmpty, !id.isEmpty else { return nil }
        return Plow(id: "\(s.rawValue.lowercased())-\(id)", state: s, route: route, heading: heading, spreading: spreading, fixes: tidy(fixes))
    }

    static func compass(_ d: Double) -> String { ["North", "Northeast", "East", "Southeast", "South", "Southwest", "West", "Northwest"][Int((Geo.normalizeDegrees(d) / 45).rounded()) % 8] }

    /// Oldest first, one per time, the one with a picture if there are two.
    static func tidy(_ fixes: [PlowFix]) -> [PlowFix] {
        var by: [Int: PlowFix] = [:]
        for f in fixes { let k = Int(f.at.timeIntervalSince1970); if by[k]?.picture == nil { by[k] = f } }
        return by.values.sorted { $0.at < $1.at }
    }
}

// MARK: - Which road a plow passed

/// About a mile of highway and when a plow was last seen on it, by direction ("E").
public struct PlowedPiece: Codable, Hashable, Sendable {
    public var state: String
    public var route: String
    public var line: [GeoPoint]
    public var passes: [String: Date]

    public init(state: String, route: String, line: [GeoPoint], passes: [String: Date] = [:]) {
        self.state = state; self.route = route; self.line = line; self.passes = passes
    }

    public var middle: GeoPoint { line[line.count / 2] }
    public var latest: Date? { passes.values.max() }
    /// The same piece from the app and from the PC.
    var key: String { String(format: "%@|%.3f|%.3f", RoadText.routeKey(route, state: HazardState(rawValue: state) ?? .nd) ?? route, middle.lat, middle.lon) }
}

/// The highways of the states' winter road reports, cut into pieces of about a mile, to put plow passes on.
public struct PlowRoads: Sendable {
    struct Piece: Sendable { var state: HazardState; var route: String; var key: String; var line: [GeoPoint]; var middle: GeoPoint }
    let pieces: [Piece]
    /// Pieces by 0.05° square.
    private let grid: [Cell: [Int]]
    struct Cell: Hashable { var x: Int; var y: Int }

    static let limits = (gap: 900.0, minMiles: 0.15, mph: 3.0...80.0, offRoad: 0.1)

    public init(reports: [RoadReport]) {
        var out: [Piece] = [], seen = Set<String>()
        for r in reports where r.kind == .condition || r.kind == .closed || r.kind == .noTravel {
            guard let key = r.routeKey, let route = r.route else { continue }
            for l in r.lines {
                for cut in Self.cut(l) {
                    let m = Self.middle(cut)
                    // The same road is often reported twice (each side, or again when it closes).
                    guard seen.insert(String(format: "%@|%@|%.3f|%.3f", r.state.rawValue, key, m.lat, m.lon)).inserted else { continue }
                    out.append(Piece(state: r.state, route: route, key: key, line: cut, middle: m))
                }
            }
        }
        pieces = out
        var g: [Cell: [Int]] = [:]
        for (i, p) in out.enumerated() { for c in Set(p.line.map(Self.cell)) { g[c, default: []].append(i) } }
        grid = g
    }

    static func cell(_ p: GeoPoint) -> Cell { Cell(x: Int((p.lon * 20).rounded(.down)), y: Int((p.lat * 20).rounded(.down))) }

    static func middle(_ l: [GeoPoint]) -> GeoPoint {
        let half = zip(l, l.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) } / 2
        var gone = 0.0
        for (a, b) in zip(l, l.dropFirst()) {
            let d = Geo.distanceMiles(a, b)
            if gone + d >= half, d > 0 { let t = (half - gone) / d; return GeoPoint(lat: a.lat + t * (b.lat - a.lat), lon: a.lon + t * (b.lon - a.lon)) }
            gone += d
        }
        return l[l.count / 2]
    }

    /// Equal pieces of about a mile.
    static func cut(_ line: [GeoPoint]) -> [[GeoPoint]] {
        let total = zip(line, line.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) }
        guard total > 0.05 else { return [] }
        let size = total / max(1, total.rounded())
        var out: [[GeoPoint]] = [], now = [line[0]], left = size
        for (from, to) in zip(line, line.dropFirst()) {
            var a = from, d = Geo.distanceMiles(a, to)
            while d > left, d > 0 {
                let t = left / d, p = GeoPoint(lat: a.lat + t * (to.lat - a.lat), lon: a.lon + t * (to.lon - a.lon))
                out.append(now + [p])
                now = [p]
                d -= left
                left = size
                a = p
            }
            if d > 0 { now.append(to); left -= d }
        }
        if now.count > 1, zip(now, now.dropFirst()).reduce(0, { $0 + Geo.distanceMiles($1.0, $1.1) }) > 0.05 { out.append(now) }
        return out
    }

    func routes(at p: GeoPoint, state: HazardState) -> Set<String> {
        let c = Self.cell(p)
        var out = Set<String>()
        for x in c.x - 1...c.x + 1 { for y in c.y - 1...c.y + 1 { for i in grid[Cell(x: x, y: y)] ?? [] where pieces[i].state == state && !out.contains(pieces[i].key) {
            if LineTools.distance(from: p, to: [pieces[i].line]) <= Self.limits.offRoad { out.insert(pieces[i].key) }
        } } }
        return out
    }

    /// The pieces a truck drove between two of its positions. Nothing when it isn't clear which road it was on: a missed
    /// pass is better than one that never happened.
    func passes(_ a: PlowFix, _ b: PlowFix, state: HazardState, route: String?) -> [(piece: Int, at: Date, way: String)] {
        let secs = b.at.timeIntervalSince(a.at), d = Geo.distanceMiles(a.point, b.point)
        guard secs > 0, secs <= Self.limits.gap, d >= Self.limits.minMiles, Self.limits.mph.contains(d / secs * 3600) else { return [] }
        // Slow over a long time: it could have left the road and come back (the PC recorder's test showed this).
        if d / secs * 3600 < 12, secs > 300 { return [] }
        let both = routes(at: a.point, state: state).intersection(routes(at: b.point, state: state))
        // When the state names its road, it has to be that one. A street or ramp isn't a highway.
        let named = route.map { RoadText.routeKey($0, state: state) }
        guard let key = named ?? (both.count == 1 ? both.first : nil), both.contains(key) else { return [] }
        let reach = 1.25 * d + 0.2, pad = (reach - d) / 2 / 50
        let lo = Self.cell(GeoPoint(lat: min(a.point.lat, b.point.lat) - pad, lon: min(a.point.lon, b.point.lon) - pad * 1.5))
        let hi = Self.cell(GeoPoint(lat: max(a.point.lat, b.point.lat) + pad, lon: max(a.point.lon, b.point.lon) + pad * 1.5))
        var found = Set<Int>()
        for x in lo.x...hi.x { for y in lo.y...hi.y { for i in grid[Cell(x: x, y: y)] ?? [] where pieces[i].key == key && pieces[i].state == state { found.insert(i) } } }
        let to = Geo.project(b.point, origin: a.point)
        return found.sorted().compactMap { i in
            let m = pieces[i].middle, x = Geo.distanceMiles(a.point, m), y = Geo.distanceMiles(m, b.point)
            guard x + y <= reach, x <= d, y <= d else { return nil }
            let l = pieces[i].line, p = Geo.project(l[0], origin: a.point), q = Geo.project(l[l.count - 1], origin: a.point)
            let size = ((q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y)).squareRoot(), ahead = ((q.x - p.x) * to.x + (q.y - p.y) * to.y) / d
            // This bit runs across the way it went: the direction would be a guess.
            guard size > 0, abs(ahead) >= 0.35 * size else { return nil }
            return (i, a.at.addingTimeInterval(secs * x / (x + y)), ahead > 0 ? Self.way(from: l[0], to: l[l.count - 1]) : Self.way(from: l[l.count - 1], to: l[0]))
        }
    }

    static func way(from a: GeoPoint, to b: GeoPoint) -> String { ["N", "E", "S", "W"][Int((Geo.bearing(from: a, to: b) / 90).rounded()) % 4] }
}

// MARK: - What the app has seen

/// Plows now, and the last pass on each piece of highway: seen by the app itself while it runs, plus what the PC engine
/// recorded. Safe from any thread.
public final class PlowStore: @unchecked Sendable {
    public static let shared = PlowStore()
    public init() {}

    /// What's kept between runs.
    public struct Saved: Codable, Sendable { public var pieces: [PlowedPiece]; public var since: [String: Date] }
    public struct FromPC: Sendable {
        public var pieces: [PlowedPiece]
        public var since: [String: Date]
        /// When it wasn't recording (PC off, no internet).
        public var gaps: [String: [DateInterval]]
        public var at: Date
        public var problems: [String: String]
    }

    public static let hidePlowAfter: TimeInterval = 45 * 60
    public static let trail: TimeInterval = 3600
    public static let forgetAfter: TimeInterval = 24 * 3600

    private let lock = NSLock()
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private var plows: [String: Plow] = [:]
    private var log: [String: PlowedPiece] = [:]
    private var since: [String: Date] = [:]
    private var pc: FromPC?
    private var roads: [HazardState: (stamp: Date, roads: PlowRoads)] = [:]

    /// The road pieces of a state, rebuilt when its report changed and is over an hour newer.
    func roads(_ s: HazardState, from r: StateRoads?) -> PlowRoads? {
        if let have = locked({ roads[s] }), r.map({ $0.checked.timeIntervalSince(have.stamp) < 3600 }) ?? true { return have.roads }
        guard let r else { return nil }
        let new = PlowRoads(reports: r.reports)
        guard !new.pieces.isEmpty else { return locked { roads[s]?.roads } }
        locked { roads[s] = (r.checked, new) }
        return new
    }

    /// New positions for a state. Off the main thread.
    public func add(_ list: [Plow], state: HazardState, roads report: StateRoads?, now: Date) {
        let roads = roads(state, from: report)
        for var p in list {
            let old = locked { plows[p.id] }
            // A clock that's ahead would make a pass look newer than it is.
            p.fixes = PlowFeeds.tidy((old?.fixes ?? []) + p.fixes).filter { let age = now.timeIntervalSince($0.at); return age >= -120 && age < 2 * 3600 }
            let plow = p
            guard !p.fixes.isEmpty else { continue }
            var found: [(PlowRoads.Piece, Date, String)] = []
            if let roads {
                let known = Set(old?.fixes.map(\.at) ?? [])
                for (a, b) in zip(p.fixes, p.fixes.dropFirst()) where !(known.contains(a.at) && known.contains(b.at)) {
                    // The road the feed names is the one it's on now.
                    found += roads.passes(a, b, state: state, route: b.at == p.last?.at ? p.route : nil).map { (roads.pieces[$0.piece], $0.at, $0.way) }
                }
            }
            let new = found
            locked {
                plows[plow.id] = plow
                if roads != nil { for (piece, at, way) in new {
                    var x = PlowedPiece(state: state.rawValue, route: piece.route, line: piece.line)
                    let k = x.key
                    x.passes = log[k]?.passes ?? [:]
                    x.passes[way] = max(x.passes[way] ?? .distantPast, min(at, now))
                    log[k] = x
                } }
            }
        }
        locked {
            if roads != nil, since[state.rawValue] == nil { since[state.rawValue] = now }
            plows = plows.filter { now.timeIntervalSince($0.value.last?.at ?? .distantPast) < 2 * 3600 }
            log = log.filter { now.timeIntervalSince($0.value.latest ?? .distantPast) < Self.forgetAfter }
        }
    }

    public var saved: Saved {
        get { locked { Saved(pieces: Array(log.values), since: since) } }
    }
    public func restore(_ s: Saved, now: Date) {
        locked { for p in s.pieces where p.line.count > 1 && now.timeIntervalSince(p.latest ?? .distantPast) < Self.forgetAfter && log[p.key] == nil { log[p.key] = p } }
    }

    public func set(pc new: FromPC?) { locked { pc = new } }
    public func plow(_ id: String) -> Plow? { locked { plows[id] } }

    public func current(now: Date) -> [Plow] {
        locked { Array(plows.values) }.filter { now.timeIntervalSince($0.last?.at ?? .distantPast) < Self.hidePlowAfter }.sorted { $0.id < $1.id }
    }

    /// The app's and the PC's passes together, the newest for each direction.
    public func pieces(now: Date) -> [PlowedPiece] {
        var all = locked { log }
        for p in locked({ pc?.pieces }) ?? [] where p.line.count > 1 {
            let k = p.key
            if all[k] == nil { all[k] = p } else { all[k]!.passes.merge(p.passes) { max($0, $1) } }
        }
        return all.values.filter { p in p.latest.map { now.timeIntervalSince($0) < Self.forgetAfter && $0 <= now.addingTimeInterval(120) } ?? false }
            .sorted { ($0.latest!, $0.key) < ($1.latest!, $1.key) }
    }

    /// For the card: with the passes of pieces beside it. The app and the PC cut roads differently, and the other side of
    /// a divided highway can be its own piece, so "no plow seen" has to look at all of them.
    func piece(_ key: String, now: Date) -> PlowedPiece? {
        let all = pieces(now: now)
        guard var p = all.first(where: { $0.key == key }), let s = HazardState(rawValue: p.state) else { return nil }
        let route = RoadText.routeKey(p.route, state: s)
        for q in all where q.state == p.state && RoadText.routeKey(q.route, state: s) == route && Geo.distanceMiles(q.middle, p.middle) < 0.6 {
            p.passes.merge(q.passes) { max($0, $1) }
        }
        return p
    }

    /// How long a state has been watched, by the PC if it's recording, else by the app since it was opened.
    func watched(_ state: String) -> (since: Date, byPC: Bool)? {
        locked {
            if let t = pc?.since[state], t < since[state] ?? .distantFuture { return (t, true) }
            return since[state].map { ($0, false) }
        }
    }

    /// The PC's latest gap in the past day.
    func gap(_ state: String, now: Date) -> DateInterval? {
        locked { pc?.gaps[state]?.filter { now.timeIntervalSince($0.end) < Self.forgetAfter }.max { $0.end < $1.end } }
    }

    // MARK: From the PC

    /// The engine's `plow-log.json`.
    public static func parsePC(_ data: Data, now: Date) throws -> FromPC {
        let o = try J.object(data, "Your PC's plow list")
        guard let list = o["pieces"] as? [[String: Any]] else { throw HazardFeedError.notTheFeed("Your PC's plow list") }
        let pieces = list.compactMap { p -> PlowedPiece? in
            guard let s = J.text(p["s"]), let r = J.text(p["r"]) else { return nil }
            let passes = ((p["p"] as? [String: Any]) ?? [:]).compactMapValues(J.seconds)
            let l = J.line(p["l"])
            return l.count > 1 && !passes.isEmpty ? PlowedPiece(state: s, route: r, line: l, passes: passes) : nil
        }
        let since = ((o["recordingSince"] as? [String: Any]) ?? [:]).compactMapValues { ($0 as? String).flatMap(WxDate.iso) }
        let problems = ((o["states"] as? [String: Any]) ?? [:]).compactMapValues { J.text(($0 as? [String: Any])?["error"]) }
        let gaps = ((o["gaps"] as? [String: Any]) ?? [:]).mapValues { v in
            ((v as? [[Any]]) ?? []).compactMap { g -> DateInterval? in
                guard g.count == 2, let a = (g[0] as? String).flatMap(WxDate.iso), let b = (g[1] as? String).flatMap(WxDate.iso), b > a else { return nil }
                return DateInterval(start: a, end: b)
            }
        }
        return FromPC(pieces: pieces, since: since, gaps: gaps, at: now, problems: problems)
    }

    // MARK: Map

    public func plowGeoJSON(now: Date) -> Data {
        var g = GeoJSONBuilder()
        for p in current(now: now) {
            guard let last = p.last else { continue }
            let old = now.timeIntervalSince(last.at) > 20 * 60
            let props: [String: JSONValue] = ["id": .string(p.id), "dim": .int(old ? 1 : 0)]
            let trail = p.fixes.filter { now.timeIntervalSince($0.at) < Self.trail }
            // A line only where the positions are close enough in time to belong together.
            for (a, b) in zip(trail, trail.dropFirst()) where b.at.timeIntervalSince(a.at) <= PlowRoads.limits.gap && a.point != b.point { g.line([a.point, b.point], properties: props) }
            g.point(last.point, properties: props)
        }
        return g.data
    }

    /// 0 = under an hour, 1 = 1 to 3 hours, 2 = 3 to 6, 3 = 6 to 24.
    static func band(_ age: TimeInterval) -> Int { age < 3600 ? 0 : age < 3 * 3600 ? 1 : age < 6 * 3600 ? 2 : 3 }
    /// "20 min", "3 hr": rounded, so the map isn't redrawn every minute.
    static func short(_ age: TimeInterval) -> String { age < 600 ? "under 10 min" : age < 3600 ? "\(Int(age / 600) * 10) min" : "\(Int(age / 3600)) hr" }

    public func plowedGeoJSON(now: Date) -> Data {
        var g = GeoJSONBuilder()
        for p in pieces(now: now) {
            let age = now.timeIntervalSince(p.latest!)
            g.line(p.line, properties: ["id": .string(p.key), "band": .int(Self.band(age)), "label": .string(Self.short(age))])
        }
        return g.data
    }
}

// MARK: - Layers

public final class PlowsLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.plows).live"
    static let color = "#FF7A00"
    let store: PlowStore
    public init(store: PlowStore = .shared) { self.store = store }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.plows) }
    public var presets: Set<String> { [MapPreset.winterID] }
    public var legend: [MapLegendItem] {
        [MapLegendItem("State plow (tap for its latest picture)", color: Self.color, swatch: .icon, systemName: "truck.box.fill"),
         MapLegendItem("Where it was in the past hour", color: Self.color, swatch: .dashed)]
    }
    public var images: [MapImage] { [MapImage(name: "\(info.id).icon", systemName: "truck.box.fill", background: Self.color, size: 24)] }
    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).trail", kind: .line, source: Self.source, minzoom: 8, filter: HazardStyle.isLine,
                       paint: ["line-color": .string(Self.color), "line-width": HazardStyle.width(2, env), "line-opacity": HazardStyle.fade(0.8), "line-dasharray": [1, 1.5]]),
         MapStyleLayer(id: "\(info.id).icons", kind: .symbol, source: Self.source, filter: HazardStyle.isPoint,
                       layout: ["icon-image": .string("\(info.id).icon"), "icon-size": .num(0.85 * env.scale), "icon-allow-overlap": ["step", ["zoom"], false, 9, true]],
                       paint: ["icon-opacity": HazardStyle.fade(1)])]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        guard let p = f.string("id").flatMap(store.plow), let last = p.last else { return nil }
        let now = Date()
        var rows: [MapDetailCard.Row] = []
        if let h = p.heading { rows.append(.init("Heading", h)) }
        if let s = p.spreading { rows.append(.init("Spreading", s)) }
        rows.append(.init("Source", "\(p.state.name) DOT" + (p.state == .nd ? ", as is, without liability" : "")))
        return MapDetailCard(id: "\(info.id).\(p.id)", title: p.route.map { "Plow on \($0)" } ?? "State plow", subtitle: "Here \(HazardWords.ago(now.timeIntervalSince(last.at)))",
                             systemImage: "truck.box.fill", color: Self.color, rows: rows,
                             text: p.pictures.isEmpty ? "The state doesn't share this truck's pictures." : nil, layerID: info.id,
                             pictures: p.pictures.prefix(8).map { .init("From the plow", url: $0.picture!, taken: $0.at) })
    }
}

public final class PlowedLayer: MapLayerModule {
    public static let source = "\(HazardsInfo.plowed).live"
    /// Not green: a road a plow passed isn't a safe road.
    static let colors = ["#00BFA5", "#FDD835", "#FB8C00", "#8D6E63"]
    let store: PlowStore
    public init(store: PlowStore = .shared) { self.store = store }

    public var info: MapLayerInfo { HazardsInfo.layer(HazardsInfo.plowed) }
    public var presets: Set<String> { [MapPreset.winterID] }
    public var legend: [MapLegendItem] {
        zip(["Plow seen in the past hour", "1 to 3 hours ago", "3 to 6 hours ago", "6 to 24 hours ago"], Self.colors).map { MapLegendItem($0, color: $1, swatch: .line) }
            + [MapLegendItem("No color: no plow seen, which doesn't mean not plowed", color: "#8E8E93", swatch: .dashed)]
    }
    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let color: [JSONValue] = ["match", ["get", "band"], 0, .string(Self.colors[0]), 1, .string(Self.colors[1]), 2, .string(Self.colors[2]), .string(Self.colors[3])]
        // Beside the road, so the road conditions under it stay visible.
        let aside: JSONValue = ["interpolate", ["linear"], ["zoom"], 6, .num(2 * env.scale), 12, .num(6 * env.scale)]
        return [
            MapStyleLayer(id: "\(info.id).casing", kind: .line, source: Self.source, layout: ["line-cap": "round"],
                          paint: ["line-color": env.lightBackground ? "#3A3A3C" : "#000000", "line-width": HazardStyle.width(5, env), "line-offset": aside, "line-opacity": 0.6]),
            MapStyleLayer(id: "\(info.id).line", kind: .line, source: Self.source, layout: ["line-cap": "round"],
                          paint: ["line-color": .array(color), "line-width": HazardStyle.width(3.2, env), "line-offset": aside]),
            MapStyleLayer(id: "\(info.id).label", kind: .symbol, source: Self.source, minzoom: 9,
                          layout: ["text-field": ["get", "label"], "text-size": .num(13 * env.scale), "symbol-placement": "line", "symbol-spacing": 220],
                          paint: HazardStyle.halo(env)),
        ]
    }

    public func card(for f: MapFeature) -> MapDetailCard? {
        let now = Date()
        guard let p = f.string("id").flatMap({ store.piece($0, now: now) }), let last = p.latest else { return nil }
        let names = ["N": "Northbound", "E": "Eastbound", "S": "Southbound", "W": "Westbound"]
        var rows = p.passes.sorted { $0.value > $1.value }.map { MapDetailCard.Row("Last plow \(names[$0.key]?.lowercased() ?? "")", "\(RoadCard.stamp($0.value, now: now)) (\(HazardWords.ago(now.timeIntervalSince($0.value))))") }
        if p.passes.count == 1, let w = p.passes.keys.first, let other = ["N": "S", "S": "N", "E": "W", "W": "E"][w], let name = names[other] { rows.append(.init(name, "No plow seen")) }
        if let w = store.watched(p.state) { rows.append(.init(w.byPC ? "Your PC recorded since" : "App watched since", RoadCard.stamp(w.since, now: now))) }
        if let g = store.gap(p.state, now: now) { rows.append(.init("PC wasn't recording", "\(RoadCard.stamp(g.start, now: now)) to \(RoadCard.stamp(g.end, now: now))")) }
        return MapDetailCard(id: "\(info.id).\(p.key)", title: "\(p.route): plow \(HazardWords.ago(now.timeIntervalSince(last)))", subtitle: "Not a road condition report",
                             systemImage: "clock.arrow.circlepath", color: Self.colors[PlowStore.band(now.timeIntervalSince(last))], rows: rows,
                             text: "A plow drove here. Its blade may have been up, and wind can drift the road shut again in minutes. Check the 511 condition too.", layerID: info.id)
    }
}
