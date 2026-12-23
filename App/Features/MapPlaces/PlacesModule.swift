import SwiftUI
import Combine
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore
import ChaseLogCore
import PlacesCore

/// Spec 09: gas stations and the last-gas warning, hail cover, overpasses to check, pull-off spots, viewpoints and the
/// chaseability map. Registered in `App/Modules/AppModules.swift`.
struct PlacesModule: AppModule {
    var manifest: ModuleManifest { PlacesInfo.manifest }

    func sectionView(_ id: String) -> AnyView? { id == PlacesInfo.section ? AnyView(PlacesView()) : nil }

    func settingsView(_ id: String) -> AnyView? { id == PlacesInfo.settingsPage ? AnyView(PlacesSettingsView()) : nil }

    func runJob(_ id: String, services: ChaseServices) async {
        if id == PlacesInfo.refreshJob { PlacesCenter.shared.refresh() }
    }

    func start(services: ChaseServices) { PlacesCenter.shared.start(services: services) }
}

/// Holds the places data and keeps the map layers fed.
@MainActor
final class PlacesCenter: ObservableObject {
    static let shared = PlacesCenter()

    let store = PlacesStore.shared

    /// State → date of its data, for the downloaded files.
    @Published private(set) var versions: [String: String] = [:]
    @Published private(set) var loadProblems: [String: String] = [:]
    @Published private(set) var loaded = false
    /// Bumped when your marks or pull-offs change (views refresh).
    @Published private(set) var revision = 0
    /// The last save failed (disk full?).
    @Published var saveFailed = false

    private var services: ChaseServices?
    private var cancellables = Set<AnyCancellable>()
    private var last: PlacesSettings?
    private var driven: Set<Int> = []
    private var signal: [Int: Int] = [:]
    private var hexagonsCheckedAt = Date.distantPast

    func start(services: ChaseServices) {
        guard self.services == nil else { return }
        self.services = services
        store.settings = services.chase.module(PlacesSettings.self)
        let track = services.track, store = self.store
        let layers: [any MapLayerModule] = [
            GasLayer(store: store, milesSinceFill: { Self.milesSinceFill(store: store, track: track) }),
            HailCoverLayer(store: store), OverpassesLayer(), PullOffsLayer(store: store), ViewpointsLayer(store: store),
            ChaseabilityLayer(score: ChaseScore(settings: store.settings)),
        ]
        for l in layers { MapLayerCenter.shared.register(l) }
        LayerDownloadCenter.shared.register(PlacesInfo.package)
        MapLayerCenter.shared.registerRoute(prefix: PlacesInfo.moduleID) { id in
            AnyView(PlacesRouteView(route: PlacesRoute(routeID: id))
                .environmentObject(AppModel.shared)
                .environmentObject(ChaseServices.shared))
        }
        services.$offlineRevision
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &cancellables)
        services.$chase
            .map { $0.module(PlacesSettings.self) }
            .removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] s in self?.settingsChanged(s) }
            .store(in: &cancellables)
        reload()
        refresh()
        clearUnusedPhotos()
    }

    /// Photos added to a pull-off spot that was never saved. Done at the next start, a day later, so nothing being
    /// edited loses its photos.
    private func clearUnusedPhotos() {
        let mine = store.mine
        Task.detached(priority: .utility) {
            guard let dir = MyPlacesStore.defaultFolder()?.appendingPathComponent("photos"),
                  let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            let unused = Set(mine.unusedPhotos(of: files.map(\.lastPathComponent)))
            for u in files where unused.contains(u.lastPathComponent) {
                guard let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      Date().timeIntervalSince(d) > 86400 else { continue }
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    /// Reads the downloaded files off the main thread, when it's this module's turn.
    func reload() { FileRereads.shared.request(PlacesInfo.moduleID) { [weak self] in await self?.readFiles() } }

    private func readFiles() async {
        guard let services else { return }
        let urls = services.offline.items(module: PlacesInfo.moduleID).map(\.url)
        let store = self.store
        let problems = await Task.detached(priority: .utility) { store.load(urls) }.value
        versions = store.versions
        loadProblems = problems
        loaded = true
        push()
    }

    private func settingsChanged(_ s: PlacesSettings) {
        let old = last
        last = s
        store.settings = s
        push()
        if old?.viewDirection != s.viewDirection || old?.viewMinMiles != s.viewMinMiles {
            MapLayerCenter.shared.register(ViewpointsLayer(store: store))
        }
        if old?.weights != s.weights { registerChaseability() }
    }

    /// Open and closed change with the clock; new roads driven and signal checks show up about once an hour.
    func refresh() {
        push()
        guard Date().timeIntervalSince(hexagonsCheckedAt) > 3600 else { return }
        hexagonsCheckedAt = Date()
        let roads = RoadsCenter.shared.driven, log = ChaseLog.shared.store
        Task.detached(priority: .utility) {
            let driven = Self.hexagons(roads.geoJSON())
            var checks: [Int: (worked: Int, all: Int)] = [:]
            for s in log.signal(from: Date(timeIntervalSince1970: 0), to: Date()) {
                guard let p = s.point else { continue }
                let c = HexGrid.cell(p)
                checks[c, default: (0, 0)].all += 1
                if s.dataWorked { checks[c, default: (0, 0)].worked += 1 }
            }
            // One or two checks say little about a hexagon.
            let signal = checks.filter { $0.value.all >= 3 }.mapValues { Int((Double($0.worked) / Double($0.all) * 100).rounded()) }
            await MainActor.run { PlacesCenter.shared.setHexagons(driven: driven, signal: signal) }
        }
    }

    private func setHexagons(driven: Set<Int>, signal: [Int: Int]) {
        guard driven != self.driven || signal != self.signal else { return }
        self.driven = driven
        self.signal = signal
        registerChaseability()
    }

    private func registerChaseability() {
        MapLayerCenter.shared.register(ChaseabilityLayer(score: ChaseScore(settings: store.settings, driven: driven, signal: signal)))
    }

    nonisolated private static func hexagons(_ lines: GeoJSONBuilder) -> Set<Int> {
        lines.features.reduce(into: Set<Int>()) { out, f in
            let pts = (f["geometry"]?["coordinates"]?.arrayValue ?? []).compactMap { c -> GeoPoint? in
                guard let a = c.arrayValue, a.count >= 2, let lon = a[0].doubleValue, let lat = a[1].doubleValue else { return nil }
                return GeoPoint(lat: lat, lon: lon)
            }
            out.formUnion(HexGrid.cells(along: pts))
        }
    }

    /// Miles driven since "I just filled up", from the GPS track. Nil when you haven't tapped it lately.
    nonisolated static func milesSinceFill(store: PlacesStore, track: TrackStore) -> Double? {
        guard let t = store.mine.contents.filledUp, Date().timeIntervalSince(t) < LastGas.fillUpLasts else { return nil }
        return LastGas.milesDriven(track.points(from: t, to: Date()).map(\.point))
    }

    /// Sends the live layers' data to the map (built off the main thread).
    func push() {
        let store = self.store
        Task.detached(priority: .utility) {
            let gas = GasLayer.geoJSON(store).data, cover = HailCoverLayer.geoJSON(store).data, stops = PullOffsLayer.geoJSON(store).data
            await MainActor.run {
                MapLayerCenter.shared.setGeoJSON(data: gas, source: PlacesInfo.gas)
                MapLayerCenter.shared.setGeoJSON(data: cover, source: PlacesInfo.shelter)
                MapLayerCenter.shared.setGeoJSON(data: stops, source: PlacesInfo.pullOffs)
            }
        }
    }

    // MARK: Your marks and spots

    func change(_ body: (inout MyPlacesStore.Contents) -> Void) {
        saveFailed = !store.mine.change(body)
        revision += 1
        push()
    }

    func delete(_ p: PullOff) {
        change { c in c.pullOffs.removeAll { $0.id == p.id } }
        for f in p.photos { if let u = Self.photoURL(f) { try? FileManager.default.removeItem(at: u) } }
    }

    static func photoURL(_ name: String) -> URL? { MyPlacesStore.defaultFolder()?.appendingPathComponent("photos").appendingPathComponent(name) }

    /// Saves a photo, made smaller (at most 2000 pixels), and returns its file name.
    static func savePhoto(_ data: Data) -> String? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let k = min(1, 2000 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * k, height: image.size.height * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Redrawing also leaves out the photo's own location and camera details.
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        let name = "\(UUID().uuidString).jpg"
        guard let jpg = small.jpegData(compressionQuality: 0.8), let url = photoURL(name), (try? jpg.write(to: url, options: .atomic)) != nil else { return nil }
        return name
    }

    /// Switches to the Map with a layer on, zoomed to a place.
    func showOnMap(_ p: GeoPoint, layer: String) {
        MapLayerCenter.shared.show(layer: layer)
        MapLayerCenter.shared.focus([p], singleZoom: 14)
        AppModel.shared.selectedTab = .map
    }
}

/// The screens the map cards' buttons open.
struct PlacesRouteView: View {
    let route: PlacesRoute?

    var body: some View {
        switch route {
        case .station(let id):
            if let p = PlacesStore.shared.item(id) { StationMarkView(station: p) } else { missing }
        case .pullOff(let id):
            if let p = PlacesStore.shared.mine.contents.pullOffs.first(where: { $0.id == id }) { PullOffEditView(spot: p, isNew: false) } else { missing }
        case .newPullOff(let p, let name):
            PullOffEditView(spot: PullOff(point: p, name: name), isNew: true)
        case .whoToCall:
            WhoToCallView()
        case nil:
            missing
        }
    }

    private var missing: some View { ContentUnavailableView("Not available", systemImage: "questionmark.circle") }
}
