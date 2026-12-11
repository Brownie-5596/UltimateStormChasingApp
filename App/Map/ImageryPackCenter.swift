import SwiftUI
import Combine
import CoreLocation
import MapLibre
import ChaseKit
import StormRadioCore
import MapCore

/// Saves USGS imagery of an area for use without signal (MapLibre offline packs). Esri imagery is never saved: its
/// terms don't allow it. Everything else you look at is kept in MapLibre's ambient cache, so the map also shows
/// whatever imagery was seen recently.
@MainActor
final class ImageryPackCenter: ObservableObject {
    static let shared = ImageryPackCenter()

    struct Pack: Identifiable {
        var id: String
        var name: String
        var created: Date
        var maxZoom: Int
        var bytes: UInt64
        var completed: UInt64
        var expected: UInt64
        var state: MLNOfflinePackState
        var pack: MLNOfflinePack

        var done: Bool { state == .complete || (expected > 0 && completed >= expected) }
        var fraction: Double { expected == 0 ? 0 : min(1, Double(completed) / Double(expected)) }
    }

    /// A limit per saved area, so a mistake can't fill the iPad.
    static let limitBytes: Int64 = 1_500_000_000

    @Published private(set) var packs: [Pack] = []
    @Published private(set) var lastError: String?
    @Published private(set) var pausedForWiFi = false
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    private static var styleFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MapImageryStyles", isDirectory: true)
    }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.publisher(for: .MLNOfflinePackProgressChanged)
            .throttle(for: .milliseconds(500), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .MLNOfflinePackError)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                let error = note.userInfo?[MLNOfflinePackUserInfoKey.error.rawValue] as? NSError
                self?.lastError = error?.localizedDescription ?? "Saving imagery failed."
            }
            .store(in: &cancellables)
        // Wi-Fi only: pause when the iPad moves to the phone's hotspot.
        AppModel.shared.network.$expensive
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.networkChanged() }
            .store(in: &cancellables)
        reload()
        for p in MLNOfflineStorage.shared.packs ?? [] { p.requestProgress() }
    }

    func reload() {
        packs = (MLNOfflineStorage.shared.packs ?? []).compactMap { p in
            let ctx = (try? JSONSerialization.jsonObject(with: p.context)) as? [String: Any]
            guard ctx?["kind"] as? String == "imagery" else { return nil }
            let created = (ctx?["created"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date.distantPast
            let pr = p.progress
            return Pack(id: ctx?["id"] as? String ?? UUID().uuidString, name: ctx?["name"] as? String ?? "Saved area",
                        created: created, maxZoom: ctx?["maxZoom"] as? Int ?? 0, bytes: pr.countOfBytesCompleted,
                        completed: pr.countOfResourcesCompleted, expected: pr.countOfResourcesExpected, state: p.state, pack: p)
        }.sorted { $0.created > $1.created }
    }

    /// Estimated bytes for an area.
    static func estimate(_ box: (south: Double, west: Double, north: Double, east: Double), maxZoom: Int) -> Int64 {
        TileMath.imageryBytes(south: box.south, west: box.west, north: box.north, east: box.east, minZoom: 6, maxZoom: maxZoom)
    }

    /// Starts saving USGS imagery of a box, zoom 6 to `maxZoom` (at most 16, where USGS's tiles stop).
    func save(name: String, box: (south: Double, west: Double, north: Double, east: Double), maxZoom: Int, anyNetwork: Bool) {
        lastError = nil
        let services = ChaseServices.shared
        if services.chase.offline.wifiOnly && !anyNetwork && !services.bigDownloadsAllowed {
            lastError = "Waiting for Wi-Fi (big downloads are set to Wi-Fi only)."
            return
        }
        let z = min(16, maxZoom)
        guard Self.estimate(box, maxZoom: z) <= Self.limitBytes else {
            lastError = "That's too big to save in one go. Zoom in or pick less detail."
            return
        }
        // A style with only the USGS imagery, using exactly the tile addresses the map uses.
        let source = ImageryCatalog.usgs.source(id: MapStyleComposer.imageryLayerID, key: nil)
        let style: JSONValue = [
            "version": 8,
            "sources": .object([source.id: source.spec]),
            "layers": [["id": .string(MapStyleComposer.imageryLayerID), "type": "raster", "source": .string(source.id)]],
        ]
        let id = UUID().uuidString
        do {
            try FileManager.default.createDirectory(at: Self.styleFolder, withIntermediateDirectories: true)
            let styleURL = Self.styleFolder.appendingPathComponent("\(id).json")
            try Data(style.compactJSON.utf8).write(to: styleURL, options: .atomic)
            let bounds = MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: box.south, longitude: box.west),
                                             ne: CLLocationCoordinate2D(latitude: box.north, longitude: box.east))
            let region = MLNTilePyramidOfflineRegion(styleURL: styleURL, bounds: bounds, fromZoomLevel: 6, toZoomLevel: Double(z))
            let ctx: [String: Any] = ["kind": "imagery", "id": id, "name": name, "created": Date().timeIntervalSince1970, "maxZoom": z]
            let data = try JSONSerialization.data(withJSONObject: ctx)
            MLNOfflineStorage.shared.addPack(for: region, withContext: data) { [weak self] pack, error in
                if let error {
                    self?.lastError = error.localizedDescription
                    return
                }
                pack?.resume()
                self?.reload()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func resume(_ p: Pack) {
        lastError = nil
        p.pack.resume()
    }

    func remove(_ p: Pack) {
        MLNOfflineStorage.shared.removePack(p.pack) { [weak self] _ in
            try? FileManager.default.removeItem(at: Self.styleFolder.appendingPathComponent("\(p.id).json"))
            self?.reload()
        }
    }

    /// Clears what was cached while browsing (not saved areas or downloaded files).
    func clearBrowsingCache(done: @escaping (String?) -> Void) {
        MLNOfflineStorage.shared.clearAmbientCache { error in
            let message = error?.localizedDescription
            DispatchQueue.main.async { done(message) }
        }
    }

    private func networkChanged() {
        let services = ChaseServices.shared
        guard services.chase.offline.wifiOnly else { pausedForWiFi = false; return }
        if !services.bigDownloadsAllowed {
            var any = false
            for p in packs where p.state == .active {
                p.pack.suspend()
                any = true
            }
            if any { pausedForWiFi = true }
        } else if pausedForWiFi {
            pausedForWiFi = false
            for p in packs where !p.done { p.pack.resume() }
        }
        reload()
    }
}
