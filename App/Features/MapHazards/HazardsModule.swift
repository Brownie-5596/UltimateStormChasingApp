import SwiftUI
import Combine
import CoreLocation
import UIKit
import ChaseKit
import StormRadioCore
import MapCore
import HazardsCore
import LocalCore

/// Spec 08: road hazards on the map. Winter half: 511 closures, "no travel advised", road conditions, crashes and
/// stuck drivers, cameras, likely black ice, blowing snow, whiteout escape, and their driving alerts. Registered in `App/Modules/AppModules.swift`.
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
    /// Station readings, forecasts and lists, by name: when each last worked and what went wrong since.
    @Published private(set) var sources: [String: SourceState] = [:]

    struct SourceState { var tried: Date?; var worked: Date?; var error: String? }

    private let http = HazardFetcher()
    private lazy var loader = StateLoader(http: http)
    private var services: ChaseServices?
    private var cancellables = Set<AnyCancellable>()
    private var lastMoving = Date.distantPast
    private var pushTask: Task<Void, Never>?
    private var loaded = false

    func start(services: ChaseServices) {
        guard self.services == nil else { return }
        self.services = services
        let layers: [any MapLayerModule] = [ConditionsLayer(), ClosuresLayer(), IncidentsLayer(HazardsInfo.incidents), IncidentsLayer(HazardsInfo.stuck),
                                            DriftingLayer(), IceLayer(), CamerasLayer(), WhiteoutLayer()]
        for l in layers { MapLayerCenter.shared.register(l) }

        MapLayerCenter.shared.registerRoute(prefix: HazardsInfo.moduleID) { id in
            if id == "places" { return AnyView(HazardPlacesView()) }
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
        loadSaved()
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
                if let c = saved("cameras-\(s.rawValue).json", [RoadCamera].self) { WinterStore.shared.setCameras(c.value, state: s); worked["cameras-\(s.rawValue)"] = c.at }
                if let r = saved("rest-\(s.rawValue).json", [Refuge].self) { WinterStore.shared.setRefuges(r.value, key: s.rawValue); worked["rest-\(s.rawValue)"] = r.at }
            }
            if let d = saved("drift.json", [DriftArea].self) { WinterStore.shared.drift = d; worked["drift"] = d.at }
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

        if isOn(HazardsInfo.ice) || isOn(HazardsInfo.whiteout) || force,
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
            for s in states {
                run("cameras-\(s.rawValue)", every: saving ? 3 * 86400 : 86400) {
                    var list: [RoadCamera] = []
                    for r in CameraFeeds.requests(s) { list += try CameraFeeds.parse(try await http.fetch(r.url, json: r.body).data, state: s) }
                    guard !list.isEmpty else { throw HazardFeedError.empty("The camera list") }
                    winter.setCameras(list, state: s)
                    await Self.keep(list, "cameras-\(s.rawValue).json")
                }
            }
        }
        push()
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
        let store = self.store, winter = self.winter
        let you = position
        winter.position = you
        pushTask = Task.detached(priority: .utility) {
            let now = Date()
            let shown = store.shown(now: now)
            let normal = store.settings.showNormal
            let data = [(ClosuresLayer.source, RoadGeoJSON.closures(shown, now: now)),
                        (ConditionsLayer.source, RoadGeoJSON.conditions(shown, now: now, showNormal: normal)),
                        ("\(HazardsInfo.incidents).live", RoadGeoJSON.incidents(shown, now: now)),
                        ("\(HazardsInfo.stuck).live", winter.stuckGeoJSON(shown: shown, now: now)),
                        (IceLayer.source, winter.iceGeoJSON(you: you, now: now)),
                        (WhiteoutLayer.source, winter.whiteoutGeoJSON(you: you, now: now)),
                        (DriftingLayer.source, winter.driftGeoJSON(shown: shown, now: now)),
                        (CamerasLayer.source, winter.cameraGeoJSON())]
            guard !Task.isCancelled else { return }
            await MainActor.run { for (source, d) in data { MapLayerCenter.shared.setGeoJSON(data: d, source: source) } }
        }
    }

    /// The banner on the map: a state near you couldn't be checked (closures layer), or there's ice or a whiteout around
    /// and your position is old.
    func mapBanner(now: Date) -> String? {
        let roads = isOn(HazardsInfo.closures) ? store.problemText(states: wantedStates, now: now) : nil
        let place = (isOn(HazardsInfo.ice) || isOn(HazardsInfo.whiteout)) && winter.anyIceOrWhiteout(now: now) ? HazardPosition.problemText(position, now: now) : nil
        let parts = [roads, place].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
