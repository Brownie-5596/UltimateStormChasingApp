import SwiftUI
import Combine
import CoreLocation
import ChaseKit
import StormRadioCore
import MapCore
import HazardsCore

/// Spec 08: road hazards on the map. Winter half: 511 closures, "no travel advised", road conditions, crashes and
/// stuck drivers, and "road closed ahead". Registered in `App/Modules/AppModules.swift`.
struct MapHazardsModule: AppModule {
    var manifest: ModuleManifest { HazardsInfo.manifest }

    func settingsView(_ id: String) -> AnyView? {
        id == HazardsInfo.settingsPage ? AnyView(HazardsSettingsView()) : nil
    }

    func runJob(_ id: String, services: ChaseServices) async {
        if id == HazardsInfo.roadsJob { HazardsCenter.shared.checkRoads() }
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
    private let loader = StateLoader(http: HazardFetcher())
    private var services: ChaseServices?
    private var cancellables = Set<AnyCancellable>()
    private var lastMoving = Date.distantPast
    private var pushTask: Task<Void, Never>?
    private var loaded = false

    func start(services: ChaseServices) {
        guard self.services == nil else { return }
        self.services = services
        let layers: [any MapLayerModule] = [ConditionsLayer(), ClosuresLayer(), IncidentsLayer(HazardsInfo.incidents), IncidentsLayer(HazardsInfo.stuck)]
        for l in layers { MapLayerCenter.shared.register(l) }

        services.$chase
            .map { $0.module(HazardsSettings.self) }
            .removeDuplicates()
            .sink { [weak self] s in
                self?.store.settings = s
                self?.push()
            }
            .store(in: &cancellables)
        AppModel.shared.location.$location
            .compactMap { $0 }
            .sink { [weak self] loc in if loc.speed >= 2.5 { self?.lastMoving = Date() } }
            .store(in: &cancellables)
        // Opening the Map checks right away if it's due.
        AppModel.shared.$selectedTab
            .removeDuplicates()
            .filter { $0 == .map }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.checkRoads() }
            .store(in: &cancellables)
        loadSaved()
    }

    // MARK: Which states, how often

    /// The states within about two hours' drive, or all six.
    var wantedStates: [HazardState] {
        let s = store.settings
        let all: [HazardState]
        if s.allStates { all = HazardState.allCases }
        else if let you = AppModel.shared.youPoint { all = HazardState.near(you, miles: 120) }
        else { all = HazardState.allCases }
        return all.filter { !s.statesOff.contains($0) }
    }

    private var driving: Bool { Date().timeIntervalSince(lastMoving) < 300 }

    func checkRoads(force: Bool = false) {
        guard loaded else { return }
        let model = AppModel.shared, now = Date()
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
            await MainActor.run {
                HazardsCenter.shared.loaded = true
                HazardsCenter.shared.revision += 1
                HazardsCenter.shared.checkRoads()
            }
        }
    }

    // MARK: Map

    /// Redraws the layers (built off the main thread; the map ignores data that didn't change).
    private func push() {
        pushTask?.cancel()
        let store = self.store
        pushTask = Task.detached(priority: .utility) {
            let now = Date()
            let shown = store.shown(now: now)
            let normal = store.settings.showNormal
            let data = [(ClosuresLayer.source, RoadGeoJSON.closures(shown, now: now)),
                        (ConditionsLayer.source, RoadGeoJSON.conditions(shown, now: now, showNormal: normal)),
                        ("\(HazardsInfo.incidents).live", RoadGeoJSON.incidents(shown, now: now)),
                        ("\(HazardsInfo.stuck).live", RoadGeoJSON.stuck(shown, now: now))]
            guard !Task.isCancelled else { return }
            await MainActor.run { for (source, d) in data { MapLayerCenter.shared.setGeoJSON(data: d, source: source) } }
        }
    }

    /// The banner on the map: only while the closures layer is on and a state near you couldn't be checked.
    func mapBanner(now: Date) -> String? {
        guard let services, services.chase.module(MapSettings.self).isVisible(HazardsInfo.layer(HazardsInfo.closures), profile: AppModel.shared.settings.activeProfileID)
        else { return nil }
        return store.problemText(states: wantedStates, now: now)
    }
}
