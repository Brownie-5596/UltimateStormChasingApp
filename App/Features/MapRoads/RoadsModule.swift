import SwiftUI
import Combine
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore

/// Spec 03: the roads map layers, the roads driving alerts, your road fixes, roads you've driven and surface
/// detection. Registered in `App/Modules/AppModules.swift`.
struct RoadsModule: AppModule {
    var manifest: ModuleManifest { RoadsInfo.manifest }

    func settingsView(_ id: String) -> AnyView? {
        id == RoadsInfo.settingsPage ? AnyView(RoadsSettingsView()) : nil
    }

    func runJob(_ id: String, services: ChaseServices) async {
        if id == RoadsInfo.drivenJob { await RoadsCenter.shared.updateDriven() }
    }

    func start(services: ChaseServices) {
        RoadsCenter.shared.start(services: services)
    }
}

/// Holds the roads module's stores and keeps the map layers fed.
@MainActor
final class RoadsCenter: ObservableObject {
    static let shared = RoadsCenter()

    let ahead = RoadsAheadStore.shared
    let corrections = RoadCorrectionStore(url: RoadCorrectionStore.defaultURL())
    let driven = DrivenRoadsStore(url: DrivenRoadsStore.defaultURL())

    struct LoadedState: Hashable {
        var state: String
        var version: String
    }

    /// States whose driving-alert files are loaded, with their data date.
    @Published private(set) var loadedStates: [LoadedState] = []
    /// Files that couldn't be read.
    @Published private(set) var loadProblems: [String: String] = [:]
    /// Bumped when corrections change (views refresh).
    @Published private(set) var correctionsRevision = 0
    @Published private(set) var drivenMiles: Double = 0

    private var services: ChaseServices?
    private var cancellables = Set<AnyCancellable>()
    private var surfaceLayer: RoadSurfaceLayer?
    private var lastSettings: RoadsSettings?

    func start(services: ChaseServices) {
        guard self.services == nil else { return }
        self.services = services
        let corrections = self.corrections
        let surface = RoadSurfaceLayer(store: ahead, overrides: { corrections.overrides() })
        surfaceLayer = surface
        let layers: [any MapLayerModule] = [
            surface, RoadIntersectionsLayer(store: ahead), RailroadsLayer(store: ahead), RiversLayer(), BridgesLayer(),
            SpeedLimitsLayer(), DrivenRoadsLayer(), RoadCorrectionsLayer(store: ahead, marks: { corrections.aheadItems() }),
        ]
        for layer in layers { MapLayerCenter.shared.register(layer) }
        LayerDownloadCenter.shared.register(RoadsInfo.package)
        MapLayerCenter.shared.registerRoute(prefix: RoadsInfo.moduleID) { id in
            if let request = RoadFixRequest(routeID: id) {
                return AnyView(RoadFixView(request: request))
            }
            return AnyView(ContentUnavailableView("Not available", systemImage: "questionmark.circle"))
        }

        services.$offlineRevision
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reloadAheadFiles() }
            .store(in: &cancellables)
        services.$chase
            .map { $0.module(RoadsSettings.self) }
            .removeDuplicates()
            .sink { [weak self] s in self?.settingsChanged(s) }
            .store(in: &cancellables)

        reloadAheadFiles()
        pushCorrections()
        pushDriven()
        Task { await updateDriven() }
    }

    private func settingsChanged(_ s: RoadsSettings) {
        let old = lastSettings
        lastSettings = s
        ahead.settings = s
        if old?.drivenDays != s.drivenDays { pushDriven() }
        SurfaceSensorService.shared.apply(s)
    }

    // MARK: Driving-alert files

    /// Reads every downloaded `roads-<st>-ahead.json` (off the main thread).
    func reloadAheadFiles() { FileRereads.shared.request(RoadsInfo.moduleID) { [weak self] in await self?.readAheadFiles() } }

    private func readAheadFiles() async {
        guard let services else { return }
        let items = services.offline.items(module: RoadsInfo.moduleID)
        let urls = items.filter { RoadsAheadStore.isAheadFile($0.name) }.map(\.url)
        let surfaceURLs = items.filter { RoadsAheadStore.isSurfaceFile($0.name) }.map(\.url)
        let store = ahead
        let (states, problems) = await Task.detached(priority: .utility) { () -> ([(String, String)], [String: String]) in
            var problems = store.load(urls)
            problems.merge(store.loadSurfaces(surfaceURLs)) { a, _ in a }
            return (store.states.map { ($0, store.index($0)?.dataVersion ?? "") }, problems)
        }.value
        loadedStates = states.map { LoadedState(state: $0.0, version: $0.1) }
        loadProblems = problems
    }

    // MARK: Corrections

    func addCorrection(_ c: RoadCorrection) {
        if c.kind == .open {
            // "Open again" replaces your closed / impassable marks on the same road piece.
            corrections.removeAll { old in
                (old.kind == .closed || old.kind == .wet) && Self.samePiece(old, c)
            }
        }
        if c.kind.roadClass != nil {
            // One surface fix per road piece.
            corrections.removeAll { old in old.id != c.id && old.kind.roadClass != nil && Self.samePiece(old, c) }
        }
        corrections.add(c)
        correctionsChanged()
    }

    func removeCorrection(_ id: String) {
        corrections.remove(id)
        correctionsChanged()
    }

    func acceptSuggestion(_ id: String, as kind: RoadCorrection.Kind? = nil) {
        corrections.accept(id, as: kind)
        correctionsChanged()
    }

    /// A stretch the iPad felt: compared with the unpaved-roads lookup, and kept as a suggestion if it differs.
    func felt(_ stretch: SurfaceStretcher.Stretch) {
        guard let idx = ahead.surfaceIndex(at: stretch.middle),
              let c = SurfaceSuggester.suggestion(for: stretch, state: idx.state, mapClass: { idx.nearest($0)?.cls })
        else { return }
        // Not again where you already have a fix or a suggestion.
        guard !corrections.all.contains(where: { Geo.distanceMiles($0.point, c.point) < 0.3 }) else { return }
        corrections.add(c)
        correctionsChanged()
    }

    func clearSuggestions() {
        corrections.removeAll { $0.isSuggestion }
        correctionsChanged()
    }

    static func samePiece(_ a: RoadCorrection, _ b: RoadCorrection) -> Bool {
        if let ea = a.edgeID, let eb = b.edgeID, let wa = a.wayID, let wb = b.wayID { return ea == eb && wa == wb && a.state == b.state }
        return Geo.distanceMiles(a.point, b.point) < 0.05
    }

    private func correctionsChanged() {
        correctionsRevision += 1
        pushCorrections()
        // The surface layer recolors fixed roads through its style, so it has to be rebuilt.
        if let surfaceLayer { MapLayerCenter.shared.register(surfaceLayer) }
    }

    private func pushCorrections() {
        MapLayerCenter.shared.setGeoJSON(corrections.geoJSON(), source: RoadCorrectionsLayer.source)
    }

    // MARK: Roads I've driven

    func updateDriven() async {
        guard let services else { return }
        let track = services.track
        let store = driven
        let changed = await Task.detached(priority: .utility) {
            store.update(trackDays: track.days()) { day in
                guard let r = DrivenRoads.dayRange(day) else { return [] }
                return track.points(from: r.start, to: r.end)
            }
        }.value
        if changed || drivenMiles == 0 { pushDriven() }
    }

    func clearDriven() {
        driven.clear()
        pushDriven()
    }

    private func pushDriven() {
        let days = services?.chase.module(RoadsSettings.self).drivenDays ?? 3650
        MapLayerCenter.shared.setGeoJSON(driven.geoJSON(maxDays: days), source: DrivenRoadsLayer.source)
        drivenMiles = driven.totalMiles
    }
}
