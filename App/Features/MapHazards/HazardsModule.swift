import SwiftUI
import Combine
import CoreLocation
import UIKit
import ChaseKit
import StormRadioCore
import MapCore
import HazardsCore
import LocalCore
import RoadsCore

/// Spec 08: road hazards on the map. Winter half: 511 closures, "no travel advised", road conditions, crashes and
/// stuck drivers, cameras, likely black ice, blowing snow, whiteout escape. Ground half: mud, low water, hydroplaning
/// and deer. All with their driving alerts. Registered in `App/Modules/AppModules.swift`.
struct MapHazardsModule: AppModule {
    var manifest: ModuleManifest { HazardsInfo.manifest }

    func settingsView(_ id: String) -> AnyView? {
        id == HazardsInfo.settingsPage ? AnyView(HazardsSettingsView()) : nil
    }

    func runJob(_ id: String, services: ChaseServices) async {
        switch id {
        case HazardsInfo.roadsJob: HazardsCenter.shared.checkRoads()
        case HazardsInfo.weatherJob: HazardsCenter.shared.checkWinter()
        default: break
        }
    }

    func start(services: ChaseServices) {
        HazardsCenter.shared.start(services: services)
    }
}

/// Downloads the state road reports and keeps the map layers fed. Every state is checked on its own, so a slow or
/// broken one never holds up the others, and all parsing happens off the main thread.
@MainActor
final class HazardsCenter: ObservableObject {
    static let shared = HazardsCenter()

    /// Bumped after every check, so the settings page and the map banner refresh.
    @Published private(set) var revision = 0
    @Published private(set) var checking: Set<HazardState> = []

    let store = HazardStore.shared
    let winter = WinterStore.shared
    let ground = GroundStore.shared
    let plows = PlowStore.shared
    let marks = HazardMarks(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Hazards/marks.json"))
    /// Problems with the downloaded mud, low water and deer files, by file name.
    @Published private(set) var fileProblems: [String: String] = [:]
    /// Station readings, forecasts and lists, by name: when each last worked and what went wrong since.
    @Published private(set) var sources: [String: SourceState] = [:]

    struct SourceState { var tried: Date?; var worked: Date?; var error: String? }

    private let http = HazardFetcher()
    private lazy var loader = StateLoader(http: http)
    private var services: ChaseServices?
    private var cancellables = Set<AnyCancellable>()
    private var lastMoving = Date.distantPast
    private var pushTask: Task<Void, Never>?
    private var groundPush: Task<Void, Never>?
    private var groundPushAgain = false
    private var loaded = false

    func start(services: ChaseServices) {
        guard self.services == nil else { return }
        self.services = services
        let layers: [any MapLayerModule] = [ConditionsLayer(), ClosuresLayer(), IncidentsLayer(HazardsInfo.incidents), IncidentsLayer(HazardsInfo.stuck),
                                            DriftingLayer(), IceLayer(), CamerasLayer(), PlowsLayer(), PlowedLayer(), WhiteoutLayer(),
                                            MudLayer(), WaterLayer(), HydroLayer(), DeerLayer()]
        for l in layers { MapLayerCenter.shared.register(l) }

        LayerDownloadCenter.shared.register(HazardsInfo.package)
        ground.marks = marks.all

        MapLayerCenter.shared.registerRoute(prefix: HazardsInfo.moduleID) { id in
            if id == "places" { return AnyView(HazardPlacesView()) }
            if id == "marks" { return AnyView(HazardMarksView(new: nil)) }
            if let m = Self.mark(route: id) { return AnyView(HazardMarksView(new: m)) }
            if id.hasPrefix("camera:"), let c = WinterStore.shared.camera(String(id.dropFirst(7))) { return AnyView(RoadCameraView(camera: c)) }
            return AnyView(ContentUnavailableView("Not available", systemImage: "questionmark.circle"))
        }

        services.$chase
            .map { $0.module(HazardsSettings.self) }
            .removeDuplicates()
            .sink { [weak self] s in
                self?.store.settings = s
                self?.push()
            }
            .store(in: &cancellables)
        // A layer that was just switched on gets its data right away.
        services.$chase
            .map { $0.module(MapSettings.self) }
            .removeDuplicates()
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.checkWinter() }
            .store(in: &cancellables)
        AppModel.shared.location.$location
            .compactMap { $0 }
            // One step later, so `position` below already reads this fix.
            .receive(on: RunLoop.main)
            .sink { [weak self] loc in
                guard let self else { return }
                // iOS often hands out a saved position first: that isn't driving now.
                if loc.speed >= 2.5, loc.timestamp > self.lastMoving { self.lastMoving = min(loc.timestamp, Date()) }
                // Out of an old position: look at the right states and bridges right away.
                let was = self.winter.position
                if let p = self.position, p.isCurrent(Date()), !(was?.isCurrent(Date()) ?? false) || Geo.distanceMiles(p.point, was?.point ?? p.point) > 5 {
                    self.winter.position = p
                    self.checkRoads()
                    self.checkWinter()
                }
            }
            .store(in: &cancellables)
        // Opening the Map checks right away if it's due.
        AppModel.shared.$selectedTab
            .removeDuplicates()
            .filter { $0 == .map }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.checkRoads()
                self?.checkWinter()
            }
            .store(in: &cancellables)
        services.$offlineRevision
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reloadGroundFiles() }
            .store(in: &cancellables)
        RoadsCenter.shared.$correctionsRevision
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.roadFixesChanged() }
            .store(in: &cancellables)
        loadSaved()
    }

    // MARK: Mud, low water, heavy rain and deer

    /// Reads the downloaded `hazards-<st>-ahead.json` files (off the main thread).
    private func reloadGroundFiles() { FileRereads.shared.request(HazardsInfo.moduleID) { [weak self] in await self?.readGroundFiles() } }

    private func readGroundFiles() async {
        guard let services else { return }
        let urls = services.offline.items(module: HazardsInfo.moduleID).filter { GroundFile.isFile($0.name) }.map(\.url)
        let ground = self.ground
        fileProblems = await Task.detached(priority: .utility) { ground.load(urls) }.value
        revision += 1
        push()
    }

    private func roadFixesChanged() {
        let all = RoadsCenter.shared.corrections.all.filter(\.accepted)
        ground.setRoadFixes(wet: all.filter { $0.kind == .wet }.map(\.point), surfaces: all.compactMap { c in c.kind.roadClass.map { (c.point, $0) } })
    }

    /// "mark:muddy:47.12345:-97.12345"
    private static func mark(route: String) -> HazardMark? {
        let p = route.split(separator: ":").map(String.init)
        guard p.count == 4, p[0] == "mark", let k = HazardMark.Kind(rawValue: p[1]), let lat = Double(p[2]), let lon = Double(p[3]) else { return nil }
        return HazardMark(kind: k, point: GeoPoint(lat: lat, lon: lon), at: Date())
    }

    /// False when it couldn't be saved.
    func addMark(_ m: HazardMark) -> Bool { defer { marksChanged() }; return marks.add(m) }
    func removeMark(_ id: String) -> Bool { defer { marksChanged() }; return marks.remove(id) }
    private func marksChanged() { ground.marks = marks.all; revision += 1; push() }

    /// Only for the layers that are on, and only while you drive, look at the map or have monitoring on.
    private func checkGround(saving: Bool, mapOpen: Bool) {
        guard let you = position?.point else { return }
        let ground = self.ground, http = self.http
        let mud = isOn(HazardsInfo.mud), water = isOn(HazardsInfo.water)
        if mud || water {
            // About 130 KB, new every hour. A new box right away when you've driven toward the edge of the old one.
            let box = ground.rainBox(for: you), moved = ground.rain.map { $0.box != box } ?? true
            run("rain", every: moved ? 120 : saving && !driving ? 3600 : 1800) {
                let r = try await GridFeed.loadRain(box, http: http, last: ground.rain)
                ground.rain = r
                await Self.keep(r, "rain.json")
            }
            // After 3 hours a "frozen" reading doesn't count anymore.
            run("ground", every: 2 * 3600) {
                let g = try GroundFeed.parse(try await http.fetch(GroundFeed.url(around: you)).data, now: Date())
                ground.ground = g
                await Self.keep(g, "ground.json")
            }
        }
        if water {
            // Again right away when you've left the area they were downloaded for.
            let now = Date(), slow: TimeInterval = saving && !driving ? 1800 : 900
            run("gauges", every: ground.gaugesCover(you, margin: 25, now: now) ? slow : 120) {
                ground.setGauges(try FloodFeeds.gauges(try await http.fetch(FloodFeeds.gaugesURL(around: you)).data), at: Date(), area: .init(you, miles: FloodFeeds.gaugeMiles))
            }
            run("rising", every: ground.risingCovers(you, margin: 5, now: now) ? slow : 120) {
                let r = try await FloodFeeds.loadRising(around: you, http: http)
                ground.setRising(r.list, at: Date(), area: .init(you, miles: r.miles))
            }
        }
        // About 45 KB each time.
        if isOn(HazardsInfo.hydro), driving || mapOpen {
            let box = ground.radarBox(for: you)
            run("radar", every: saving && !driving ? 600 : 300) { ground.radar = try await GridFeed.loadRadar(box, http: http) }
        }
    }

    // MARK: Which states, how often

    /// The iPad's last measured position with its age, else the radio's listening point (which may be far from you).
    var position: HazardPosition? {
        let model = AppModel.shared
        if let l = model.location.location, l.horizontalAccuracy >= 0 {
            return HazardPosition(point: GeoPoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude), measured: l.timestamp, accuracyMiles: l.horizontalAccuracy / 1609.34)
        }
        return model.currentReferencePoint.map { HazardPosition(point: $0, measured: nil) }
    }

    private var askedForPosition = Date.distantPast

    /// Parked, iOS stops reporting: with the app on screen, ask again when the position gets old.
    func refreshPosition(force: Bool = false) {
        guard UIApplication.shared.applicationState == .active, force || !(position?.isCurrent(Date()) ?? false),
              force || Date().timeIntervalSince(askedForPosition) > 110 else { return }
        askedForPosition = Date()
        AppModel.shared.location.requestOnce()
    }

    /// The states within about two hours' drive of anywhere you can be by now, or all six.
    var wantedStates: [HazardState] {
        let s = store.settings
        let all: [HazardState]
        if s.allStates { all = HazardState.allCases }
        else { all = HazardPosition.states(position, now: Date()) }
        return all.filter { !s.statesOff.contains($0) }
    }

    private var driving: Bool { Date().timeIntervalSince(lastMoving) < 300 }

    func checkRoads(force: Bool = false) {
        guard loaded else { return }
        let model = AppModel.shared, now = Date()
        if model.selectedTab == .map { refreshPosition() }
        let every = HazardPolling.interval(driving: driving, mapOpen: model.selectedTab == .map, monitoring: model.monitoring, saving: model.savingData)
        if force || every != nil {
            for state in wantedStates where !checking.contains(state) {
                if force || HazardPolling.isDue(store.status(state), every: every ?? 0, now: now) { check(state) }
            }
        }
        // Ages move on even when nothing is downloaded.
        push()
    }

    private func check(_ state: HazardState) {
        checking.insert(state)
        let loader = self.loader, store = self.store
        let offline = services?.offline
        Task.detached(priority: .utility) {
            let now = Date()
            do {
                let roads = try await loader.load(state, now: now)
                store.set(roads, triedAt: now)
                if let data = try? JSONEncoder.chaseKit.encode(roads) {
                    _ = try? offline?.save(data, module: HazardsInfo.cacheModule, name: Self.fileName(state),
                                            meta: OfflineMeta(title: "\(state.name) road reports", source: "State 511", region: state.rawValue))
                }
            } catch {
                store.fail(state, error.localizedDescription, at: now)
            }
            await MainActor.run {
                HazardsCenter.shared.checking.remove(state)
                HazardsCenter.shared.revision += 1
                HazardsCenter.shared.push()
            }
        }
    }

    // MARK: Saved copies (no signal, or the app was restarted)

    nonisolated static func fileName(_ s: HazardState) -> String { "roads-\(s.rawValue.lowercased()).json" }

    private func loadSaved() {
        let store = self.store
        let offline = services?.offline
        Task.detached(priority: .utility) {
            for s in HazardState.allCases {
                guard let c = offline?.cached(module: HazardsInfo.cacheModule, name: Self.fileName(s)),
                      let roads = try? JSONDecoder.chaseKit.decode(StateRoads.self, from: c.data) else { continue }
                store.set(roads)
            }
            func saved<T: Codable & Sendable>(_ name: String, _: T.Type) -> WinterStore.Timed<T>? {
                offline?.cached(module: HazardsInfo.cacheModule, name: name).flatMap { try? JSONDecoder.chaseKit.decode(WinterStore.Timed<T>.self, from: $0.data) }
            }
            var worked: [String: Date] = [:]
            for s in HazardState.allCases {
                if let c = saved("cameras2-\(s.rawValue).json", [RoadCamera].self) { WinterStore.shared.setCameras(c.value, state: s); worked["cameras-\(s.rawValue)"] = c.at }
                if let r = saved("rest-\(s.rawValue).json", [Refuge].self) { WinterStore.shared.setRefuges(r.value, key: s.rawValue); worked["rest-\(s.rawValue)"] = r.at }
            }
            if let p = saved("plowed.json", PlowStore.Saved.self) { PlowStore.shared.restore(p.value, now: Date()) }
            if let d = saved("drift.json", [DriftArea].self) { WinterStore.shared.drift = d; worked["drift"] = d.at }
            if let r = saved("rain.json", RainGrid.self) { GroundStore.shared.rain = r.value; worked["rain"] = r.at }
            if let g = saved("ground.json", [GroundPoint].self) { GroundStore.shared.ground = g.value; worked["ground"] = g.at }
            // Read the bridge list now, off the main thread, so the first alert doesn't wait for it.
            _ = BridgeList.shared.count
            let found = worked
            await MainActor.run {
                for (k, at) in found { HazardsCenter.shared.sources[k] = SourceState(tried: at, worked: at) }
                HazardsCenter.shared.loaded = true
                HazardsCenter.shared.revision += 1
                HazardsCenter.shared.checkRoads()
                HazardsCenter.shared.checkWinter()
            }
        }
    }

    // MARK: Stations, blowing snow, places to stop, cameras

    private func isOn(_ layer: String) -> Bool {
        services?.chase.module(MapSettings.self).isVisible(HazardsInfo.layer(layer), profile: AppModel.shared.settings.activeProfileID) ?? false
    }

    func checkWinter(force: Bool = false) {
        guard loaded else { return }
        let model = AppModel.shared, winter = self.winter, http = self.http
        let mapOpen = model.selectedTab == .map, saving = model.savingData
        let states = wantedStates
        winter.stuck = StuckReports.from(LocalReport.recentOnly(Array(LocalStore.shared.reports.values)), now: Date())
        guard driving || mapOpen || model.monitoring || force else { return }

        checkGround(saving: saving, mapOpen: mapOpen)

        // Mud and hydroplaning need the air temperature too (frozen ground isn't mud, snow isn't rain).
        if isOn(HazardsInfo.ice) || isOn(HazardsInfo.whiteout) || isOn(HazardsInfo.mud) || isOn(HazardsInfo.water) || isOn(HazardsInfo.hydro) || force,
           let every = force ? 0 : HazardPolling.stationInterval(driving: driving, mapOpen: mapOpen, monitoring: model.monitoring, saving: saving) {
            for url in Set(states.flatMap(StationFeeds.urls)) {
                run("stations \(url.absoluteString)", every: every) { winter.setObs(try StationFeeds.parse(try await http.fetch(url).data, from: url), from: url) }
            }
        }
        if isOn(HazardsInfo.whiteout) {
            run("shelters", every: saving ? 7200 : 3600) { winter.setRefuges(try RefugeFeeds.shelters(try await http.fetch(RefugeFeeds.sheltersURL).data), key: "shelters") }
            for s in states {
                guard let r = RefugeFeeds.restAreaRequest(s) else { continue }
                run("rest-\(s.rawValue)", every: 86400) {
                    let list = try RefugeFeeds.restAreas(try await http.fetch(r.url, json: r.body).data, state: s)
                    winter.setRefuges(list, key: s.rawValue)
                    await Self.keep(list, "rest-\(s.rawValue).json")
                }
            }
        }
        // About 200 KB, updated a few times a day.
        if isOn(HazardsInfo.drifting), mapOpen {
            run("drift", every: saving ? 6 * 3600 : 3 * 3600) {
                let list = try BlowingSnowIndex.parse(try await http.fetch(BlowingSnowIndex.url(day: 1)).data)
                winter.drift = .init(list, at: Date())
                await Self.keep(list, "drift.json")
            }
        }
        // Only the list of cameras. Pictures are downloaded when you open one.
        if isOn(HazardsInfo.cameras), mapOpen {
            // The nearby states first, then the rest, so every camera is on the map.
            for s in states + (saving ? [] : HazardState.allCases.filter { !states.contains($0) && !store.settings.statesOff.contains($0) }) {
                run("cameras-\(s.rawValue)", every: saving ? 3 * 86400 : 86400) {
                    var list: [RoadCamera] = []
                    for r in CameraFeeds.requests(s) { list += try CameraFeeds.parse(try await http.fetch(r.url, json: r.body).data, state: s) }
                    guard !list.isEmpty else { throw HazardFeedError.empty("The camera list") }
                    winter.setCameras(list, state: s)
                    await Self.keep(list, "cameras2-\(s.rawValue).json")
                }
            }
        }
        checkPlows(states: states, mapOpen: mapOpen, saving: saving)
        push()
    }

    /// Plow positions: only while a plow layer is on and you drive or look at the map. Every check also adds to "last
    /// plowed", and so does your PC if the engine is set up.
    private func checkPlows(states: [HazardState], mapOpen: Bool, saving: Bool) {
        let showPlowed = isOn(HazardsInfo.plowed)
        guard isOn(HazardsInfo.plows) || showPlowed, mapOpen || driving else { return }
        let plows = self.plows, roads = self.store, http = self.http, you = position?.point
        for s in states where PlowFeeds.states.contains(s) {
            run("plows-\(s.rawValue)", every: saving ? 600 : 240) {
                var list: [Plow] = []
                for r in PlowFeeds.requests(s, near: you) { list += try PlowFeeds.parse(try await http.fetch(r.url, json: r.body).data, state: s) }
                // Two lists can hold the same truck: the one with the older news first.
                list.sort { ($0.last?.at ?? .distantPast) < ($1.last?.at ?? .distantPast) }
                plows.add(list, state: s, roads: roads.status(s).roads, now: Date())
                if showPlowed { await Self.keep(plows.saved, "plowed.json") }
            }
        }
        if showPlowed, let url = plowLogURL(near: you) {
            run("plow-log", every: saving ? 900 : 300) { plows.set(pc: try PlowStore.parsePC(try await PlowLogRequest.data(url), now: Date())) }
        } else { plows.set(pc: nil) }
    }

    /// The engine's list, only for around you. Your place is rounded to about 7 miles, and only sent if you share it with your PC.
    private func plowLogURL(near you: GeoPoint?) -> URL? {
        guard let f = services?.chase.remoteFeeds, let base = RemoteFeedClient.feedsURL(f.baseURL),
              var c = URLComponents(url: base.appendingPathComponent("plow-log.json"), resolvingAgainstBaseURL: false) else { return nil }
        if f.sharePosition, let you { c.queryItems = [.init(name: "near", value: String(format: "%.1f,%.1f", you.lat, you.lon)), .init(name: "miles", value: "150")] }
        return c.url
    }

    /// Runs one download off the main thread if it's due. A failed one is tried again after 5 minutes.
    private func run(_ key: String, every: TimeInterval, _ work: @escaping @Sendable () async throws -> Void) {
        let s = sources[key] ?? SourceState()
        if let tried = s.tried, Date().timeIntervalSince(tried) < (s.error == nil ? every : min(every, 300)) - 5 { return }
        sources[key] = SourceState(tried: Date(), worked: s.worked, error: s.error)
        Task.detached(priority: .utility) {
            var problem: String?
            do { try await work() } catch { problem = error.localizedDescription }
            let message = problem
            await MainActor.run {
                let c = HazardsCenter.shared
                c.sources[key]?.error = message
                if message == nil { c.sources[key]?.worked = Date() }
                c.push()
            }
        }
    }

    private static func keep<T: Codable & Sendable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder.chaseKit.encode(WinterStore.Timed(value, at: Date())) else { return }
        _ = try? shared.services?.offline.save(data, module: HazardsInfo.cacheModule, name: name, meta: OfflineMeta(title: "Road hazards: \(name)", source: "State 511"))
    }

    /// The oldest station download that covers the states near you (nil = one of them never worked).
    var stationsChecked: Date? {
        let times = Set(wantedStates.flatMap(StationFeeds.urls)).map { sources["stations \($0.absoluteString)"]?.worked }
        return times.contains(nil) ? nil : times.compactMap { $0 }.min()
    }

    // MARK: Map

    /// Redraws the layers (built off the main thread; the map ignores data that didn't change).
    private func push() {
        pushTask?.cancel()
        let store = self.store, winter = self.winter, plows = self.plows
        let showPlows = isOn(HazardsInfo.plows), showPlowed = isOn(HazardsInfo.plowed)
        let you = position
        winter.position = you
        pushTask = Task.detached(priority: .utility) {
            let now = Date()
            let shown = store.shown(now: now)
            let normal = store.settings.showNormal
            var data = [(ClosuresLayer.source, RoadGeoJSON.closures(shown, now: now)),
                        (ConditionsLayer.source, RoadGeoJSON.conditions(shown, now: now, showNormal: normal)),
                        ("\(HazardsInfo.incidents).live", RoadGeoJSON.incidents(shown, now: now)),
                        ("\(HazardsInfo.stuck).live", winter.stuckGeoJSON(shown: shown, now: now)),
                        (IceLayer.source, winter.iceGeoJSON(you: you, now: now)),
                        (WhiteoutLayer.source, winter.whiteoutGeoJSON(you: you, now: now)),
                        (DriftingLayer.source, winter.driftGeoJSON(shown: shown, now: now)),
                        (CamerasLayer.source, winter.cameraGeoJSON())]
            if showPlows { data.append((PlowsLayer.source, plows.plowGeoJSON(now: now))) }
            if showPlowed { data.append((PlowedLayer.source, plows.plowedGeoJSON(now: now))) }
            let all = data
            guard !Task.isCancelled else { return }
            await MainActor.run { for (source, d) in all { MapLayerCenter.shared.setGeoJSON(data: d, source: source) } }
        }
        pushGround()
    }

    /// Mud, water and heavy rain take longer to work out, so closures and ice never wait for them. One at a time, and once
    /// more if something changed meanwhile (canceling it each time could keep it from ever finishing).
    private func pushGround() {
        guard groundPush == nil else { groundPushAgain = true; return }
        let ground = self.ground, you = position
        groundPush = Task.detached(priority: .utility) {
            let now = Date()
            let data = [(HydroLayer.source, ground.hydroGeoJSON(now: now)),
                        (MudLayer.source, ground.mudGeoJSON(now: now)),
                        (WaterLayer.source, ground.waterGeoJSON(you: you?.point, now: now))]
            await MainActor.run {
                for (source, d) in data { MapLayerCenter.shared.setGeoJSON(data: d, source: source) }
                let c = HazardsCenter.shared
                c.groundPush = nil
                if c.groundPushAgain { c.groundPushAgain = false; c.pushGround() }
            }
        }
    }

    /// The banner on the map: a state near you couldn't be checked (closures layer), your position is old while there's
    /// ice or a whiteout around, or the rain, flood or radar data for the ground layers is missing or for another place.
    func mapBanner(now: Date) -> String? {
        let roads = isOn(HazardsInfo.closures) ? store.problemText(states: wantedStates, now: now) : nil
        let place = (isOn(HazardsInfo.ice) || isOn(HazardsInfo.whiteout)) && winter.anyIceOrWhiteout(now: now) ? HazardPosition.problemText(position, now: now) : nil
        // Closures and winter first. Both lines about the position would say the same.
        let parts = [roads, place, groundProblem(now: now, position: place == nil)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    func groundProblem(now: Date, position includePosition: Bool = true) -> String? {
        let on = Set([HazardsInfo.mud, HazardsInfo.water, HazardsInfo.hydro].filter(isOn))
        guard !on.isEmpty else { return nil }
        return ground.problemText(you: position?.point, layers: on, now: now) ?? (includePosition ? position?.groundText(now: now) : nil)
    }
}
