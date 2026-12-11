import Foundation

/// The five tabs, in tab-bar order.
public enum AppTab: String, Codable, CaseIterable, Hashable, Sendable {
    case radio, feed, map, dashboard, chase

    public var title: String {
        switch self {
        case .radio: return "Radio"
        case .feed: return "Feed"
        case .map: return "Map"
        case .dashboard: return "Dashboard"
        case .chase: return "Chase"
        }
    }

    /// SF Symbol name for the tab bar.
    public var systemImage: String {
        switch self {
        case .radio: return "dot.radiowaves.left.and.right"
        case .feed: return "list.bullet.rectangle"
        case .map: return "map"
        case .dashboard: return "rectangle.3.group"
        case .chase: return "car.side"
        }
    }
}

/// A section a module adds to a tab (Dashboard, Chase and Feed show their sections as a row of buttons at the top).
/// Section ids look like `"<tab>.<name>"`, e.g. `"chase.mylog"`.
public struct ModuleSection: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var tab: AppTab
    public var title: String
    public var systemImage: String
    /// Lower comes first. Foundation sections use 0 and 1000 so modules can go between.
    public var order: Int
    /// A "coming soon" placeholder. A module that registers a section with the same id replaces it.
    public var isPlaceholder: Bool

    public init(id: String, tab: AppTab, title: String, systemImage: String, order: Int = 500, isPlaceholder: Bool = false) {
        self.id = id
        self.tab = tab
        self.title = title
        self.systemImage = systemImage
        self.order = order
        self.isPlaceholder = isPlaceholder
    }
}

/// A page a module adds to the Settings sheet (under "Chase modules").
public struct SettingsPage: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var systemImage: String
    public var order: Int

    public init(id: String, title: String, systemImage: String, order: Int = 500) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.order = order
    }
}

/// Map layer groups, in layer-menu order.
public enum MapLayerGroup: String, Codable, CaseIterable, Hashable, Sendable {
    case weather, roads, hazards, places, tools

    public var title: String {
        switch self {
        case .weather: return "Weather"
        case .roads: return "Roads"
        case .hazards: return "Hazards"
        case .places: return "Places"
        case .tools: return "Tools"
        }
    }
}

/// A map layer a module offers. Only the description lives here; how it is drawn is spec 01's `MapLayerModule`
/// (MapCore + App/Map), which looks layers up by `id`.
public struct MapLayerInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var group: MapLayerGroup
    public var systemImage: String
    public var defaultVisible: Bool
    /// The layer has downloadable per-state files (works offline once downloaded).
    public var offline: Bool
    public var order: Int

    public init(id: String, title: String, group: MapLayerGroup, systemImage: String, defaultVisible: Bool = false,
                offline: Bool = false, order: Int = 500) {
        self.id = id
        self.title = title
        self.group = group
        self.systemImage = systemImage
        self.defaultVisible = defaultVisible
        self.offline = offline
        self.order = order
    }
}

/// How a background job uses data. Decides how much Data Saver slows it down.
public enum JobDataUse: String, Codable, Hashable, Sendable {
    /// Alerts and safety pings: never slowed down.
    case alert
    /// Small JSON downloads: twice as slow while saving data (at least 2 minutes apart).
    case light
    /// Images, tiles, big files: paused while saving data.
    case heavy
    /// No network at all (housekeeping, local math): never slowed down.
    case none
}

/// A recurring job a module wants run while the app is open (and in the background while monitoring keeps it alive).
public struct BackgroundJob: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    /// Seconds between runs, before Data Saver.
    public var everySeconds: Int
    public var dataUse: JobDataUse
    /// Only run while radio monitoring is on (most chase jobs) — off means always while the app runs.
    public var onlyWhileMonitoring: Bool

    public init(id: String, title: String, everySeconds: Int, dataUse: JobDataUse = .light, onlyWhileMonitoring: Bool = true) {
        self.id = id
        self.title = title
        self.everySeconds = everySeconds
        self.dataUse = dataUse
        self.onlyWhileMonitoring = onlyWhileMonitoring
    }

    /// Seconds between runs with Data Saver applied; `nil` = don't run now.
    public func interval(saving: Bool) -> Int? {
        let base = max(1, everySeconds)
        guard saving else { return base }
        switch dataUse {
        case .alert, .none: return base
        case .light: return max(base * 2, 120)
        case .heavy: return nil
        }
    }
}

/// Everything one module plugs into the app. A module declares this once; the app's `AppModules` list registers it.
public struct ModuleManifest: Identifiable, Hashable, Codable, Sendable {
    /// Short stable id, e.g. "local", "chaselog", "roads". Also the key of the module's settings in `ChaseSettings`.
    public var id: String
    public var name: String
    public var sections: [ModuleSection]
    public var settingsPages: [SettingsPage]
    public var mapLayers: [MapLayerInfo]
    public var jobs: [BackgroundJob]

    public init(id: String, name: String, sections: [ModuleSection] = [], settingsPages: [SettingsPage] = [],
                mapLayers: [MapLayerInfo] = [], jobs: [BackgroundJob] = []) {
        self.id = id
        self.name = name
        self.sections = sections
        self.settingsPages = settingsPages
        self.mapLayers = mapLayers
        self.jobs = jobs
    }
}

/// Collects every module's manifest and answers "what goes where". Pure data: the app pairs ids with views.
public struct ModuleRegistry: Sendable {
    public enum RegistrationError: Error, Equatable, CustomStringConvertible {
        case duplicateModule(String)
        case duplicateID(kind: String, id: String, modules: [String])

        public var description: String {
            switch self {
            case .duplicateModule(let id): return "Module \(id) is registered twice."
            case .duplicateID(let kind, let id, let modules): return "\(kind) id \(id) is used by \(modules.joined(separator: " and "))."
            }
        }
    }

    public private(set) var modules: [ModuleManifest] = []
    /// Problems found while registering (also thrown by `register`). The app shows them in Settings › Modules.
    public private(set) var problems: [RegistrationError] = []

    public init() {}

    public init(_ manifests: [ModuleManifest]) {
        for m in manifests { try? register(m) }
    }

    /// Adds a module. Throws (and records the problem) on a duplicate module id or a duplicate non-placeholder id;
    /// the rest of the module still registers so one mistake doesn't hide a whole module.
    public mutating func register(_ manifest: ModuleManifest) throws {
        if modules.contains(where: { $0.id == manifest.id }) {
            problems.append(.duplicateModule(manifest.id))
            throw RegistrationError.duplicateModule(manifest.id)
        }
        var firstError: RegistrationError?
        func note(_ kind: String, _ id: String, _ owner: String) {
            let e = RegistrationError.duplicateID(kind: kind, id: id, modules: [owner, manifest.id])
            problems.append(e)
            if firstError == nil { firstError = e }
        }
        for s in manifest.sections {
            if let owner = modules.first(where: { $0.sections.contains { $0.id == s.id && !$0.isPlaceholder } }), !s.isPlaceholder {
                note("Section", s.id, owner.id)
            }
        }
        for p in manifest.settingsPages {
            if let owner = modules.first(where: { $0.settingsPages.contains { $0.id == p.id } }) { note("Settings page", p.id, owner.id) }
        }
        for l in manifest.mapLayers {
            if let owner = modules.first(where: { $0.mapLayers.contains { $0.id == l.id } }) { note("Map layer", l.id, owner.id) }
        }
        for j in manifest.jobs {
            if let owner = modules.first(where: { $0.jobs.contains { $0.id == j.id } }) { note("Job", j.id, owner.id) }
        }
        modules.append(manifest)
        if let e = firstError { throw e }
    }

    /// The sections of a tab in display order. A real section replaces a placeholder with the same id
    /// (and a placeholder never replaces a real one), whatever order modules were registered in.
    public func sections(for tab: AppTab) -> [ModuleSection] {
        var byID: [String: ModuleSection] = [:]
        var firstSeen: [String] = []
        for m in modules {
            for s in m.sections where s.tab == tab {
                if let existing = byID[s.id] {
                    if existing.isPlaceholder && !s.isPlaceholder { byID[s.id] = s }
                } else {
                    byID[s.id] = s
                    firstSeen.append(s.id)
                }
            }
        }
        let list = firstSeen.compactMap { byID[$0] }
        return list.enumerated().sorted { a, b in
            a.element.order != b.element.order ? a.element.order < b.element.order : a.offset < b.offset
        }.map(\.element)
    }

    /// The module that provides a section (the real one if a placeholder was replaced).
    public func owner(ofSection id: String) -> ModuleManifest? {
        modules.first { $0.sections.contains { $0.id == id && !$0.isPlaceholder } }
            ?? modules.first { $0.sections.contains { $0.id == id } }
    }

    /// Every module's settings pages, in display order.
    public var settingsPages: [SettingsPageEntry] {
        modules.flatMap { m in m.settingsPages.map { SettingsPageEntry(moduleID: m.id, page: $0) } }.sorted { $0.page.order < $1.page.order }
    }

    public func mapLayers(in group: MapLayerGroup? = nil) -> [MapLayerInfo] {
        modules.flatMap(\.mapLayers).filter { group == nil || $0.group == group }.sorted {
            $0.group == $1.group ? $0.order < $1.order : MapLayerGroup.allCases.firstIndex(of: $0.group)! < MapLayerGroup.allCases.firstIndex(of: $1.group)!
        }
    }

    /// Every module's background jobs, in registration order.
    public var jobs: [JobEntry] {
        modules.flatMap { m in m.jobs.map { JobEntry(moduleID: m.id, job: $0) } }
    }
}

/// A settings page and the module that owns it.
public struct SettingsPageEntry: Identifiable, Hashable, Sendable {
    public var moduleID: String
    public var page: SettingsPage
    public var id: String { page.id }
}

/// A background job and the module that owns it.
public struct JobEntry: Identifiable, Hashable, Sendable {
    public var moduleID: String
    public var job: BackgroundJob
    public var id: String { job.id }
}

/// Decides which background jobs are due. The app calls `due(...)` from its tick loop and `markRan` after each run.
public struct JobScheduler: Sendable {
    public private(set) var lastRun: [String: Date] = [:]

    public init() {}

    /// Job ids to run now, in registration order.
    public func due(_ jobs: [BackgroundJob], now: Date, saving: Bool, monitoring: Bool) -> [String] {
        jobs.compactMap { job in
            if job.onlyWhileMonitoring && !monitoring { return nil }
            guard let every = job.interval(saving: saving) else { return nil }
            if let last = lastRun[job.id], now.timeIntervalSince(last) < Double(every) { return nil }
            return job.id
        }
    }

    public mutating func markRan(_ id: String, at date: Date) { lastRun[id] = date }

    /// Forget run times (e.g. when monitoring starts, so everything runs once right away).
    public mutating func reset() { lastRun = [:] }
}
