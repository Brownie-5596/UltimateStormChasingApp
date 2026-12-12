import SwiftUI
import Combine
import ChaseKit
import StormRadioCore
import MapCore

/// Every active NWS alert for the map (spec 20), separate from the radio: the radio only downloads and keeps the
/// alerts its profile speaks, this downloads all of them for the chase states, their neighbors and where the map is
/// looking (or the whole U.S.). Runs only while the Map is on screen, about once a minute; the radio's own checks
/// are never slowed by it. While api.weather.gov fails, warnings come from the backup source.
@MainActor
final class MapAlertsCenter: ObservableObject {
    static let shared = MapAlertsCenter()

    @Published private(set) var alerts: [WeatherAlert] = []
    /// When the last good download arrived.
    @Published private(set) var asOf: Date?
    /// Warnings are from the backup source (the N W S isn't answering).
    @Published private(set) var onBackup = false
    @Published private(set) var problem: AlertDownloadProblem?

    private let client = WeatherClient()
    private var shapes: [(id: String, category: NWSAlertCategory, shape: GeoShape)] = []
    private var viewers = 0
    private var loop: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var box: (south: Double, west: Double, north: Double, east: Double)?
    /// The states of the last download (nil = whole U.S.), once there's been one.
    private var lastStates: [String]?
    private var fetchedOnce = false
    private var pushTask: Task<Void, Never>?

    static let interval: UInt64 = 60

    func start() {
        guard cancellables.isEmpty else { return }
        for c in NWSAlertCategory.allCases { MapLayerCenter.shared.register(NWSAlertsLayer(c)) }
        // The radio's in-range alerts are drawn a bit bolder.
        AppModel.shared.$activeAlerts
            .map { Set($0.filter(\.inRange).map(\.alert.eventKey)) }
            .removeDuplicates()
            .sink { [weak self] _ in self?.push() }
            .store(in: &cancellables)
        // Read the outlines once, off the main thread.
        DispatchQueue.global(qos: .utility).async { NWSOutlines.shared.warmUp() }
    }

    /// The Map tab appeared / went away.
    func mapAppeared() {
        viewers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: Self.interval * 1_000_000_000)
            }
        }
    }

    func mapDisappeared() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        loop?.cancel()
        loop = nil
    }

    /// Where the map is looking (after it stops moving). A view that adds states is fetched right away.
    func setVisibleBox(south: Double, west: Double, north: Double, east: Double) {
        box = (south, west, north, east)
        guard loop != nil, fetchedOnce, let last = lastStates else { return }
        let wanted = coverage()
        // Fetch now only when the view adds states (or asks for everything).
        if wanted.map({ !Set($0).isSubset(of: Set(last)) }) ?? true {
            Task { await refresh() }
        }
    }

    private func coverage() -> [String]? {
        let s = ChaseServices.shared.chase.module(MapSettings.self)
        return MapAlertCoverage.states(box: box, wholeUS: s.alertsWholeUS, extraArea: !AppModel.shared.savingData)
    }

    /// Downloads the alerts now.
    func refresh() async {
        let model = AppModel.shared
        client.contactInfo = model.settings.general.contactInfo
        let states = coverage()
        lastStates = states
        fetchedOnce = true
        let now = Date()
        do {
            let list = try await client.activeAlerts(states: states)
            alerts = list.filter { $0.status == "Actual" && $0.messageType != "Cancel" && ($0.endTime.map { $0 > now } ?? true) }
            asOf = Date()
            onBackup = false
            problem = nil
        } catch {
            let p = AlertDownloadProblem(error)
            problem = p
            if p != .noInternet, let backup = try? await client.backupWarnings(now: now) {
                // Watches, advisories and statements stay as last downloaded; warnings come from the backup.
                let keep = alerts.filter { NWSAlertCategory.of(event: $0.event) != .warning && ($0.endTime.map { $0 > now } ?? true) }
                alerts = backup + keep
                onBackup = true
            }
        }
        push()
    }

    /// Redraws the four layers (outlines are looked up off the main thread).
    func push() {
        let alerts = self.alerts
        let bold = Set(AppModel.shared.activeAlerts.filter(\.inRange).map(\.alert.eventKey))
        let ids = Set(alerts.filter { bold.contains($0.eventKey) }.map(\.id))
        pushTask?.cancel()
        pushTask = Task.detached(priority: .userInitiated) {
            var builders: [(NWSAlertCategory, GeoJSONBuilder)] = []
            for c in NWSAlertCategory.allCases {
                builders.append((c, NWSAlertsLayer.geoJSON(alerts, category: c, radioInRange: ids)))
            }
            var shapes: [(id: String, category: NWSAlertCategory, shape: GeoShape)] = []
            for a in alerts {
                let shape = (a.geometryFromZones ? nil : a.geometry) ?? NWSOutlines.shared.shape(for: a.ugc) ?? a.geometry
                if let shape { shapes.append((a.id, NWSAlertCategory.of(event: a.event), shape)) }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                let center = MapLayerCenter.shared
                for (c, b) in builders { center.setGeoJSON(b, source: c.layerID) }
                MapAlertsCenter.shared.shapes = shapes
            }
        }
    }

    /// Alerts on the switched-on layers that cover a point, most important first.
    func alerts(at p: GeoPoint, visible: Set<NWSAlertCategory>) -> [WeatherAlert] {
        let ids = shapes.filter { visible.contains($0.category) && Geo.contains($0.shape, p) }.map(\.id)
        let order = NWSAlertCategory.allCases
        return alerts.filter { ids.contains($0.id) }
            .sorted { a, b in
                let ca = order.firstIndex(of: NWSAlertCategory.of(event: a.event)) ?? 9
                let cb = order.firstIndex(of: NWSAlertCategory.of(event: b.event)) ?? 9
                return ca != cb ? ca < cb : (a.endTime ?? .distantFuture) < (b.endTime ?? .distantFuture)
            }
    }

    /// "Alerts as of 1:52 PM" once the last good download is more than three minutes old.
    func staleText(now: Date) -> String? {
        guard viewers > 0 else { return nil }
        if onBackup {
            return "The N W S alert server isn't answering: warnings are from the backup source (Iowa Environmental Mesonet)."
        }
        guard let asOf else {
            return problem.map { "Alerts didn't load. \($0.text)" }
        }
        guard now.timeIntervalSince(asOf) > 180 else { return nil }
        return "Alerts as of \(asOf.formatted(date: .omitted, time: .shortened))" + (problem.map { ". \($0.text)" } ?? "")
    }
}

/// One NWS alert from the map: headline, times and the full text.
struct MapAlertDetailView: View {
    let alert: WeatherAlert

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(mapHex: NWSHazardColors.color(alert.event))).frame(width: 6, height: 28)
                    Text(alert.event).font(.title3.bold())
                }
                if alert.backupSource != nil { Pill(text: "Backup source", color: .orange) }
                Text(NWSAlertTimes.text(alert)).font(.headline)
                if let h = alert.headline { Text(h).font(.subheadline) }
                if !alert.senderName.isEmpty { Text("From \(alert.senderName)").font(.subheadline).foregroundStyle(.secondary) }
                if !alert.areaDesc.isEmpty {
                    Text(alert.areaDesc).font(.callout).foregroundStyle(.secondary)
                }
                if let n = alert.nwsHeadline, !n.isEmpty { Text(n).font(.callout.weight(.semibold)) }
                Divider()
                Text(alert.description).font(.body).textSelection(.enabled)
                if let i = alert.instruction, !i.isEmpty {
                    Text("What to do").font(.headline)
                    Text(i).font(.body).textSelection(.enabled)
                }
                if let link = alert.webLink { Link("Open on the web", destination: link).font(.headline) }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(alert.event)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A map alert in the "Alerts here" list.
struct MapAlertRow: View {
    let alert: WeatherAlert

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(mapHex: NWSHazardColors.color(alert.event)))
                .frame(width: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(alert.event).font(.subheadline.weight(.semibold))
                HStack(spacing: 6) {
                    if alert.backupSource != nil { Pill(text: "Backup source", color: .orange) }
                    Text(NWSAlertTimes.text(alert)).font(.caption).foregroundStyle(.secondary)
                }
                if let h = alert.headline {
                    Text(h).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}
