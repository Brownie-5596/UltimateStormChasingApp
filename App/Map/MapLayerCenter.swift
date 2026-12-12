import SwiftUI
import Combine
import ChaseKit
import StormRadioCore
import MapCore

/// The app half of the map layer system (spec 01). See docs/ARCHITECTURE.md, "Map layers".
///
/// A module that draws on the map:
/// 1. declares its layers (`MapLayerInfo`) in its manifest,
/// 2. registers a `MapLayerModule` for each from its `start(services:)`: `MapLayerCenter.shared.register(MyLayer())`,
/// 3. pushes live data for its `MapSource.liveGeoJSON` sources whenever it changes:
///    `MapLayerCenter.shared.setGeoJSON(builder, source: "roads.closures")`,
/// 4. optionally adds a route for its card buttons: `registerRoute(prefix: "roads") { id in AnyView(...) }`.
@MainActor
final class MapLayerCenter: ObservableObject {
    static let shared = MapLayerCenter()

    /// Drawing modules, in registration order.
    @Published private(set) var layers: [any MapLayerModule] = []
    /// Bumped when layers are registered (the map rebuilds its style).
    @Published private(set) var revision = 0
    /// Problems found the last time the map built its style (bad ids, missing sources). Shown in Settings › Map.
    @Published var styleProblems: [String] = []

    /// The latest GeoJSON of each live source.
    private(set) var liveData: [String: Data] = [:]
    /// Sends a source id when its data changed.
    let liveChanged = PassthroughSubject<String, Never>()

    private var routes: [String: (String) -> AnyView] = [:]

    func register(_ layer: any MapLayerModule) {
        if let i = layers.firstIndex(where: { $0.info.id == layer.info.id }) {
            layers[i] = layer
        } else {
            layers.append(layer)
        }
        revision += 1
    }

    func layer(_ id: String) -> (any MapLayerModule)? { layers.first { $0.info.id == id } }

    // MARK: Live data

    func setGeoJSON(_ builder: GeoJSONBuilder, source: String) { setGeoJSON(data: builder.data, source: source) }

    func setGeoJSON(_ value: JSONValue, source: String) { setGeoJSON(data: Data(value.compactJSON.utf8), source: source) }

    func setGeoJSON(data: Data, source: String) {
        guard liveData[source] != data else { return }
        liveData[source] = data
        liveChanged.send(source)
    }

    // MARK: Routes for card buttons

    /// Card actions `.route("<prefix>:<id>")` open the view this returns. The map engine handles "alert", "chaser" and
    /// "scanners" itself.
    func registerRoute(prefix: String, view: @escaping (String) -> AnyView) { routes[prefix] = view }

    func routeView(_ route: String) -> AnyView? {
        guard let colon = route.firstIndex(of: ":") else { return nil }
        return routes[String(route[..<colon])]?(String(route[route.index(after: colon)...]))
    }

    // MARK: Showing places on the Map

    /// A request to show some points on the Map (spec 20: Feed › Local › Map). Kept until the map applies it, so it
    /// works even when the Map tab hasn't been opened yet. Switching to the Map tab is the caller's job.
    struct FocusRequest: Equatable {
        var id = UUID()
        var points: [GeoPoint]
        /// Zoom for a single point.
        var singleZoom: Double
    }

    @Published var focusRequest: FocusRequest?

    func focus(_ points: [GeoPoint], singleZoom: Double = 11) {
        guard !points.isEmpty else { return }
        focusRequest = FocusRequest(points: points, singleZoom: singleZoom)
    }

    /// Turns a layer on for the current radio profile (the layer menu's switch).
    func show(layer id: String) {
        let services = ChaseServices.shared
        var s = services.chase.module(MapSettings.self)
        let profile = AppModel.shared.settings.activeProfileID
        guard let info = layers.first(where: { $0.info.id == id })?.info, !s.isVisible(info, profile: profile) else { return }
        s.setVisible(true, layer: id, profile: profile)
        services.chase.setModule(s)
    }

    // MARK: Presets

    /// Which presets each layer joins (from the drawing modules).
    var presetMembers: [String: Set<String>] {
        Dictionary(layers.map { ($0.info.id, $0.presets) }, uniquingKeysWith: { a, _ in a })
    }
}
