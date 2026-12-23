import Foundation
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore

/// Lets each kind of alert (each ford on its own) talk once, then keeps it to a banner for a while, so a wet day doesn't
/// fill the radio. Counted from when the radio really said it: one that had to wait keeps its turn.
struct TalkLimiter {
    private var said: [String: Date] = [:]
    /// Which limit an alert belongs to, by its id.
    private var kinds: [String: String] = [:]

    mutating func mayTalk(_ kind: String, id: String, quietFor: TimeInterval, now: Date) -> Bool {
        kinds[id] = kind
        guard let s = said[kind], now >= s else { return true }
        return now.timeIntervalSince(s) >= quietFor
    }

    mutating func spoken(_ id: String, now: Date) { if let k = kinds[id] { said[k] = now } }
}

/// Mud, low water, heavy rain and deer: the downloaded files, the live data and the alerts. Safe from any thread.
public final class GroundStore: @unchecked Sendable {
    public static let shared = GroundStore()

    private let lock = NSLock()
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private var _files: [String: GroundFile] = [:]
    private var _rain: RainGrid?
    private var _ground: [GroundPoint] = []
    private var _gauges: WinterStore.Timed<[RiverGauge]>?
    private var _rising: WinterStore.Timed<[RisingStream]>?
    private var _gaugeArea: Area?
    private var _risingArea: Area?
    private var _risingBoxes: [(Double, Double, Double, Double)] = []
    private var _radar: RadarGrid?
    private var _marks: [HazardMark] = []
    private var _wetMarks: [GeoPoint] = []
    private var _fixes: [(point: GeoPoint, cls: RoadClass)] = []
    private var talk = TalkLimiter()
    private var road: (at: GeoPoint, time: Date, index: SurfaceIndex?)?

    /// Where something was asked for.
    public struct Area: Hashable, Sendable {
        public var center: GeoPoint
        public var miles: Double
        public init(_ center: GeoPoint, miles: Double) { self.center = center; self.miles = miles }
        func holds(_ p: GeoPoint, margin: Double) -> Bool { Geo.distanceMiles(center, p) + min(margin, miles / 2) <= miles }
    }

    private let settings: () -> HazardsSettings
    private let obs: () -> [RoadOb]
    private let surfaces: (GeoPoint) -> SurfaceIndex?
    private let routes: (AheadContext) -> Set<String>

    public init(settings: @escaping () -> HazardsSettings = { HazardStore.shared.settings }, obs: @escaping () -> [RoadOb] = { WinterStore.shared.obs },
                surfaces: @escaping (GeoPoint) -> SurfaceIndex? = { RoadsAheadStore.shared.surfaceIndex(at: $0) },
                routes: @escaping (AheadContext) -> Set<String> = { HazardStore.shared.currentRoutes($0) }) {
        self.settings = settings
        self.obs = obs
        self.surfaces = surfaces
        self.routes = routes
    }

    public var rain: RainGrid? { get { locked { _rain } } set { locked { _rain = newValue } } }
    public var ground: [GroundPoint] { get { locked { _ground } } set { locked { _ground = newValue } } }
    public var gauges: WinterStore.Timed<[RiverGauge]>? { get { locked { _gauges } } set { locked { _gauges = newValue } } }
    public var rising: WinterStore.Timed<[RisingStream]>? { get { locked { _rising } } set { locked { _rising = newValue; _risingBoxes = [] } } }
    /// Around where they were downloaded. Without an area they don't count as checked anywhere.
    public func setGauges(_ v: [RiverGauge], at: Date, area: Area) { locked { _gauges = .init(v, at: at); _gaugeArea = area } }
    public func setRising(_ v: [RisingStream], at: Date, area: Area) { locked { _rising = .init(v, at: at); _risingArea = area; _risingBoxes = [] } }

    /// River gauges and stream forecasts, new enough and covering this spot. `margin`: room around it (miles).
    public func gaugesCover(_ p: GeoPoint, margin: Double = 8, now: Date) -> Bool { locked { Self.covers(_gauges?.at, _gaugeArea, p, margin, now) } }
    public func risingCovers(_ p: GeoPoint, margin: Double = 1, now: Date) -> Bool { locked { Self.covers(_rising?.at, _risingArea, p, margin, now) } }
    private static func covers(_ at: Date?, _ area: Area?, _ p: GeoPoint, _ margin: Double, _ now: Date) -> Bool {
        guard let at, let area, now.timeIntervalSince(at) < 3 * 3600 else { return false }
        return area.holds(p, margin: margin)
    }

    /// The radio just said this alert.
    public func spoken(_ id: String, now: Date) { locked { talk.spoken(id, now: now) } }

    public var radar: RadarGrid? { get { locked { _radar } } set { locked { _radar = newValue } } }
    public var marks: [HazardMark] { get { locked { _marks } } set { locked { _marks = newValue } } }

    /// Your road fixes: places marked impassable when wet, and corrected surfaces.
    public func setRoadFixes(wet: [GeoPoint], surfaces: [(point: GeoPoint, cls: RoadClass)]) { locked { _wetMarks = wet; _fixes = surfaces } }

    // MARK: Files

    /// Replaces the files. Returns problems by file name.
    @discardableResult public func load(_ urls: [URL]) -> [String: String] {
        var fresh: [String: GroundFile] = [:], problems: [String: String] = [:]
        for u in urls {
            do { let f = try GroundFile(contentsOf: u); fresh[f.state] = f } catch { problems[u.lastPathComponent] = error.localizedDescription }
        }
        setFiles(Array(fresh.values))
        return problems
    }

    public func setFiles(_ f: [GroundFile]) { locked { _files = Dictionary(f.map { ($0.state, $0) }) { a, _ in a } } }
    public var files: [GroundFile] { locked { _files.values.sorted { $0.state < $1.state } } }

    public func soil(at p: GeoPoint) -> Soil? { for f in files { if let s = f.soil(at: p) { return s } }; return nil }

    /// Neighboring states' files both hold the crossings on their border.
    static func unique(_ c: [LowCrossing]) -> [LowCrossing] {
        var seen = Set<String>()
        return c.filter { seen.insert($0.key).inserted }
    }

    // MARK: Boxes to download

    /// The same box until you're within about 50 miles of its edge.
    public func rainBox(for p: GeoPoint) -> GridBox { Self.keep(rain?.box, p, within: 0.6) ?? GridBox(around: p, lonDegrees: 3, latDegrees: 2.4, step: 0.03) }
    public func radarBox(for p: GeoPoint) -> GridBox { Self.keep(radar?.box, p, within: 0.35) ?? GridBox(around: p, lonDegrees: 2.4, latDegrees: 1.8, step: 0.02) }

    static func keep(_ b: GridBox?, _ p: GeoPoint, within: Double) -> GridBox? {
        guard let b else { return nil }
        return abs((b.west + b.east) / 2 - p.lon) <= within && abs((b.north + b.south) / 2 - p.lat) <= within ? b : nil
    }

    // MARK: Answers

    public func groundInfo(_ p: GeoPoint, now: Date) -> GroundInfo { GroundInfo.at(p, model: ground, obs: obs(), now: now) }

    /// The surface of the road at a spot. `notListed`: no unpaved road right there. `noFile`: the Roads download is missing.
    public enum SurfaceAnswer: Equatable, Sendable { case noFile, notListed, listed(RoadClass) }

    func surfaceIndex(near p: GeoPoint, now: Date) -> SurfaceIndex? {
        if let r = locked({ road }), Geo.distanceMiles(r.at, p) < 2, abs(now.timeIntervalSince(r.time)) < 60 { return r.index }
        let i = surfaces(p)
        locked { road = (p, now, i) }
        return i
    }

    func surface(_ p: GeoPoint, _ index: SurfaceIndex?, meters: Double = 30) -> SurfaceAnswer {
        if let f = locked({ _fixes }).map({ ($0.cls, Geo.distanceMiles($0.point, p)) }).filter({ $0.1 <= 0.1 }).min(by: { $0.1 < $1.1 }) {
            return f.0 == .paved ? .notListed : .listed(f.0)
        }
        guard let index else { return .noFile }
        return index.nearest(p, meters: meters).map { .listed($0.cls) } ?? .notListed
    }

    public func mud(at p: GeoPoint, surface: RoadClass, now: Date, ground: GroundInfo? = nil) -> MudCall {
        let marks = self.marks
        let muddy = marks.filter { $0.kind == .muddy && $0.at <= now && Geo.distanceMiles($0.point, p) <= 0.5 }.map { now.timeIntervalSince($0.at) / 3600 }.min()
        let wet = (muddy ?? 0) > 72 || locked { _wetMarks }.contains { Geo.distanceMiles($0, p) <= 0.5 }
        return Mud.assess(surface: surface, soil: soil(at: p), rain: rain, at: p, ground: ground ?? groundInfo(p, now: now), muddyMark: muddy, wetMark: wet, now: now)
    }

    /// Streams that pass within about a mile (a quick look by box: there can be a thousand, and thousands of crossings).
    private func risingNear(_ p: GeoPoint, now: Date) -> [RisingStream] {
        locked {
            guard let r = _rising, now.timeIntervalSince(r.at) < 3 * 3600 else { return [] }
            if _risingBoxes.count != r.value.count {
                _risingBoxes = r.value.map { s in s.line.reduce(into: (90.0, -90.0, 180.0, -180.0)) { b, q in b = (min(b.0, q.lat), max(b.1, q.lat), min(b.2, q.lon), max(b.3, q.lon)) } }
            }
            return zip(r.value, _risingBoxes).filter { _, b in b.0 - 0.015 <= p.lat && b.1 + 0.015 >= p.lat && b.2 - 0.025 <= p.lon && b.3 + 0.025 >= p.lon }.map(\.0)
        }
    }

    public func water(_ c: LowCrossing, now: Date, ground: GroundInfo? = nil) -> WaterCall {
        let flooded = marks.filter { $0.kind == .flooded && $0.at <= now && Geo.distanceMiles($0.point, c.point) <= 0.25 }.map { now.timeIntervalSince($0.at) / 3600 }.min()
        let r = risingNear(c.point, now: now)
        let g = gauges.flatMap { now.timeIntervalSince($0.at) < 3 * 3600 ? $0.value : nil } ?? []
        return WaterCall.assess(c, rain: rain, ground: ground ?? groundInfo(c.point, now: now), gauges: g, rising: r, floodedMark: flooded,
                                floodsChecked: gaugesCover(c.point, now: now) && risingCovers(c.point, now: now), now: now)
    }

    /// What the map can't show right now, for the orange banner (nil: everything asked for is there).
    public func problemText(you: GeoPoint?, layers: Set<String>, now: Date) -> String? {
        guard let you else { return nil }
        var missing: [String] = []
        if layers.contains(HazardsInfo.mud) || layers.contains(HazardsInfo.water) {
            if rain.map({ !$0.isCurrent(now) || $0.at(you, hours: 24) == nil }) ?? true { missing.append("rain totals") }
        }
        if layers.contains(HazardsInfo.mud), groundInfo(you, now: now).state == .unknown, rain.map({ !$0.isCurrent(now) }) ?? true || couldBeWet(you, now: now) { missing.append("ground temperature") }
        if layers.contains(HazardsInfo.water), !gaugesCover(you, margin: 25, now: now) || !risingCovers(you, margin: 5, now: now) { missing.append("flood data") }
        if layers.contains(HazardsInfo.hydro) {
            if let r = radar, r.isFresh(now), r.box.index(you) != nil {
                if r.box.cells(near: you, miles: 10).contains(where: { r.dbz[$0].isNaN }) { missing.append("part of the radar") }
            } else { missing.append("heavy rain on radar") }
        }
        var out: [String] = []
        if !missing.isEmpty { out.append("Couldn't check \(Self.list(missing)): mud, flooding or hydroplaning may be missing here.") }
        // Files you haven't downloaded only matter once there could be mud or flooding. The settings page always lists them.
        if layers.contains(HazardsInfo.mud) || layers.contains(HazardsInfo.water), couldBeWet(you, now: now),
           let t = missingFilesText(you, layers: layers.subtracting([HazardsInfo.deer]), banner: true, now: now) { out.append(t) }
        return out.isEmpty ? nil : out.joined(separator: " ")
    }

    static func list(_ a: [String]) -> String { a.count < 2 ? a.first ?? "" : a.dropLast().joined(separator: ", ") + " and " + a.last! }

    /// Enough rain for mud or a flooded ford in the last three days somewhere within 75 miles in the state you're in, or
    /// within 25 miles in any state; or a flooding gauge or a stream forecast to flood within 25 miles. Known snow
    /// doesn't count.
    public func couldBeWet(_ you: GeoPoint, now: Date) -> Bool {
        let near = CountyDirectory.within(miles: 75, of: you), mine = near.first?.county.state
        let spots = [(you, 25.0)] + near.filter { $0.county.state == mine }.map { ($0.county.point, 15) }
        if let r = rain, r.isUsable(now) {
            let here = groundInfo(you, now: now)
            for (p, miles) in spots {
                // Counties without a report of their own go by what's known where you are.
                let own = groundInfo(p, now: now), g = own.rainShare == nil && own.airF == nil ? here : own
                // Rain or snow isn't known: near freezing most likely snow, so it takes three times as much. With no station anywhere near, rain.
                let share = g.rainShare ?? (g.airF.map { $0 <= 35 } ?? false ? 0.34 : 1)
                func most(_ hours: Int) -> Double { (r.box.cells(near: p, miles: miles).compactMap { r.cell($0, hours: hours) }.max() ?? 0) * share }
                if most(24) >= 0.5 || most(72) >= 1 { return true }
            }
        }
        if let g = gauges, now.timeIntervalSince(g.at) < 3 * 3600,
           g.value.contains(where: { $0.isFresh(now) && $0.stage != .action && Geo.distanceMiles($0.point, you) <= 25 && !iceMayFool($0, now: now) }) { return true }
        if let s = rising, now.timeIntervalSince(s.at) < 3 * 3600,
           s.value.contains(where: { ($0.ends ?? .distantFuture) >= now && LineTools.distance(from: you, to: [$0.line]) <= 25 }) { return true }
        return false
    }

    private func iceMayFool(_ g: RiverGauge, now: Date) -> Bool {
        let i = groundInfo(g.point, now: now)
        return GroundInfo.cold(now) && (i.state != .soft || (i.airF ?? 99) <= 32)
    }

    /// The states around you (within about 25 miles) without a download. For the settings page, whatever the weather.
    public func missingFilesText(_ you: GeoPoint, layers: Set<String>, banner: Bool = false, now: Date) -> String? {
        let what = [(HazardsInfo.water, "low-water crossings"), (HazardsInfo.mud, "soil for mud"), (HazardsInfo.deer, "deer stretches")].filter { layers.contains($0.0) }.map(\.1)
        guard !what.isEmpty else { return nil }
        let have = Set(files.map(\.state))
        let counties = CountyDirectory.within(miles: 25, of: you).map(\.county.state)
        let near = counties.isEmpty ? CountyDirectory.within(miles: 60, of: you).prefix(1).map(\.county.state) : counties
        let missing = Set(near).subtracting(have).sorted()
        var out: [String] = []
        if !missing.isEmpty {
            let one = what == ["soil for mud"], states = Self.list(missing.map(StateNames.spoken))
            out.append(Spoken.capitalizeFirst(banner ? "\(Self.list(what)) \(one ? "wasn't" : "weren't") checked for \(states): not downloaded." : "\(Self.list(what)) \(one ? "isn't" : "aren't") downloaded for \(states)."))
        }
        if layers.contains(HazardsInfo.mud), surfaceIndex(near: you, now: now) == nil { out.append("Mud alerts also need the Roads download for where you are.") }
        return out.isEmpty ? nil : out.joined(separator: " ")
    }

    // MARK: Driving alerts. Closures (3), then bridge ice and whiteouts (2), then fords (1), then these estimates (0).

    private func voice(_ v: AlertVoice, _ kind: String, id: String, quietFor: TimeInterval, now: Date, worthSaying: Bool = true) -> Bool {
        guard v == .spoken, worthSaying else { return false }
        return locked { talk.mayTalk(kind, id: id, quietFor: quietFor, now: now) }
    }

    /// The paved highway you're on, if any. Interstates also from the state's road report. Faster than anyone drives on
    /// gravel counts as a highway too, for places without the download.
    func highway(_ ctx: AheadContext) -> GroundFile.Highway? {
        let f = files.compactMap { $0.highway(at: ctx.position, heading: ctx.heading) }.max { $0.rawValue < $1.rawValue }
        if f == .freeway || routes(ctx).contains(where: { $0.first == "I" && $0.dropFirst().first?.isNumber ?? false }) { return .freeway }
        return f ?? (ctx.speedMPH >= 72 ? .highway : nil)
    }

    /// Spots straight ahead, `step` miles apart.
    private func ahead(_ ctx: AheadContext, miles: Double, step: Double) -> [(miles: Double, point: GeoPoint)] {
        stride(from: 0, through: miles, by: step).map { ($0, $0 == 0 ? ctx.position : Geo.destination(from: ctx.position, bearingDegrees: ctx.heading, miles: $0)) }
    }

    public func mudAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        let v = settings().mudAhead
        // From a highway, the straight line ahead often hits gravel roads you'll never drive on.
        guard v != .off, highway(ctx) == nil else { return [] }
        let index = surfaceIndex(near: ctx.position, now: now)
        // Three spots in a row on an unpaved road: it runs your way, it isn't just one you're crossing.
        var run: [(miles: Double, point: GeoPoint, cls: RoadClass)] = []
        for s in ahead(ctx, miles: 1.5, step: 0.1) {
            if case .listed(let c) = surface(s.point, index) { run.append((s.miles, s.point, c)) } else { run = [] }
            if run.count == 3 { break }
        }
        guard run.count == 3, let first = run.first else { return [] }
        let call = mud(at: run[1].point, surface: run[1].cls, now: now)
        guard call.level != .none else { return [] }
        let here = first.miles < 0.15, likely = call.level == .likely
        let kind = first.cls == .unknown ? "road" : first.cls.isRough ? "minimum maintenance road" : "\(first.cls.spoken) road"
        let id = "\(layerID).\(likely ? "likely" : "possible")"
        return [DrivingAlert(id: id,
                             title: "\(call.title) \(here ? "here" : "ahead · \(AheadOfMe.shortDistance(first.miles))") (estimate)",
                             spoken: (here ? "This \(kind) is likely muddy" : "The \(kind) ahead is likely muddy, \(AheadOfMe.spokenDistance(first.miles))") + ". That's an estimate from rain and soil.",
                             miles: first.miles, systemImage: "drop.triangle.fill", color: MudLayer.color(call.level), priority: 0,
                             speak: voice(v, "mud", id: id, quietFor: 3600, now: now, worthSaying: likely), layerID: layerID)]
    }

    public func waterAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        let v = settings().waterAhead
        guard v != .off else { return [] }
        let marked = marks.filter { $0.kind == .flooded && now.timeIntervalSince($0.at) < 48 * 3600 }.map(\.point)
        let near = Self.unique(files.flatMap { $0.crossings(near: ctx.position, miles: 1.5) })
        guard !near.isEmpty || !marked.isEmpty else { return [] }
        let onHighway = highway(ctx), index = surfaceIndex(near: ctx.position, now: now)
        func lined(_ p: GeoPoint) -> Double? {
            let (along, off) = AheadOfMe.alongAndOffset(p, ctx)
            return along > 0.01 && along <= 1.5 && abs(off) <= 0.03 + 0.02 * along ? along : nil
        }
        let ground = groundInfo(ctx.position, now: now)
        var hits = near.compactMap { c -> (LowCrossing, Double, WaterCall)? in
            guard let along = lined(c.point), isOnYourWay(c, along, ctx, onHighway, index) else { return nil }
            let call = water(c, now: now, ground: ground)
            return call.level == .none ? nil : (c, along, call)
        }
        // Where you marked water, whatever road it's on.
        for p in marked {
            guard let along = lined(p), !hits.contains(where: { $0.0.ford && Geo.distanceMiles($0.0.point, p) < 0.05 }) else { continue }
            let c = LowCrossing(point: p, ford: true)
            hits.append((c, along, water(c, now: now, ground: ground)))
        }
        // Fords one by one. "Possible" crossings are often culverts nobody mapped, so those stay a banner, and share one id.
        let fords = hits.filter { $0.0.ford }.sorted { $0.1 < $1.1 }
        return (fords.isEmpty ? hits.min { $0.1 < $1.1 }.map { [$0] } ?? [] : fords).map { c, miles, call in
            // "Likely" gets its own turn, even right after "could be".
            let id = c.ford ? "\(layerID).\(c.key)\(call.level == .likely ? ".likely" : "")" : "\(layerID).possible"
            // Rain or snow isn't known, or it's old: a banner at the bottom of the list.
            let sure = c.ford && (call.level == .likely || !call.unsure)
            return DrivingAlert(id: id, title: "\(c.ford ? "Low-water crossing" : "Possible low-water crossing") · \(AheadOfMe.shortDistance(miles)) · \(call.title.lowercased())",
                                spoken: "Low water crossing \(AheadOfMe.spokenDistance(miles)). It \(call.level == .likely ? "could well" : "could") be under water. Don't drive into water you can't see the bottom of.",
                                miles: miles, systemImage: "water.waves", color: WaterLayer.color(call.level), priority: sure ? 1 : 0,
                                speak: voice(v, id, id: id, quietFor: 600, now: now, worthSaying: sure), layerID: layerID)
        }
    }

    /// Whether a crossing is on the road you're on, or on one your road runs into. Checked against every mapped ford's real
    /// road, and against roads that only point at one (docs/decisions/2A.md 2A-15).
    func isOnYourWay(_ c: LowCrossing, _ along: Double, _ ctx: AheadContext, _ onHighway: GroundFile.Highway?, _ index: SurfaceIndex?) -> Bool {
        if onHighway == .freeway { return false }
        func within(seconds: Double, orMiles: Double) -> Bool { along <= max(orMiles, ctx.speedMPH / 3600 * seconds) }
        // Close and right in front: roads often bend just before a ford, so its direction can't be matched. Not beside a
        // paved highway you're on.
        if within(seconds: 12, orMiles: 0.1), abs(AheadOfMe.alongAndOffset(c.point, ctx).offset) <= 0.02,
           onHighway == nil || !files.contains(where: { $0.isPaved(near: c.point, miles: 0.08) }) { return true }
        if let b = c.bearing {
            let off = RoadIndex.angle(b, ctx.heading)
            if min(off, 180 - off) > 30 { return false }
        }
        // Where the unpaved list can't confirm the road, only the next 40 seconds: farther out, most are on another road.
        let soon = within(seconds: 40, orMiles: 0.25)
        if c.surface == .paved { return soon }
        // On a paved highway, a ford on gravel or a trail is on another road.
        if onHighway != nil { return false }
        // Roads whose surface nobody has mapped aren't in the unpaved list.
        if c.surface == nil || c.surface == .unknown { return soon }
        guard let index else { return true }
        // The last stretch before it has to be unpaved road, all of it.
        return stride(from: max(0, along - 0.3), through: along, by: 0.1).allSatisfy { m in
            let p = m == 0 ? ctx.position : Geo.destination(from: ctx.position, bearingDegrees: ctx.heading, miles: m)
            if case .listed = surface(p, index, meters: 45) { return true }
            return false
        }
    }

    /// Heavy rain on radar within 8 miles straight ahead, at highway speed.
    public func hydroAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        let v = settings().hydroAhead
        guard v != .off, ctx.speedMPH >= 50, let r = radar, r.isFresh(now) else { return [] }
        guard let hit = ahead(ctx, miles: 8, step: 0.5).first(where: { r.rate(at: $0.point) >= 1 }), !Self.snowing(at: hit.point, obs: obs(), now: now) else { return [] }
        if case .listed(let c) = surface(ctx.position, surfaceIndex(near: ctx.position, now: now)), c != .unknown { return [] }
        let rate = r.rate(at: hit.point)
        let amount = rate >= 2 ? "2 inches an hour or more" : "an inch an hour or more"
        let here = hit.miles < 0.6
        return [DrivingAlert(id: "\(layerID).rain", title: "Hydroplaning risk \(here ? "here" : "· \(AheadOfMe.shortDistance(hit.miles))")",
                             spoken: "Very heavy rain \(here ? "here" : "ahead, " + AheadOfMe.spokenDistance(hit.miles)), about \(amount) on radar. Slow down, your tires could hydroplane.",
                             miles: hit.miles, systemImage: "cloud.heavyrain.fill", color: HydroLayer.colors[rate >= 2 ? 1 : 0], priority: 0,
                             speak: voice(v, "hydro", id: "\(layerID).rain", quietFor: 1800, now: now), layerID: layerID)]
    }

    /// At or below 35°F at the nearest fresh station, strong echoes are snow, sleet or melting snow, not a downpour.
    static func snowing(at p: GeoPoint, obs: [RoadOb], now: Date) -> Bool {
        let near = obs.filter { $0.isFresh(now) && $0.airF != nil }.map { ($0, Geo.distanceMiles($0.point, p)) }.filter { $0.1 <= 45 }.min { $0.1 < $1.1 }
        return near.map { $0.0.airF! <= 35 } ?? false
    }

    public func deerAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        let v = settings().deerAhead
        guard v != .off, ctx.speedMPH >= 40 else { return [] }
        let time = DeerTime.at(ctx.position, now)
        guard let part = time.part else { return [] }
        let files = self.files
        // Outside the rut only the stretches with the most cover, or every road with a shelterbelt would go off.
        let least = time.rut ? 1 : 2
        let found = ahead(ctx, miles: 1, step: 0.1).filter { s in files.contains { $0.deer(at: s.point, heading: ctx.heading) >= least } }
        guard found.count >= 3, let first = found.first else { return [] }
        return [DrivingAlert(id: "\(layerID).zone", title: "Deer more likely \(first.miles < 0.15 ? "here" : "ahead") at \(part.rawValue)\(time.rut ? ", and it's the rut" : "")",
                             spoken: "Watch for deer. It's \(part.rawValue)\(time.rut ? " in the fall rut" : ""), and there's cover along this road.", miles: first.miles,
                             systemImage: "hare.fill", color: DeerLayer.colors[1], priority: 0, speak: voice(v, "deer", id: "\(layerID).zone", quietFor: 4 * 3600, now: now), layerID: layerID)]
    }

    // MARK: Map data

    /// Ground temperature hardly changes over 15 miles, and looking it up thousands of times is slow.
    private func groundLookup(now: Date) -> (GeoPoint) -> GroundInfo {
        let model = ground, obs = self.obs()
        var kept: [Int: GroundInfo] = [:]
        return { p in
            let y = Int((p.lat * 4).rounded()), x = Int((p.lon * 4).rounded()), k = y * 10_000 + x
            if let g = kept[k] { return g }
            let g = GroundInfo.at(GeoPoint(lat: Double(y) / 4, lon: Double(x) / 4), model: model, obs: obs, now: now)
            kept[k] = g
            return g
        }
    }

    /// How muddy a dirt road would be, cell by cell, with the edge of the area that was checked.
    public func mudGeoJSON(now: Date) -> Data {
        var g = GeoJSONBuilder()
        if let r = rain, r.isUsable(now) {
            let info = groundLookup(now: now), files = self.files
            var frozen = 0
            let runs = r.box.runs { i -> Int? in
                let p = r.box.center(i), ground = info(p)
                if ground.state == .frozen { frozen += 1 }
                let soil = files.lazy.compactMap { $0.soil(at: p) }.first
                let call = Mud.assess(surface: .dirt, soil: soil, rain: r, at: p, ground: ground, now: now)
                // 3: couldn't be checked, drawn gray so it doesn't look fine.
                return call.level != .none ? call.level.rawValue : call.unsure ? 3 : nil
            }
            for x in runs { g.shape(GeoShape(ring: x.ring), properties: ["level": .int(x.value)]) }
            let half = frozen * 2 > r.box.cols * r.box.rows
            g.line(r.box.outline, properties: ["label": .string(half ? "Mud: ground mostly frozen in this box" : "Mud checked inside this box"), "edge": 1])
        }
        for m in marks where m.kind == .muddy && now.timeIntervalSince(m.at) < 14 * 86400 {
            g.point(m.point, properties: ["mark": .string(m.id), "dim": .int(now.timeIntervalSince(m.at) > 72 * 3600 ? 1 : 0)])
        }
        return g.data
    }

    public func waterGeoJSON(you: GeoPoint?, now: Date) -> Data {
        var g = GeoJSONBuilder()
        for x in gauges?.value ?? [] {
            g.point(x.point, properties: ["gauge": .string(x.id), "kind": .string(x.stage.rawValue), "dim": .int(x.isFresh(now) ? 0 : 1)])
        }
        if let r = rising, now.timeIntervalSince(r.at) < 6 * 3600 {
            for s in r.value where (s.ends ?? .distantFuture) >= now { g.line(s.line, properties: ["rising": .string(s.id)]) }
        }
        if let you {
            let info = groundLookup(now: now)
            for c in Self.unique(files.flatMap { $0.crossings.filter { abs($0.point.lat - you.lat) < 0.4 && Geo.distanceMiles($0.point, you) <= ($0.ford ? 25 : 10) } }) {
                let call = water(c, now: now, ground: info(c.point))
                guard call.level != .none else { continue }
                g.point(c.point, properties: ["kind": .string(call.level == .likely ? "likely" : "possible"), "crossing": .string(c.key), "ford": .int(c.ford ? 1 : 0)])
            }
        }
        for m in marks where m.kind == .flooded { g.point(m.point, properties: ["kind": "mark", "mark": .string(m.id), "dim": .int(now.timeIntervalSince(m.at) > 48 * 3600 ? 1 : 0)]) }
        return g.data
    }

    public func hydroGeoJSON(now: Date) -> Data {
        var g = GeoJSONBuilder()
        if let r = radar, r.isFresh(now) {
            let obs = self.obs()
            var snow: [Int: Bool] = [:]
            for x in r.box.runs({ i -> Int? in
                // Drawn gray, so it doesn't look like no rain.
                if r.dbz[i].isNaN { return 2 }
                let rate = RadarColors.inchesPerHour(Double(r.dbz[i]))
                guard rate >= 1 else { return nil }
                let p = r.box.center(i), k = Int((p.lat * 4).rounded()) * 10_000 + Int((p.lon * 4).rounded())
                let s = snow[k] ?? Self.snowing(at: p, obs: obs, now: now)
                snow[k] = s
                return s ? nil : rate >= 2 ? 1 : 0
            }) { g.shape(GeoShape(ring: x.ring), properties: ["heavy": .int(x.value)]) }
        }
        return g.data
    }
}
