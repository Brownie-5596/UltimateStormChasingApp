import SwiftUI
import UIKit
import CoreLocation
import Combine
import StormRadioCore
import ChaseKit

/// The shared services every module uses (spec 00). One instance, `ChaseServices.shared`, injected into the view tree
/// as an environment object next to `AppModel`.
///
/// - `chase`: chase settings (`chase-settings.json`, next to the radio's `settings.json`), saved automatically.
/// - `registry`: every module's manifest, from `AppModules.all`.
/// - `track`: the one shared GPS track (fed from the radio's location stream).
/// - `offline`: downloaded files (Application Support/Offline, excluded from iCloud backup).
/// - `remoteFeeds`: the background engine's feeds, with the last good copy kept offline.
@MainActor
final class ChaseServices: ObservableObject {
    static let shared = ChaseServices()

    @Published var chase: ChaseSettings {
        didSet { chaseChanged(from: oldValue) }
    }
    /// Bumped when an offline file is added or deleted (views listing files observe it).
    @Published var offlineRevision = 0

    let modules: [AppModule]
    let registry: ModuleRegistry
    let track: TrackStore
    let offline: OfflineStore
    private var scheduler = JobScheduler()
    private var loopTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var runningJobs: Set<String> = []
    private weak var model: AppModel?

    init() {
        let settings = ChaseStorage.loadChaseSettings()
        chase = settings
        modules = AppModules.all
        registry = ModuleRegistry(AppModules.all.map { $0.manifest })
        track = TrackStore(directory: ChaseStorage.trackDirectory, settings: settings.track)
        offline = OfflineStore(root: ChaseStorage.offlineRoot)
        ChaseStorage.excludeFromBackup(ChaseStorage.offlineRoot)
    }

    /// The engine feed reader for the current settings.
    var remoteFeeds: RemoteFeedClient {
        RemoteFeedClient(settings: chase.remoteFeeds, cache: offline, key: KeychainStore.get(EngineKeys.appKey),
                         backupTopic: KeychainStore.get(EngineKeys.backupTopic))
    }

    /// Called once at launch. Starts the module job loop and each module's `start`.
    func start(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        for m in modules { m.start(services: self) }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runDueJobs()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    // MARK: Modules

    func module(id: String) -> AppModule? { modules.first { $0.manifest.id == id } }

    /// The view for a tab section, or nil (then the host shows a placeholder).
    func view(forSection id: String) -> AnyView? {
        guard let owner = registry.owner(ofSection: id),
              let section = owner.sections.first(where: { $0.id == id }), !section.isPlaceholder else { return nil }
        return module(id: owner.id)?.sectionView(id)
    }

    // MARK: Location → track

    /// Every location fix the app gets goes through here (from `AppModel.locationChanged`).
    func record(_ loc: CLLocation) {
        guard loc.horizontalAccuracy >= 0 else { return }
        track.append(TrackPoint(
            time: loc.timestamp,
            lat: loc.coordinate.latitude,
            lon: loc.coordinate.longitude,
            altitude: loc.verticalAccuracy >= 0 ? loc.altitude : nil,
            speed: loc.speed >= 0 ? loc.speed : nil,
            course: loc.course >= 0 ? loc.course : nil,
            accuracy: loc.horizontalAccuracy))
    }

    // MARK: Background jobs

    private func runDueJobs() async {
        guard let model else { return }
        let all = registry.jobs
        let due = scheduler.due(all.map { $0.job }, now: Date(), saving: model.savingData, monitoring: model.monitoring)
        for id in due where !runningJobs.contains(id) {
            guard let entry = all.first(where: { $0.id == id }), let module = module(id: entry.moduleID) else { continue }
            scheduler.markRan(id, at: Date())
            runningJobs.insert(id)
            Task { [weak self] in
                await module.runJob(id, services: ChaseServices.shared)
                self?.runningJobs.remove(id)
            }
        }
    }

    /// Run every job again on the next tick (e.g. after changing settings).
    func resetJobs() { scheduler.reset() }

    // MARK: Settings

    private func chaseChanged(from old: ChaseSettings) {
        if old.track != chase.track { track.settings = chase.track }
        saveTask?.cancel()
        saveTask = Task { [chase] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            ChaseStorage.save(chase)
        }
    }

    /// Settings binding for one module's `ModuleSettings` type.
    func binding<T: ModuleSettings>(_ type: T.Type) -> Binding<T> {
        Binding(get: { self.chase.module(T.self) }, set: { self.chase.setModule($0) })
    }

    // MARK: Offline files

    func deleteOffline(_ item: OfflineItem) {
        try? offline.delete(item)
        offlineRevision += 1
    }

    /// Big downloads allowed right now? (Wi-Fi only setting; the hotspot counts as cellular because iOS marks it expensive.)
    var bigDownloadsAllowed: Bool {
        guard let model else { return true }
        return !chase.offline.wifiOnly || !model.network.expensive
    }
}

/// The background engine's app key and backup topic: Keychain only, never in settings or an exported file.
enum EngineKeys {
    static let appKey = "engine-app-key"
    static let backupTopic = "engine-backup-topic"
}

/// Where the chase files live.
enum ChaseStorage {
    static var chaseSettingsURL: URL { Storage.documents.appendingPathComponent("chase-settings.json") }
    static var trackDirectory: URL { Storage.support.appendingPathComponent("Track", isDirectory: true) }
    static var offlineRoot: URL { Storage.support.appendingPathComponent("Offline", isDirectory: true) }

    static func loadChaseSettings() -> ChaseSettings {
        guard let data = try? Data(contentsOf: chaseSettingsURL), let s = try? ChaseSettingsIO.decode(data) else { return .defaults }
        return s
    }

    static func save(_ settings: ChaseSettings) {
        guard let data = try? ChaseSettingsIO.encode(settings) else { return }
        try? data.write(to: chaseSettingsURL, options: .atomic)
    }

    static func excludeFromBackup(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
    }
}
