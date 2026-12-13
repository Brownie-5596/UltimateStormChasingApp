import SwiftUI
import Combine
import ChaseKit
import StormRadioCore
import MapCore
import MapLibre

/// Spec 01, the map engine, as an app module: the old map's overlays as layers, the county-lines sample layer, the
/// download test layer, Settings › Map and the twice-a-day map-file update check.
struct MapEngineModule: AppModule {
    var manifest: ModuleManifest { MapEngineInfo.manifest }

    func settingsView(_ id: String) -> AnyView? {
        id == MapEngineInfo.settingsPage ? AnyView(MapSettingsView()) : nil
    }

    func runJob(_ id: String, services: ChaseServices) async {
        if id == MapEngineInfo.updateJob { await LayerDownloadCenter.shared.checkForUpdates() }
    }

    func start(services: ChaseServices) {
        let center = MapLayerCenter.shared
        // NWS alerts (every type) are registered by MapAlertsCenter.
        let layers: [any MapLayerModule] = [MDLayer(), ReportsLayer(), ChasersLayer(), AreaLayer(),
                                            CountyLinesLayer(), BorderLayer(.states), BorderLayer(.country), BorderLayer(.cwa),
                                            DownloadTestLayer()]
        for layer in layers { center.register(layer) }
        // Read the bundled county shapes once, off the main thread (taps and driving alerts use them).
        DispatchQueue.global(qos: .utility).async { _ = CountyIndex.shared.counties }
        // Keep more of what was looked at for offline use (MapLibre's default is 50 MB).
        MLNOfflineStorage.shared.setMaximumAmbientCacheSize(400 * 1024 * 1024) { _ in }
        MapBuiltInFeeder.shared.start()
        MapAlertsCenter.shared.start()
        ImageryPackCenter.shared.start()
        DrivingAlertMonitor.shared.start()
    }
}

/// Feeds the built-in weather layers from the radio's data.
@MainActor
final class MapBuiltInFeeder {
    static let shared = MapBuiltInFeeder()
    private var cancellables = Set<AnyCancellable>()

    func start() {
        guard cancellables.isEmpty else { return }
        let model = AppModel.shared
        let services = ChaseServices.shared
        let data: [AnyPublisher<Void, Never>] = [
            model.$activeAlerts.map { _ in () }.eraseToAnyPublisher(),
            model.$reports.map { _ in () }.eraseToAnyPublisher(),
            model.$mds.map { _ in () }.eraseToAnyPublisher(),
            model.$settings.map { _ in () }.eraseToAnyPublisher(),
            services.$chase.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(data)
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refreshWeather() }
            .store(in: &cancellables)
        // Things that depend on where you are.
        let nearby: [AnyPublisher<Void, Never>] = [
            model.$chaserStates.map { _ in () }.eraseToAnyPublisher(),
            model.$spotters.map { _ in () }.eraseToAnyPublisher(),
            model.$settings.map { _ in () }.eraseToAnyPublisher(),
            model.location.$location.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(nearby)
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refreshNearby() }
            .store(in: &cancellables)
        // Mesoscale discussions age off the map after 4 hours.
        Timer.publish(every: 120, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refreshWeather() }
            .store(in: &cancellables)
        refreshWeather()
        refreshNearby()
    }

    func refreshWeather() {
        let model = AppModel.shared
        let center = MapLayerCenter.shared
        center.setGeoJSON(MDLayer.geoJSON(model.mds), source: MDLayer.source)
        center.setGeoJSON(ReportsLayer.geoJSON(model.reports), source: ReportsLayer.source)
    }

    func refreshNearby() {
        let model = AppModel.shared
        let center = MapLayerCenter.shared
        let ref = model.currentReferencePoint
        MapYou.shared.point = model.youPoint
        center.setGeoJSON(ChasersLayer.geoJSON(followed: model.chaserStates, spotters: model.spotters, reference: model.youPoint ?? ref,
                                               settings: model.settings.general.chasers),
                          source: ChasersLayer.source)
        center.setGeoJSON(AreaLayer.geoJSON(location: model.profile.location, reference: ref), source: AreaLayer.source)
    }
}
