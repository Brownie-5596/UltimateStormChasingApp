import SwiftUI
import Combine
import CryptoKit
import ChaseKit
import StormRadioCore
import MapCore

/// Downloads map files (PMTiles) per state from this repo's GitHub releases (`layers-<package>`), checks them and
/// stores them in the offline store, where the map picks them up. See docs/ARCHITECTURE.md, "Map layers".
@MainActor
final class LayerDownloadCenter: ObservableObject {
    static let shared = LayerDownloadCenter()

    struct PackageState {
        var manifest: LayerManifest?
        var error: String?
        var checked: Date?
    }

    enum DownloadError: LocalizedError {
        case http(Int), checksum, notReadable(String), badName

        var errorDescription: String? {
            switch self {
            case .http(let code): return code == 404 ? "The file isn't on the release." : "The download failed (error \(code))."
            case .checksum: return "The file didn't match its checksum. Try again."
            case .notReadable(let why): return "The map can't read this file: \(why)"
            case .badName: return "The file list has a bad file name."
            }
        }
    }

    /// Packages offered in the download manager. Map modules add theirs with `register(_:)`.
    @Published private(set) var packages: [LayerPackage] = LayerPackage.builtIn
    @Published private(set) var state: [String: PackageState] = [:]
    /// Download progress by planned file id (0…1).
    @Published private(set) var progress: [String: Double] = [:]
    /// Last error by planned file id.
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var checking = false
    /// How many downloaded files have a newer version (from the last check).
    @Published private(set) var updatesAvailable = 0

    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var observations: [String: NSKeyValueObservation] = [:]

    private var services: ChaseServices { ChaseServices.shared }

    private static var manifestCache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MapManifests", isDirectory: true)
    }

    init() {
        // Last fetched manifests, so "update available" and sizes show offline.
        for p in packages { loadCachedManifest(p.id) }
        FileRereads.shared.downloading = { [weak self] in self.map { !$0.tasks.isEmpty } ?? false }
    }

    /// Adds a module's package (e.g. `LayerPackage(id: "roads", title: "Roads", detail: "…")`).
    func register(_ package: LayerPackage) {
        guard !packages.contains(where: { $0.id == package.id }) else { return }
        packages.append(package)
        loadCachedManifest(package.id)
    }

    var pickedStates: Set<String> { Set(services.chase.module(MapSettings.self).downloadStates) }

    func installed(_ package: String) -> [InstalledFile] {
        services.offline.items(module: package).map {
            InstalledFile(package: package, name: $0.name, version: $0.meta?.version, bytes: $0.sizeBytes)
        }
    }

    /// The files to have for the picked states, with their status.
    func plan(_ package: String) -> [PlannedFile] {
        guard let m = state[package]?.manifest else { return [] }
        return DownloadPlanner.plan(manifest: m, states: pickedStates, installed: installed(package))
    }

    // MARK: Manifests

    func refreshAll() async {
        checking = true
        defer { checking = false }
        for p in packages { await refresh(p.id) }
        countUpdates()
    }

    /// The background job: re-reads the manifests of packages that have downloaded files.
    func checkForUpdates() async {
        for p in packages where !installed(p.id).isEmpty { await refresh(p.id) }
        countUpdates()
    }

    func refresh(_ package: String) async {
        var req = URLRequest(url: LayerReleases.manifestURL(package))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                state[package, default: PackageState()].error = "Not published yet."
                state[package, default: PackageState()].checked = Date()
                return
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw DownloadError.http(http.statusCode)
            }
            let manifest = try LayerManifest.decode(data)
            state[package] = PackageState(manifest: manifest, error: nil, checked: Date())
            try? FileManager.default.createDirectory(at: Self.manifestCache, withIntermediateDirectories: true)
            try? data.write(to: Self.manifestCache.appendingPathComponent("\(package).json"), options: .atomic)
        } catch {
            state[package, default: PackageState()].error = error.localizedDescription
        }
    }

    private func loadCachedManifest(_ package: String) {
        let url = Self.manifestCache.appendingPathComponent("\(package).json")
        guard state[package]?.manifest == nil, let data = try? Data(contentsOf: url),
              let m = try? LayerManifest.decode(data) else { return }
        state[package] = PackageState(manifest: m, error: nil, checked: nil)
    }

    private func countUpdates() {
        updatesAvailable = packages.reduce(0) { n, p in n + plan(p.id).filter { $0.status == .updateAvailable }.count }
    }

    // MARK: Downloads

    func isDownloading(_ f: PlannedFile) -> Bool { tasks[f.id] != nil }

    /// Downloads every missing or outdated file of a package for the picked states.
    func downloadAll(_ package: String, anyNetwork: Bool = false) {
        for f in plan(package) where f.status != .upToDate { download(f, anyNetwork: anyNetwork) }
    }

    func download(_ f: PlannedFile, anyNetwork: Bool = false) {
        guard tasks[f.id] == nil else { return }
        guard DownloadPlanner.isSafeName(f.entry.name) else { errors[f.id] = DownloadError.badName.localizedDescription; return }
        let wifiOnly = services.chase.offline.wifiOnly && !anyNetwork
        if wifiOnly && !services.bigDownloadsAllowed {
            errors[f.id] = "Waiting for Wi-Fi (big downloads are set to Wi-Fi only)."
            return
        }
        errors[f.id] = nil
        var req = URLRequest(url: f.url)
        req.allowsExpensiveNetworkAccess = !wifiOnly
        req.allowsConstrainedNetworkAccess = !wifiOnly
        req.timeoutInterval = 60
        let expected = f.entry.sha256?.lowercased()
        let isPMTiles = f.entry.name.hasSuffix(".pmtiles")
        let task = URLSession.shared.downloadTask(with: req) { tmp, response, error in
            // Runs on a background queue; the temporary file is gone once this returns, so check and move it now.
            let outcome = LayerDownloadCenter.verify(tmp: tmp, response: response, error: error, sha256: expected, pmtiles: isPMTiles)
            Task { @MainActor in LayerDownloadCenter.shared.finish(f, outcome) }
        }
        observations[f.id] = task.progress.observe(\.fractionCompleted) { p, _ in
            let value = p.fractionCompleted
            Task { @MainActor in LayerDownloadCenter.shared.progressChanged(f.id, value) }
        }
        tasks[f.id] = task
        progress[f.id] = 0
        task.resume()
    }

    private func progressChanged(_ id: String, _ value: Double) {
        guard tasks[id] != nil else { return }
        progress[id] = value
    }

    func cancel(_ f: PlannedFile) {
        tasks[f.id]?.cancel()
    }

    nonisolated private static func verify(tmp: URL?, response: URLResponse?, error: Error?, sha256: String?,
                                           pmtiles: Bool) -> Result<URL, Error> {
        if let error { return .failure(error) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return .failure(DownloadError.http(http.statusCode))
        }
        guard let tmp else { return .failure(URLError(.unknown)) }
        let fm = FileManager.default
        let kept = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".part")
        do {
            try fm.moveItem(at: tmp, to: kept)
            if let sha256, !sha256.isEmpty, try fileSHA256(kept) != sha256 {
                try? fm.removeItem(at: kept)
                return .failure(DownloadError.checksum)
            }
            if pmtiles {
                let header = try PMTilesHeader(contentsOf: kept)
                guard header.mapLibreCanRead else {
                    try? fm.removeItem(at: kept)
                    return .failure(DownloadError.notReadable("its tiles use a compression MapLibre can't read."))
                }
            }
            return .success(kept)
        } catch {
            try? fm.removeItem(at: kept)
            if let e = error as? PMTilesHeader.ParseError { return .failure(DownloadError.notReadable(e.localizedDescription)) }
            return .failure(error)
        }
    }

    /// SHA-256 of a file, read in 1 MB pieces (map files can be hundreds of megabytes).
    nonisolated private static func fileSHA256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func finish(_ f: PlannedFile, _ outcome: Result<URL, Error>) {
        tasks[f.id] = nil
        observations[f.id] = nil
        progress[f.id] = nil
        switch outcome {
        case .failure(let error):
            if (error as? URLError)?.code == .cancelled { return }
            if let u = error as? URLError, u.networkUnavailableReason == .expensive || u.networkUnavailableReason == .constrained {
                errors[f.id] = "Waiting for Wi-Fi (big downloads are set to Wi-Fi only)."
            } else {
                errors[f.id] = error.localizedDescription
            }
        case .success(let file):
            do {
                let dest = try services.offline.url(module: f.package, name: f.entry.name)
                let fm = FileManager.default
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.moveItem(at: file, to: dest)
                let title = f.entry.title ?? "\(packageTitle(f.package)), \(ChaseRegion.name(f.entry.region))"
                try services.offline.setMeta(OfflineMeta(title: title, source: f.url.absoluteString, downloadedAt: Date(),
                                                         region: f.entry.region, version: f.versionTag),
                                             module: f.package, name: f.entry.name)
                errors[f.id] = nil
                services.offlineRevision += 1
                countUpdates()
            } catch {
                try? FileManager.default.removeItem(at: file)
                errors[f.id] = error.localizedDescription
            }
        }
    }

    func packageTitle(_ id: String) -> String { packages.first { $0.id == id }?.title ?? id }

    func delete(_ package: String, name: String) {
        try? services.offline.delete(module: package, name: name)
        services.offlineRevision += 1
        countUpdates()
    }
}
