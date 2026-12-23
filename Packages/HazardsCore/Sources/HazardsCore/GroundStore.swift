import Foundation
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore

/// Lets each kind of alert talk once, then keeps it to a banner for a while, so a wet day doesn't fill the radio.
struct TalkLimiter {
    /// How long a new alert may wait for the radio to be free.
    static let window: TimeInterval = 90
    private var started: [String: Date] = [:]

    mutating func mayTalk(_ kind: String, quietFor: TimeInterval, now: Date) -> Bool {
        if let s = started[kind], now >= s, now.timeIntervalSince(s) < quietFor { return now.timeIntervalSince(s) <= Self.window }
        started[kind] = now
        return true
    }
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
    private var _radar: RadarGrid?
    private var _marks: [HazardMark] = []
    private var _wetMarks: [GeoPoint] = []
    private var _fixes: [(point: GeoPoint, cls: RoadClass)] = []
    private var talk = TalkLimiter()
    private var road: (at: GeoPoint, time: Date, index: SurfaceIndex?)?

    private let settings: () -> HazardsSettings
    private let obs: () -> [RoadOb]
    private let surfaces: (GeoPoint) -> SurfaceIndex?

    public init(settings: @escaping () -> HazardsSettings = { HazardStore.shared.settings }, obs: @escaping () -> [RoadOb] = { WinterStore.shared.obs },
                surfaces: @escaping (GeoPoint) -> SurfaceIndex? = { RoadsAheadStore.shared.surfaceIndex(at: $0) }) {
        self.settings = settings
        self.obs = obs
        self.surfaces = surfaces
    }

    public var rain: RainGrid? { get { locked { _rain } } set { locked { _rain = newValue } } }
    public var ground: [GroundPoint] { get { locked { _ground } } set { locked { _ground = newValue } } }
    public var gauges: WinterStore.Timed<[RiverGauge]>? { get { locked { _gauges } } set { locked { _gauges = newValue } } }
    public var rising: WinterStore.Timed<[RisingStream]>? { get { locked { _rising } } set { locked { _rising = newValue } } }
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

    public func water(_ c: LowCrossing, now: Date, ground: GroundInfo? = nil) -> WaterCall {
        let flooded = marks.filter { $0.kind == .flooded && $0.at <= now && Geo.distanceMiles($0.point, c.point) <= 0.25 }.map { now.timeIntervalSince($0.at) / 3600 }.min()
        let r = rising.flatMap { now.timeIntervalSince($0.at) < 3 * 3600 ? $0.value : nil } ?? []
        let g = gauges.flatMap { now.timeIntervalSince($0.at) < 3 * 3600 ? $0.value : nil } ?? []
        return WaterCall.assess(c, rain: rain, ground: ground ?? groundInfo(c.point, now: now), gauges: g, rising: r, floodedMark: flooded, now: now)
    }

    /// What the map can't show right now, for the orange banner (nil: everything asked for is there).
    public func problemText(you: GeoPoint?, layers: Set<String>, now: Date) -> String? {
        guard let you else { return nil }
        var missing: [String] = []
        if layers.contains(HazardsInfo.mud) || layers.contains(HazardsInfo.water) {
            if rain.map({ !$0.isCurrent(now) || $0.at(you, hours: 24) == nil }) ?? true { missing.append("rain totals") }
        }
        if layers.contains(HazardsInfo.mud), groundInfo(you, now: now).state == .unknown { missing.append("ground temperature") }
        if layers.contains(HazardsInfo.water), !fresh(gauges?.at, now) || !fresh(rising?.at, now) { missing.append("flood data") }
        if layers.contains(HazardsInfo.hydro), !(radar?.isFresh(now) ?? false) { missing.append("heavy rain on radar") }
        guard !missing.isEmpty else { return nil }
        let list = missing.count == 1 ? missing[0] : missing.dropLast().joined(separator: ", ") + " and " + missing.last!
        return "Couldn't check \(list): mud, flooding or hydroplaning may be missing here"
    }

    private func fresh(_ at: Date?, _ now: Date) -> Bool { at.map { now.timeIntervalSince($0) < 3 * 3600 } ?? false }

    // MARK: Driving alerts. All below closures (3); bridge ice and whiteouts (2) come before all but water.

    private func voice(_ v: AlertVoice, _ kind: String, quietFor: TimeInterval, now: Date, worthSaying: Bool = true) -> Bool {
        guard v == .spoken, worthSaying else { return false }
        return locked { talk.mayTalk(kind, quietFor: quietFor, now: now) }
    }

    /// Spots straight ahead, `step` miles apart.
    private func ahead(_ ctx: AheadContext, miles: Double, step: Double) -> [(miles: Double, point: GeoPoint)] {
        stride(from: 0, through: miles, by: step).map { ($0, $0 == 0 ? ctx.position : Geo.destination(from: ctx.position, bearingDegrees: ctx.heading, miles: $0)) }
    }

    public func mudAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        let v = settings().mudAhead
        guard v != .off else { return [] }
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
        let talks = voice(v, "mud", quietFor: 3600, now: now, worthSaying: likely)
        return [DrivingAlert(id: "\(layerID).\(likely ? "likely" : "possible")",
                             title: "\(call.title) \(here ? "here" : "ahead · \(AheadOfMe.shortDistance(first.miles))") (estimate)",
                             spoken: (here ? "This \(kind) is likely muddy" : "The \(kind) ahead is likely muddy, \(AheadOfMe.spokenDistance(first.miles))") + ". That's an estimate from rain and soil.",
                             miles: first.miles, systemImage: "drop.triangle.fill", color: MudLayer.color(call.level), priority: 1, speak: talks, layerID: layerID)]
    }

    public func waterAlerts(_ ctx: AheadContext, now: Date, layerID: String) -> [DrivingAlert] {
        let v = settings().waterAhead
        guard v != .off else { return [] }
        let near = Self.unique(files.flatMap { $0.crossings(near: ctx.position, miles: 1.5) })
            + marks.filter { $0.kind == .flooded && now.timeIntervalSince($0.at) < 48 * 3600 }.map { LowCrossing(point: $0.point, ford: true) }
        guard !near.isEmpty else { return [] }
        let ground = groundInfo(ctx.position, now: now)
        let hits = near.compactMap { c -> (LowCrossing, Double, WaterCall)? in
            let (along, off) = AheadOfMe.alongAndOffset(c.point, ctx)
            guard along > 0.01, along <= 1.5, abs(off) <= 0.03 + 0.02 * along else { return nil }
            let call = water(c, now: now, ground: ground)
            return call.level == .none ? nil : (c, along, call)
        }
        guard let (c, miles, call) = hits.min(by: { ($0.0.ford ? 0 : 1, $0.1) < ($1.0.ford ? 0 : 1, $1.1) }) else { return [] }
        // "Possible" crossings are often culverts nobody mapped, so those stay a banner, and share one id.
        let talks = voice(v, c.ford ? "ford" : "possible", quietFor: 600, now: now, worthSaying: c.ford)
        let what = c.ford ? "Low-water crossing" : "Possible low-water crossing"
        return [DrivingAlert(id: c.ford ? "\(layerID).\(c.key)" : "\(layerID).possible", title: "\(what) · \(AheadOfMe.shortDistance(miles)) · \(call.title.lowercased())",
                             spoken: "Low water crossing \(AheadOfMe.spokenDistance(miles)). It \(call.level == .likely ? "could well" : "could") be under water. Don't drive into water you can't see the bottom of.",
                             miles: miles, systemImage: "water.waves", color: WaterLayer.color(call.level), priority: 2, speak: talks, layerID: layerID)]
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
                             miles: hit.miles, systemImage: "cloud.heavyrain.fill", color: HydroLayer.colors[rate >= 2 ? 1 : 0], priority: 1,
                             speak: voice(v, "hydro", quietFor: 1800, now: now), layerID: layerID)]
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
                             systemImage: "hare.fill", color: DeerLayer.colors[1], priority: 1, speak: voice(v, "deer", quietFor: 4 * 3600, now: now), layerID: layerID)]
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
            for c in Self.unique(files.flatMap { $0.crossings.filter { abs($0.point.lat - you.lat) < 0.4 && Geo.distanceMiles($0.point, you) <= 25 } }) {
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
