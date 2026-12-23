import SwiftUI
import StormRadioCore
import MapCore

/// Every NWS storm report for the map, separate from the radio: the radio only keeps reports in its area from the last
/// 3 hours. Runs only while the Map is on screen. The whole list is downloaded now and then (corrected reports replace
/// old ones); in between, only the newest 2 hours.
@MainActor
final class MapReportsCenter {
    static let shared = MapReportsCenter()

    private let client = WeatherClient()
    private var downloaded: [StormReport] = []
    private var viewers = 0
    private var loop: Task<Void, Never>?
    private var fullAt: Date?
    private var fullStates: [String]?
    private var fullHours = 0
    private var busy = false

    private var hours: Int { ChaseServices.shared.chase.module(MapSettings.self).reportHours }

    func mapAppeared() {
        viewers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: UInt64(AppModel.shared.savingData ? 600 : 180) * 1_000_000_000)
            }
        }
    }

    func mapDisappeared() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        loop?.cancel()
        loop = nil
    }

    /// The map moved: a view that adds states is downloaded right away.
    func viewMoved() {
        guard loop != nil, fullAt != nil, needsStates(MapAlertsCenter.shared.coverage()) else { return }
        Task { await refresh() }
    }

    private func needsStates(_ wanted: [String]?) -> Bool {
        guard let have = fullStates else { return false }   // nil = the whole U.S. is already here
        guard let wanted else { return true }
        return !Set(wanted).isSubset(of: Set(have))
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        client.contactInfo = AppModel.shared.settings.general.contactInfo
        let states = MapAlertsCenter.shared.coverage()
        let hours = self.hours
        let full = fullAt.map { Date().timeIntervalSince($0) > 1200 } ?? true || fullHours < hours || needsStates(states)
        guard let list = try? await client.localStormReports(hours: full ? hours : min(2, hours), states: full ? states : fullStates) else { return }
        if full {
            downloaded = list
            fullAt = Date()
            fullStates = states
            fullHours = hours
        } else {
            downloaded = MapReportStore.merged(list, downloaded, hours: Double(hours))
        }
        push()
    }

    /// Redraws the pins from the radio's reports and this download.
    func push() {
        let h = Double(hours)
        let all = MapReportStore.merged(downloaded, AppModel.shared.reports, hours: h)
        MapReportStore.shared.set(all)
        MapLayerCenter.shared.setGeoJSON(ReportsLayer.geoJSON(all, maxAgeHours: h, limit: 1500), source: ReportsLayer.source)
    }
}
