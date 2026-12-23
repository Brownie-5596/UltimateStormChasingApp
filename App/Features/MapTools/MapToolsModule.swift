import SwiftUI
import Combine
import CoreLocation
import StormRadioCore
import ChaseKit
import MapCore
import RoadsCore
import RadioPlusCore
import ChaseLogCore
import MapToolsCore
import HazardsCore

/// Spec 10: escape check, intercept calculator, storm-side warnings, chaser traffic and cell signal. Registered in
/// `App/Modules/AppModules.swift`.
struct MapToolsModule: AppModule {
    var manifest: ModuleManifest { MapToolsInfo.manifest }

    func sectionView(_ id: String) -> AnyView? {
        id == MapToolsInfo.section ? AnyView(EscapeInterceptView()) : nil
    }

    func settingsView(_ id: String) -> AnyView? {
        id == MapToolsInfo.settingsPage ? AnyView(MapToolsSettingsView()) : nil
    }

    func runJob(_ id: String, services: ChaseServices) async {
        switch id {
        case MapToolsInfo.trafficJob: await MapToolsCenter.shared.refreshTraffic()
        case MapToolsInfo.signalJob: await MapToolsCenter.shared.refreshSignal()
        default: break
        }
    }

    func start(services: ChaseServices) { MapToolsCenter.shared.start(services: services) }
}

/// Your own closed / impassable marks (spec 03). They're places to avoid, not a check of anything.
struct OwnRoadMarks: RoadHazardProviding {
    func roadHazards(near point: GeoPoint, miles: Double, now: Date) async -> RoadHazards {
        let marks = await MainActor.run { RoadsCenter.shared.corrections.all }
        let items = marks.filter { $0.accepted && Geo.distanceMiles($0.point, point) <= miles }.compactMap { m -> RoadHazards.Item? in
            let kind: RoadHazards.Kind, effect: RoadHazards.Item.Effect, title: String
            switch m.kind {
            case .closed: (kind, effect, title) = (.closures, .blocks, "You marked it closed")
            case .wet: (kind, effect, title) = (.mud, .blocks, "You marked it impassable when wet")
            case .minmaint, .trail: (kind, effect, title) = (.mud, .blocks, "You marked it \(m.kind.title.lowercased())")
            case .dirt: (kind, effect, title) = (.mud, .slows(2), "You marked it dirt")
            case .paved, .gravel, .open: return nil
            }
            return RoadHazards.Item(id: "mark-\(m.id)", kind: kind, effect: effect, title: title + (m.roadName.map { ": \($0)" } ?? ""),
                                    point: m.point, wayID: m.wayID)
        }
        return RoadHazards(items: items)
    }
}

/// Your "Water over the road here" and "Muddy here" marks (spec 08).
struct OwnWaterAndMud: RoadHazardProviding {
    func roadHazards(near point: GeoPoint, miles: Double, now: Date) async -> RoadHazards {
        MarkedRoads.hazards(await MainActor.run { HazardsCenter.shared.marks.all }, near: point, miles: miles, now: now)
    }
}

/// The state road reports and black ice of the hazards module (spec 08). Asks for new ones when a state's are old, and
/// waits a moment for them; what isn't there by then is "not checked".
struct StateRoadReports: RoadHazardProviding {
    func roadHazards(near point: GeoPoint, miles: Double, now: Date) async -> RoadHazards {
        let states = StateRoadHazards.states(near: point, miles: miles), store = HazardStore.shared
        func due() -> Bool { states.contains { !store.status($0).freshness(now: Date()).isCurrent } }
        if due() {
            await MainActor.run {
                // Not again within 2 minutes of a try, so no signal doesn't mean trying all the time.
                let tried = states.compactMap { store.status($0).lastTry }.max() ?? .distantPast
                if Date().timeIntervalSince(tried) > 120 { HazardsCenter.shared.checkRoads(force: true) }
            }
            for _ in 0..<12 where due() {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if await MainActor.run(body: { HazardsCenter.shared.checking.isEmpty }) { break }
            }
        }
        return await StateRoadHazards().roadHazards(near: point, miles: miles, now: Date())
    }
}

@MainActor
final class MapToolsCenter: ObservableObject {
    static let shared = MapToolsCenter()

    let store = MapToolsStore()
    /// Closures, mud, flooding and winter roads. A module that knows about one adds itself here from its `start(services:)`.
    var hazardSources: [any RoadHazardProviding] = [OwnRoadMarks(), OwnWaterAndMud(), StateRoadReports()]

    /// Storms the tools can use, nearest first: warnings with a position, radar storms, and one you typed.
    @Published private(set) var storms: [TrackedStorm] = []
    /// The storm to open the page on (from the red button on the Radio tab).
    @Published var asked: String?
    /// The storms known right now, all of them: every way out is checked against these.
    private var known: [TrackedStorm] = []
    /// A storm you typed in.
    @Published var typed: TrackedStorm? { didSet { updateStorms() } }
    @Published private(set) var loadedStates: [String] = []
    @Published private(set) var loadProblems: [String: String] = [:]
    @Published private(set) var loading = false
    @Published private(set) var trafficTime: Date?

    /// A route from Escape or Intercept is drawn on the map.
    @Published private(set) var onMap = false

    private var clearTask: Task<Void, Never>?
    private var services: ChaseServices?
    private var cancellables = Set<AnyCancellable>()
    private var loadedKey = ""
    private var loadTask: Task<Void, Never>?

    private var model: AppModel { AppModel.shared }

    func start(services: ChaseServices) {
        guard self.services == nil else { return }
        self.services = services
        for l in [ToolRoutesLayer(store: store), ChaserTrafficLayer(), CellSignalLayer()] as [any MapLayerModule] {
            MapLayerCenter.shared.register(l)
        }
        LayerDownloadCenter.shared.register(MapToolsInfo.package)
        MapLayerCenter.shared.registerRoute(prefix: MapToolsInfo.moduleID) { id in AnyView(EscapeInterceptContent(stormID: id)) }
        services.$chase.map { $0.module(MapToolsSettings.self) }.removeDuplicates()
            .sink { [store] s in store.settings = s }
            .store(in: &cancellables)
        model.$activeAlerts.map { _ in () }
            .merge(with: DashboardStore.shared.$storms.map { _ in () })
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateStorms() }
            .store(in: &cancellables)
        model.$spotters.map { _ in () }
            .merge(with: model.$chaserStates.map { _ in () })
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateCars() }
            .store(in: &cancellables)
        Task { await refreshSignal() }
    }

    // MARK: Storms

    func updateStorms(now: Date = Date()) {
        // Your device's own position. The radio's listening point can be far from you.
        let you = model.livePoint
        var list: [TrackedStorm] = []
        // One entry for each warning: an update keeps its warning's number, and the newest one counts.
        let alerts: [WeatherAlert] = model.activeAlerts.map(\.alert).filter { a in
            ["Tornado Warning", "Severe Thunderstorm Warning"].contains(a.event) && (a.endTime ?? .distantFuture) > now
        }
        let warnings: [TrackedStorm] = alerts.compactMap { TrackedStorm(alert: $0) }.sorted { $0.time > $1.time }
        for w in warnings where !list.contains(where: { $0.id == w.id }) { list.append(w) }
        if let s = DashboardStore.shared.storms {
            for cell in s.value.cells {
                let c = RadarCell(cell, time: s.value.valid ?? s.fetchedAt)
                guard c.probSevere >= 20 || c.probTor >= 5 else { continue }
                let title = "Radar storm, \(Int(c.probSevere.rounded()))% severe, \(Int(c.probTor.rounded()))% tornado"
                // Placed by its outline: the middle in NOAA's file is rounded, and can be far off.
                if let t = TrackedStorm.radar(id: "radar-\(c.id)", title: title, outline: cell.outline, time: c.time, towardDegrees: c.heading,
                                              speedMPH: c.speedMPH, tornado: c.probTor >= 20) { list.append(t) }
            }
        }
        if let typed { list.append(typed) }
        known = list
        list = list.filter { $0.age(now: now) <= TrackedStorm.uselessAfter }
        if let you {
            var near: [(storm: TrackedStorm, order: Double)] = []
            for s in list {
                let miles: Double = s.positions(at: now).map { Geo.distanceMiles($0, you) }.min() ?? .infinity
                guard miles <= 200 else { continue }
                // Warnings first within the same few miles: people wrote them.
                near.append((storm: s, order: s.source == .radar ? miles : miles - 10))
            }
            near.sort { $0.order < $1.order }
            list = near.prefix(30).map { $0.storm }
        }
        storms = list
        store.storms = list
    }

    /// Every storm known, and how old the warnings and radar storms are.
    var otherStorms: OtherStorms {
        var ok: Date? = model.sourceStatus["NWS alerts"]?.lastSuccess
        if model.alertSource == .backup, let b = model.sourceStatus[StormMonitor.backupStatusName]?.lastSuccess { ok = max(ok ?? b, b) }
        // Turned off in the radio's settings, or only loaded around a listening point somewhere else: then they aren't all here.
        let allOn = ["Tornado Warning", "Severe Thunderstorm Warning"].allSatisfy {
            let r = model.profile.rule(for: $0)
            return r.enabled && r.mode != .off
        }
        var near = true
        if model.settings.general.limitToNearbyStates, let you = model.livePoint, let ref = model.currentReferencePoint {
            near = Geo.distanceMiles(you, ref) < 100
        }
        return OtherStorms(storms: known, warnings: allOn && near ? ok : nil, radar: DashboardStore.shared.storms?.fetchedAt)
    }

    /// Downloads the newest radar storms (the Dashboard's copy, at most every 2 minutes).
    func refreshStorms() async {
        await DashboardStore.shared.loadStorms(force: false)
        updateStorms()
    }

    // MARK: Roads

    /// Downloaded states near a place, and those that should be but aren't.
    func missingStates(near p: GeoPoint) -> [String] {
        let have = Set((services?.offline.items(module: MapToolsInfo.routingID) ?? []).compactMap { MapToolsInfo.state(ofFile: $0.name) })
        return StateBoxes.near(p, miles: 40).subtracting(have).sorted()
    }

    /// Loads the roads around a place (nothing to do when they're loaded already). A few seconds, off the main thread.
    func loadRoads(near p: GeoPoint) async {
        while let t = loadTask { await t.value }
        let want = StateBoxes.near(p)
        let files = (services?.offline.items(module: MapToolsInfo.routingID) ?? []).compactMap { i -> (state: String, url: URL, key: String)? in
            guard let st = MapToolsInfo.state(ofFile: i.name), want.contains(st) else { return nil }
            return (st, i.url, "\(st)\(i.meta?.version ?? "")\(i.sizeBytes)")
        }.sorted { $0.state < $1.state }
        let key = files.map(\.key).joined(separator: " ")
        guard key != loadedKey else { return }
        loading = true
        let t = Task { @MainActor in
            // Let the old roads go first, so two sets aren't in memory at once.
            store.network = nil
            let result = await Task.detached(priority: .userInitiated) { () -> (RoadNetwork?, [String], [String: String]) in
                var graphs: [RoadGraph] = [], problems: [String: String] = [:]
                for f in files {
                    do { graphs.append(try RoadGraph(contentsOf: f.url)) } catch { problems[f.state] = error.localizedDescription }
                }
                return (graphs.isEmpty ? nil : RoadNetwork(graphs), graphs.map(\.state), problems)
            }.value
            store.network = result.0
            loadedStates = result.1
            loadProblems = result.2
            loadedKey = key
            loading = false
            loadTask = nil
        }
        loadTask = t
        await t.value
    }

    /// What's known about bad roads around a place, from every source. One that takes over 5 seconds counts as "not checked".
    func hazards(near p: GeoPoint, miles: Double = 90, now: Date = Date()) async -> RoadHazards {
        await RoadHazards.gather(from: hazardSources, near: p, miles: miles, now: now)
    }

    /// The roads around a place with what's known about them, ready for routes.
    func router(near p: GeoPoint, miles: Double = 90, now: Date = Date()) async -> Router {
        await loadRoads(near: p)
        let h = await hazards(near: p, miles: miles, now: now), rules = store.settings.rules, net = store.network ?? RoadNetwork([])
        return await Task.detached(priority: .userInitiated) { Router(network: net, rules: rules, hazards: h, now: now) }.value
    }

    /// Your GPS course while moving.
    var heading: Double? {
        guard let l = model.location.location, l.speed > 2, l.course >= 0, abs(l.timestamp.timeIntervalSinceNow) < 60 else { return nil }
        return l.course
    }

    // MARK: Your position

    /// Where this device last said it was, however old. Look at `PositionFix.problem` before starting a route from it.
    var fix: PositionFix? {
        guard let l = model.location.location else { return nil }
        return PositionFix(point: GeoPoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude), time: l.timestamp,
                           accuracyMeters: l.horizontalAccuracy, speedMPH: l.speed >= 0 ? l.speed * 2.23694 : nil)
    }

    /// Why no route can start from your position now, or nil.
    func positionProblem(now: Date = Date()) -> String? {
        let why = fix.map { $0.problem(now: now) } ?? PositionFix.missing
        let off = model.location.authorization == .denied || model.location.authorization == .restricted
        return why.map { off ? "\($0) Location is off for this app: turn it on in the Settings app." : $0 }
    }

    /// Standing still, iOS sends nothing new, and a position gets too old while you read or type. Asks again when it's
    /// about to. Runs until it's cancelled (the page closed).
    func keepPosition() async {
        while !Task.isCancelled {
            if positionProblem() != nil || (fix?.age(now: Date()) ?? .infinity) > 30 { model.location.requestOnce() }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
        }
    }

    /// Asks for a new position when the last one isn't good enough, and waits a few seconds for it.
    func freshPosition() async -> GeoPoint? {
        if positionProblem() != nil || (fix?.age(now: Date()) ?? 0) > 20 { model.location.requestOnce() }
        for _ in 0..<20 where positionProblem() != nil { try? await Task.sleep(nanoseconds: 400_000_000) }
        return positionProblem() == nil ? fix?.point : nil
    }

    /// What to say about the position a route started from.
    private func positionNotes(now: Date) -> [String] {
        guard let fix else { return [PositionFix.missing] }
        return fix.problem(now: now).map { ["\($0) These routes may not start where you are."] } ?? fix.notes(now: now)
    }

    // MARK: Tools

    /// Ways out, checked against every storm known.
    func escape(from you: GeoPoint, storm: TrackedStorm) async -> EscapeCheck {
        let now = Date(), h = heading, others = otherStorms
        let r = await router(near: you, now: now)
        var c = await Task.detached(priority: .userInitiated) {
            EscapeCheck.run(from: you, heading: h, storm: storm, others: others, router: r, now: now)
        }.value
        c.cautions = positionNotes(now: now) + c.cautions
        return c
    }

    func intercept(from you: GeoPoint, storm: TrackedStorm, gallons: Double?) async -> InterceptPlan {
        let now = Date(), h = heading, s = store.settings
        // Closures for everywhere it could send you, not only around you.
        let r = await router(near: you, miles: RoadHazards.reach(minutes: s.intercept.horizonMinutes), now: now)
        let fuel = gallons.map { InterceptPlan.Fuel(gallons: $0, mpg: s.mpg) }
        var p = await Task.detached(priority: .userInitiated) {
            InterceptPlan.run(from: you, heading: h, storm: storm, router: r, now: now, options: s.intercept, fuel: fuel)
        }.value
        p.cautions = positionNotes(now: now) + p.cautions
        return p
    }

    /// Gallons left, from the chase log's last fill-up (taken as a full tank) and the miles since. Nil without one in
    /// the last three days.
    func estimatedGallons() async -> Double? {
        guard let services, let last = ChaseLog.shared.chases.flatMap(\.fuel).max(by: { $0.time < $1.time }),
              -last.time.timeIntervalSinceNow < 3 * 86400, last.time < Date() else { return nil }
        let track = services.track, s = store.settings, since = last.time
        guard s.mpg > 0 else { return nil }
        let miles = await Task.detached(priority: .userInitiated) { () -> Double in
            let p = track.points(from: since, to: Date())
            var sum = 0.0
            for (a, b) in zip(p, p.dropFirst()) {
                sum += Geo.distanceMiles(GeoPoint(lat: a.lat, lon: a.lon), GeoPoint(lat: b.lat, lon: b.lon))
            }
            return sum
        }.value
        return max(0, s.tankGallons - miles / s.mpg)
    }

    func showOnMap(route: MapToolsCore.Route?, storm: TrackedStorm?) {
        MapLayerCenter.shared.setGeoJSON(ToolRoutesLayer.geoJSON(route: route, storm: storm, network: store.network, now: Date()),
                                         source: ToolRoutesLayer.source)
        MapLayerCenter.shared.show(layer: MapToolsInfo.routes)
        onMap = true
        // Half an hour later neither the route nor the storm's area is right any more.
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000_000)
            if !Task.isCancelled { self?.clearMap() }
        }
        var points = route?.line ?? []
        if let s = storm { points += s.positions(at: Date()) }
        MapLayerCenter.shared.focus(points)
        model.open(.map)
    }

    func clearMap() {
        clearTask?.cancel()
        onMap = false
        MapLayerCenter.shared.setGeoJSON(GeoJSONBuilder(), source: ToolRoutesLayer.source)
    }

    // MARK: Chaser traffic

    private func updateCars() {
        // Only where and when: names stay out of this.
        let named = Set(model.spotters.map(\.name))
        let all = model.spotters + model.chaserStates.compactMap(\.position).filter { !named.contains($0.name) }
        store.cars = all.compactMap { s in s.time.map { ChaserTraffic.Car(point: s.point, time: $0) } }
        MapLayerCenter.shared.setGeoJSON(ChaserTrafficLayer.geoJSON(store.cars, now: Date()), source: ChaserTrafficLayer.source)
        trafficTime = store.cars.map(\.time).max()
    }

    func refreshTraffic() async {
        updateStorms()
        guard let services, let you = model.youPoint else { return }
        let near = storms.contains { s in s.positions(at: Date()).contains { Geo.distanceMiles($0, you) < 60 } }
        let layerOn = services.chase.module(MapSettings.self).isVisible(MapToolsInfo.layer(MapToolsInfo.traffic), profile: model.settings.activeProfileID)
        // Roads for "ahead" warnings only when there's a storm around.
        if near { await loadRoads(near: you) }
        guard (near && store.settings.busyRoadAlerts) || layerOn else { return updateCars() }
        await model.refreshChaserPositions()
        updateCars()
    }

    // MARK: Cell signal

    func refreshSignal() async {
        let root = ChaseLog.root
        let spots = await Task.detached(priority: .utility) { () -> [SignalMap.Spot] in
            let now = Date()
            return ChaseLogStore(root: root).signal(from: now.addingTimeInterval(-2 * 365 * 86400), to: now).compactMap { s in
                s.point.map { SignalMap.Spot(point: $0, time: s.time, worked: s.dataWorked, latencyMs: s.latencyMs.map(Double.init)) }
            }
        }.value
        store.spots = spots
        let json = await Task.detached(priority: .utility) { CellSignalLayer.geoJSON(spots).data }.value
        MapLayerCenter.shared.setGeoJSON(data: json, source: CellSignalLayer.source)
    }
}
