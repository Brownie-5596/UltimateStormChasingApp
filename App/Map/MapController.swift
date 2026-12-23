import SwiftUI
import UIKit
import Combine
import CoreLocation
import MapLibre
import ChaseKit
import StormRadioCore
import MapCore

/// What a tap on the map found.
struct MapTapResult: Identifiable {
    let id = UUID()
    var point: GeoPoint
    /// Alerts the radio is tracking that cover the tap (shown with the radio's details).
    var alerts: [ActiveAlertInfo]
    /// Other NWS alerts on the map that cover the tap.
    var mapAlerts: [WeatherAlert] = []
    /// Cards from the layers under the finger.
    var cards: [MapDetailCard]
    /// The county for "tap for scanners".
    var county: County?

    var isEmpty: Bool { alerts.isEmpty && mapAlerts.isEmpty && cards.isEmpty && county == nil }
    var hasAlerts: Bool { !alerts.isEmpty || !mapAlerts.isEmpty }
}

/// Drives the MapLibre map view: builds the style from Map settings and the registered layers, feeds live data in,
/// shows and hides layers, follows the user and answers taps.
@MainActor
final class MapController: NSObject, ObservableObject {
    @Published private(set) var followMode: MapFollowMode = .follow
    /// Map rotation in degrees (0 = north up).
    @Published private(set) var direction: Double = 0
    @Published private(set) var zoomLevel: Double = 5
    /// Problems found while building the style (shown in Settings › Map).
    @Published private(set) var styleProblems: [String] = []
    @Published private(set) var loadError: String?
    @Published var tapResult: MapTapResult?
    /// A followed chaser that was tapped (opens their page).
    @Published var chaserSheet: String?
    /// "Tornado Warning: 8 miles northwest of you…" after the storm button.
    @Published var relativeText: String?
    /// The sharper NAIP photos are loading (shown as a small note).
    @Published private(set) var loadingSharper = false
    private var sharperTask: Task<Void, Never>?

    private(set) weak var mapView: MLNMapView?
    private var composed: ComposedStyle?
    private var structureKey: StyleKey?
    private var appliedVisibility: [String: Bool] = [:]
    private var appliedOpacity: Double = -1
    /// The border and alert look the map shows (changes are applied to the drawn layers live, without a reload).
    private var appliedLook: LookKey?
    private var images: [String: MapImage] = [:]
    /// Icons drawn for the current style, for MapLibre's "missing image" callback (only touched on the main thread).
    nonisolated(unsafe) private var renderedImages: [String: UIImage] = [:]
    private var styleReady = false
    private var cancellables = Set<AnyCancellable>()
    private var relativeTask: Task<Void, Never>?

    private var services: ChaseServices { ChaseServices.shared }
    private var model: AppModel { AppModel.shared }
    private var center: MapLayerCenter { MapLayerCenter.shared }
    var settings: MapSettings { services.chase.module(MapSettings.self) }
    private var profileID: String { model.settings.activeProfileID }

    /// Everything that needs a new style when it changes (layer visibility and imagery opacity change live).
    private struct StyleKey: Equatable {
        var options: MapStyleOptions
        var revision: Int
        var glance: Bool
        var files: [String: [OfflineLayerFile]]
    }

    /// Settings that change only how layers look (paint and zoom range), applied live.
    private struct LookKey: Equatable {
        var borders: BorderSettings
        var alertLook: MapAlertLook
    }

    static let emptyCollection = Data(#"{"type":"FeatureCollection","features":[]}"#.utf8)

    /// A tiny empty style the map starts with (so it never loads a demo style from the internet).
    static let blankStyleURL: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ultimate-chase-blank-style.json")
        try? Data(##"{"version":8,"sources":{},"layers":[{"id":"bg","type":"background","paint":{"background-color":"#1C1C1E"}}]}"##.utf8)
            .write(to: url, options: .atomic)
        return url
    }()

    // MARK: Map view

    func makeMapView() -> MLNMapView {
        let v = MLNMapView(frame: .zero, styleURL: Self.blankStyleURL)
        v.delegate = self
        v.logoView.isHidden = true
        v.showsScale = true
        v.scaleBarPosition = .bottomLeft
        v.compassViewPosition = .topLeft
        v.attributionButtonPosition = .bottomRight
        v.maximumZoomLevel = 19
        v.shouldRequestAuthorizationToUseLocationServices = false
        v.showsUserLocation = true
        v.showsUserHeadingIndicator = true
        v.prefetchesTiles = !model.savingData
        if let ref = model.youPoint {
            v.setCenter(ref.coordinate, zoomLevel: 8, animated: false)
        } else {
            // The middle of the chase states until we know where you are.
            v.setCenter(CLLocationCoordinate2D(latitude: 44.0, longitude: -97.5), zoomLevel: 5, animated: false)
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        for r in v.gestureRecognizers ?? [] {
            if let t = r as? UITapGestureRecognizer, t.numberOfTapsRequired == 2 { tap.require(toFail: t) }
        }
        v.addGestureRecognizer(tap)

        mapView = v
        followMode = settings.followMode
        // Opened to show something (Feed › Local › Map): don't jump to your position.
        if center.focusRequest != nil { followMode = .off }
        subscribe()
        rebuildStyle(force: true)
        applyFollow()
        if let r = center.focusRequest { applyFocus(r) }
        return v
    }

    private func subscribe() {
        guard cancellables.isEmpty else { return }
        services.$chase
            .map { $0.module(MapSettings.self) }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildStyle() }
            .store(in: &cancellables)
        services.$chase
            .map(\.display.glanceMode)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildStyle() }
            .store(in: &cancellables)
        services.$offlineRevision
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildStyle() }
            .store(in: &cancellables)
        center.$revision
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildStyle() }
            .store(in: &cancellables)
        model.$settings
            .map(\.activeProfileID)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildStyle() }
            .store(in: &cancellables)
        center.liveChanged
            .sink { [weak self] id in self?.push(id) }
            .store(in: &cancellables)
        center.$focusRequest
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] r in self?.applyFocus(r) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: MapKeys.changed)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildStyle() }
            .store(in: &cancellables)
        model.network.$expensive
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.mapView?.prefetchesTiles = !(self?.model.savingData ?? false) }
            .store(in: &cancellables)
    }

    // MARK: Style

    /// Visible or not, for every registered layer in the current profile.
    func currentVisibility() -> [String: Bool] {
        let s = settings
        let p = profileID
        var out: [String: Bool] = [:]
        for l in center.layers { out[l.info.id] = s.isVisible(l.info, profile: p) }
        return out
    }

    /// Rebuilds the style when something structural changed; otherwise just updates visibility and opacity.
    func rebuildStyle(force: Bool = false) {
        guard let v = mapView else { return }
        let s = settings
        let imagery = ImageryCatalog.resolve(id: s.imageryID, hasKey: { MapKeys.has($0) })
        let key = imagery.keyAccount.flatMap { MapKeys.key($0) }
        let files = MapOfflineFiles.all(services.offline)
        let c = v.centerCoordinate
        let basemap = BaseMap.pickFile(files[LayerPackage.basemap.id] ?? [], center: (c.latitude, c.longitude))
        let options = MapStyleOptions(
            baseMode: s.baseMode, baseStyle: s.baseStyle, night: s.night, imagery: imagery, imageryKey: key,
            imageryOpacity: s.imageryOpacity, sharperImagery: s.sharperImagery && !model.savingData,
            hillshade: s.hillshade ? HillshadeSource.source(id: s.hillshadeSource) : nil,
            terrainFiles: files[LayerPackage.terrain.id] ?? [], basemapFile: basemap)
        let glance = services.chase.display.glanceMode
        var keyOptions = options
        keyOptions.imageryOpacity = 1
        let newKey = StyleKey(options: keyOptions, revision: center.revision, glance: glance, files: files)
        let visibility = currentVisibility()
        let look = LookKey(borders: s.borders, alertLook: s.alertLook)
        let env = MapEnvironment(overImagery: s.baseMode.showsImagery, night: s.night, glance: glance, files: files,
                                 darkMap: options.resolvedStyle.isDark, borders: s.borders, alertLook: s.alertLook)
        let layers = center.layers.map { ComposerLayer($0, visible: visibility[$0.info.id] ?? false) }

        if !force, newKey == structureKey, let old = composed {
            if look == appliedLook {
                if styleReady {
                    applyVisibility(visibility)
                    applyOpacity(s.imageryOpacity)
                }
                return
            }
            // Only the look changed (a slider in Layers › Borders): restyle the drawn layers in place.
            if styleReady {
                let result = MapStyleComposer.compose(options: options, layers: layers, env: env)
                if applyLook(from: old, to: result) {
                    composed = result
                    appliedLook = look
                    applyVisibility(visibility)
                    applyOpacity(s.imageryOpacity)
                    return
                }
            }
        }
        structureKey = newKey
        appliedLook = look
        let result = MapStyleComposer.compose(options: options, layers: layers, env: env)
        composed = result
        styleProblems = result.problems
        center.styleProblems = result.problems
        images = Dictionary(result.images.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let scale = glance ? 1.3 : 1
        renderedImages = images.mapValues { MapImageRenderer.image($0, scale: scale) }
        appliedVisibility = visibility
        appliedOpacity = s.imageryOpacity
        styleReady = false
        v.styleJSON = result.json
    }

    private func applyVisibility(_ visibility: [String: Bool]) {
        guard let style = mapView?.style, let composed else { return }
        for (id, on) in visibility where appliedVisibility[id] != on {
            for layerID in composed.styleLayers[id] ?? [] {
                style.layer(withIdentifier: layerID)?.isVisible = on
            }
            // The base map's own lines this layer replaces (its dotted state lines) show only while it's off.
            for baseID in composed.baseHiddenBy[id] ?? [] {
                style.layer(withIdentifier: baseID)?.isVisible = !on
            }
        }
        appliedVisibility = visibility
    }

    /// Restyles the drawn layers from `old` to `new` without reloading the map, when only paint properties and zoom
    /// ranges differ. False (nothing usable done; the caller reloads the whole style) for anything else.
    private func applyLook(from old: ComposedStyle, to new: ComposedStyle) -> Bool {
        guard let style = mapView?.style, old.style["sources"] == new.style["sources"],
              let before = old.style["layers"]?.arrayValue, let after = new.style["layers"]?.arrayValue,
              before.count == after.count else { return false }
        func structure(_ l: JSONValue) -> JSONValue {
            var copy = l
            copy["paint"] = nil
            copy["minzoom"] = nil
            copy["maxzoom"] = nil
            var layout = l["layout"]?.objectValue ?? [:]
            layout["visibility"] = nil
            copy["layout"] = .object(layout)
            return copy
        }
        var changes: [(MLNStyleLayer, JSONValue, JSONValue)] = []
        for (a, b) in zip(before, after) where a != b {
            guard structure(a) == structure(b), let id = b["id"]?.stringValue,
                  let layer = style.layer(withIdentifier: id) else { return false }
            changes.append((layer, a, b))
        }
        // Check every property can be set before changing anything.
        for (layer, a, b) in changes {
            let keys = Set((a["paint"]?.objectValue ?? [:]).keys).union((b["paint"]?.objectValue ?? [:]).keys)
            for key in keys where a["paint"]?[key] != b["paint"]?[key] {
                guard MapPaint.canSet(key, on: layer) else { return false }
            }
        }
        for (layer, a, b) in changes {
            let keys = Set((a["paint"]?.objectValue ?? [:]).keys).union((b["paint"]?.objectValue ?? [:]).keys)
            for key in keys where a["paint"]?[key] != b["paint"]?[key] {
                MapPaint.set(key, b["paint"]?[key], on: layer)
            }
            if a["minzoom"] != b["minzoom"] { layer.minimumZoomLevel = Float(b["minzoom"]?.doubleValue ?? 0) }
            if a["maxzoom"] != b["maxzoom"] { layer.maximumZoomLevel = Float(b["maxzoom"]?.doubleValue ?? 24) }
        }
        return true
    }

    private func applyOpacity(_ opacity: Double) {
        guard let style = mapView?.style, let composed, opacity != appliedOpacity else { return }
        for id in composed.imageryLayers {
            (style.layer(withIdentifier: id) as? MLNRasterStyleLayer)?.rasterOpacity = NSExpression(forConstantValue: NSNumber(value: opacity))
        }
        appliedOpacity = opacity
    }

    /// Puts a live source's latest GeoJSON on the map.
    private func push(_ source: String) {
        guard styleReady, let style = mapView?.style,
              let src = style.source(withIdentifier: source) as? MLNShapeSource else { return }
        let data = center.liveData[source] ?? Self.emptyCollection
        src.shape = try? MLNShape(data: data, encoding: String.Encoding.utf8.rawValue)
    }

    fileprivate func styleDidLoad(_ style: MLNStyle) {
        loadError = nil
        for (name, image) in renderedImages {
            style.setImage(image, forName: name)
        }
        styleReady = true
        for id in composed?.liveSources ?? [] { push(id) }
        // Settings may have changed while the style was loading.
        appliedVisibility = [:]
        applyVisibility(currentVisibility())
        appliedOpacity = -1
        applyOpacity(settings.imageryOpacity)
    }

    // MARK: Camera

    /// Off → follow → heading up → off.
    func cycleFollow() { setFollow(followMode.next) }

    func setFollow(_ mode: MapFollowMode, save: Bool = true) {
        followMode = mode
        applyFollow()
        if save {
            var s = settings
            s.followMode = mode
            services.chase.setModule(s)
        }
    }

    private func applyFollow() {
        guard let v = mapView else { return }
        let m: MLNUserTrackingMode
        switch followMode {
        case .off: m = .none
        case .follow: m = .follow
        case .headingUp: m = .followWithHeading
        }
        if v.userTrackingMode != m { v.setUserTrackingMode(m, animated: true, completionHandler: nil) }
    }

    /// North up (leaves heading-up mode).
    func northUp() {
        if followMode == .headingUp { setFollow(.follow) }
        mapView?.resetNorth()
    }

    fileprivate func trackingChanged(_ mode: MLNUserTrackingMode) {
        switch mode {
        case .none: followMode = .off
        case .follow: followMode = .follow
        default: followMode = .headingUp
        }
    }

    // MARK: Sharper imagery

    /// The NAIP layer is asked for only once the map stops moving: hidden during a pinch or pan, so it doesn't
    /// request pictures for every zoom level passed on the way. The stretched zoom 16 tiles stay underneath.
    fileprivate func gestureStarted() {
        sharperTask?.cancel()
        guard let layer = mapView?.style?.layer(withIdentifier: MapStyleComposer.sharperImageryLayerID), layer.isVisible else { return }
        layer.isVisible = false
    }

    private func showSharperSoon() {
        sharperTask?.cancel()
        sharperTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self, let v = self.mapView,
                  let layer = v.style?.layer(withIdentifier: MapStyleComposer.sharperImageryLayerID) else { return }
            if !layer.isVisible {
                layer.isVisible = true
                if v.zoomLevel >= Double(layer.minimumZoomLevel) { self.loadingSharper = true }
            }
        }
    }

    fileprivate func becameIdle() {
        loadingSharper = false
    }

    fileprivate func regionChanged() {
        showSharperSoon()
        guard let v = mapView else { return }
        direction = v.direction
        zoomLevel = v.zoomLevel
        let b = v.visibleCoordinateBounds
        MapAlertsCenter.shared.setVisibleBox(south: b.sw.latitude, west: b.sw.longitude, north: b.ne.latitude, east: b.ne.longitude)
        MapReportsCenter.shared.viewMoved()
    }

    /// Shows the requested points (one: centered at its zoom; several: all on screen) and stops following you.
    private func applyFocus(_ r: MapLayerCenter.FocusRequest) {
        guard let v = mapView, let first = r.points.first else { return }
        center.focusRequest = nil
        if followMode != .off { setFollow(.off, save: false) }
        if r.points.count == 1 {
            v.setCenter(first.coordinate, zoomLevel: r.singleZoom, animated: true)
            return
        }
        var south = first.lat, north = first.lat, west = first.lon, east = first.lon
        for p in r.points {
            south = min(south, p.lat); north = max(north, p.lat)
            west = min(west, p.lon); east = max(east, p.lon)
        }
        // Not closer than a town's width when the points are close together.
        let padLat = max(0, 0.15 - (north - south)) / 2, padLon = max(0, 0.2 - (east - west)) / 2
        let bounds = MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: south - padLat, longitude: west - padLon),
                                         ne: CLLocationCoordinate2D(latitude: north + padLat, longitude: east + padLon))
        v.setVisibleCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: 90, left: 60, bottom: 90, right: 110), animated: true,
                                     completionHandler: nil)
    }

    /// The box on screen (for saving imagery of it).
    var visibleBox: (south: Double, west: Double, north: Double, east: Double)? {
        guard let b = mapView?.visibleCoordinateBounds else { return nil }
        return (b.sw.latitude, b.sw.longitude, b.ne.latitude, b.ne.longitude)
    }

    /// "Where am I relative to the storm": the alert that matters most, said in one line and fitted on screen with you.
    func showStormRelative() {
        let alerts = model.activeAlerts.map(MapAlert.init)
        relativeTask?.cancel()
        guard let target = StormRelative.target(alerts), let shape = target.shape else {
            relativeText = alerts.isEmpty ? "No active alerts near you." : "No alerts with a drawn area right now."
            hideRelativeSoon()
            return
        }
        relativeText = StormRelative.describe(target)
        hideRelativeSoon()
        var pts = shape.polygons.flatMap(\.outer)
        if let me = model.youPoint { pts.append(me) }
        guard let v = mapView, let first = pts.first else { return }
        var south = first.lat, north = first.lat, west = first.lon, east = first.lon
        for p in pts {
            south = min(south, p.lat); north = max(north, p.lat)
            west = min(west, p.lon); east = max(east, p.lon)
        }
        if followMode != .off { setFollow(.off, save: false) }
        let bounds = MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: south, longitude: west),
                                         ne: CLLocationCoordinate2D(latitude: north, longitude: east))
        v.setVisibleCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: 110, left: 60, bottom: 110, right: 110), animated: true,
                                     completionHandler: nil)
    }

    private func hideRelativeSoon() {
        relativeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            self?.relativeText = nil
        }
    }

    // MARK: Taps

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard g.state == .ended, let v = mapView else { return }
        let pt = g.location(in: v)
        let coord = v.convert(pt, toCoordinateFrom: v)
        let p = GeoPoint(lat: coord.latitude, lon: coord.longitude)
        let rect = CGRect(x: pt.x - 22, y: pt.y - 22, width: 44, height: 44)
        let visibility = currentVisibility()
        let s = settings

        var cards: [MapDetailCard] = []
        var followed: String?
        let alertLayerIDs = Set(NWSAlertCategory.allCases.map(\.layerID))
        for layer in center.layers where visibility[layer.info.id] == true && !alertLayerIDs.contains(layer.info.id) {
            for styleLayerID in composed?.styleLayers[layer.info.id] ?? [] {
                for f in v.visibleFeatures(in: rect, styleLayerIdentifiers: [styleLayerID]) {
                    let feature = MapFeature(properties: f.attributes.mapValues(Self.jsonValue),
                                             featureID: f.identifier.map { "\($0)" }, tap: p,
                                             location: GeoPoint(lat: f.coordinate.latitude, lon: f.coordinate.longitude),
                                             styleLayerID: styleLayerID)
                    if layer.info.id == MapEngineInfo.chasers, feature.string("kind") == "followed" {
                        followed = feature.string("chaserID")
                    }
                    guard var card = layer.card(for: feature), !cards.contains(where: { $0.id == card.id }) else { continue }
                    card.layerID = layer.info.id
                    cards.append(card)
                }
            }
            // Cards the layer finds from the tap point itself (the county you tapped inside).
            for var card in layer.cards(at: p, zoom: v.zoomLevel) where !cards.contains(where: { $0.id == card.id }) {
                card.layerID = layer.info.id
                cards.append(card)
            }
        }

        // Alerts under the finger on the switched-on alert layers; the radio's own details where it tracks them.
        let shown = Set(NWSAlertCategory.allCases.filter { visibility[$0.layerID] == true })
        var mapAlerts = MapAlertsCenter.shared.alerts(at: p, visible: shown)
        var alerts: [ActiveAlertInfo] = []
        for info in model.activeAlerts where shown.contains(NWSAlertCategory.of(event: info.alert.event)) {
            let covers = mapAlerts.contains { $0.eventKey == info.alert.eventKey }
                || (info.alert.geometry.map { Geo.contains($0, p) } ?? false)
            if covers { alerts.append(info) }
        }
        let radioKeys = Set(alerts.map(\.alert.eventKey))
        mapAlerts.removeAll { radioKeys.contains($0.eventKey) }

        // A followed chaser on their own opens their page, like the old map.
        if let followed, alerts.isEmpty, mapAlerts.isEmpty, cards.count == 1 {
            chaserSheet = followed
            return
        }

        var county: County?
        if s.tapForScanners {
            if let local = CountyIndex.shared.county(at: p), let c = CountyDirectory.county(fips: local.fips) {
                county = c
            } else {
                county = CountyDirectory.nearest(to: p)
            }
        }
        let result = MapTapResult(point: p, alerts: alerts, mapAlerts: mapAlerts, cards: MapTapOrder.sorted(cards), county: county)
        // A tap on empty map closes the card that's open.
        if tapResult != nil, !result.hasAlerts, result.cards.isEmpty {
            tapResult = nil
            return
        }
        guard !result.isEmpty else { return }
        tapResult = result
        // Outside the bundled county file, the closest county center can be wrong near a border: ask the NWS.
        if s.tapForScanners, CountyIndex.shared.county(at: p) == nil {
            let id = result.id
            Task { [weak self] in
                guard let exact = await AppModel.shared.county(at: p), self?.tapResult?.id == id else { return }
                self?.tapResult?.county = exact
            }
        }
    }

    /// MapLibre feature attributes → JSON values.
    nonisolated static func jsonValue(_ v: Any) -> JSONValue {
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            let d = n.doubleValue
            if d.rounded() == d, abs(d) < 9e15 { return .int(Int(d)) }
            return .number(d)
        }
        if let s = v as? String { return .string(s) }
        if let a = v as? [Any] { return .array(a.map { jsonValue($0) }) }
        if let o = v as? [String: Any] { return .object(o.mapValues { jsonValue($0) }) }
        return .null
    }
}

extension MapController: MLNMapViewDelegate {
    nonisolated func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        MainActor.assumeIsolated { self.styleDidLoad(style) }
    }

    nonisolated func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
        let text = error.localizedDescription
        MainActor.assumeIsolated { self.loadError = text }
    }

    nonisolated func mapView(_ mapView: MLNMapView, didFailToLoadImage imageName: String) -> UIImage? {
        renderedImages[imageName]
    }

    nonisolated func mapView(_ mapView: MLNMapView, didChange mode: MLNUserTrackingMode, animated: Bool) {
        MainActor.assumeIsolated { self.trackingChanged(mode) }
    }

    nonisolated func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
        MainActor.assumeIsolated { self.regionChanged() }
    }

    nonisolated func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
        // Only your fingers: following you while driving moves the map all the time.
        let gestures: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom]
        guard !reason.intersection(gestures).isEmpty else { return }
        MainActor.assumeIsolated { self.gestureStarted() }
    }

    nonisolated func mapViewDidBecomeIdle(_ mapView: MLNMapView) {
        MainActor.assumeIsolated { self.becameIdle() }
    }
}

/// Sets one paint property of a drawn layer from its style JSON value (live restyling, spec 23).
@MainActor
enum MapPaint {
    /// The layer's property name for a style-spec paint name ("line-width" → lineWidth).
    static func propertyName(_ key: String) -> String {
        switch key {
        case "line-dasharray": return "lineDashPattern"
        default:
            var out = ""
            for (i, part) in key.split(separator: "-").enumerated() {
                let word = String(part)
                out += i == 0 ? word : capitalizedFirst(word)
            }
            return out
        }
    }

    static func capitalizedFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        return String(first).uppercased() + String(s.dropFirst())
    }

    static func canSet(_ key: String, on layer: MLNStyleLayer) -> Bool {
        let name = propertyName(key)
        let setter = "set" + capitalizedFirst(name) + ":"
        return layer.responds(to: NSSelectorFromString(name)) && layer.responds(to: NSSelectorFromString(setter))
    }

    /// nil puts the property back to its default (a dashed line becomes solid).
    static func set(_ key: String, _ value: JSONValue?, on layer: MLNStyleLayer) {
        let name = propertyName(key)
        guard canSet(key, on: layer) else { return }
        guard let value else {
            layer.setValue(nil, forKey: name)
            return
        }
        layer.setValue(expression(key, value), forKey: name)
    }

    static func expression(_ key: String, _ value: JSONValue) -> NSExpression {
        switch value {
        case .string(let s) where key.hasSuffix("-color"):
            return NSExpression(forConstantValue: UIColor(mapHex: s))
        case .int(let i):
            return NSExpression(forConstantValue: NSNumber(value: i))
        case .number(let d):
            return NSExpression(forConstantValue: NSNumber(value: d))
        case .bool(let b):
            return NSExpression(forConstantValue: NSNumber(value: b))
        case .array(let a) where a.allSatisfy({ $0.doubleValue != nil && $0.stringValue == nil }):
            // A plain list of numbers (a dash pattern).
            return NSExpression(forConstantValue: a.compactMap { $0.doubleValue }.map { NSNumber(value: $0) })
        default:
            return NSExpression(mglJSONObject: foundation(value))
        }
    }

    static func foundation(_ v: JSONValue) -> Any {
        switch v {
        case .string(let s): return s
        case .int(let i): return NSNumber(value: i)
        case .number(let d): return NSNumber(value: d)
        case .bool(let b): return NSNumber(value: b)
        case .array(let a): return a.map { foundation($0) }
        case .object(let o): return o.mapValues { foundation($0) }
        case .null: return NSNull()
        }
    }
}
