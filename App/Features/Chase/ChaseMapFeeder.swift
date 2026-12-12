import SwiftUI
import Combine
import ChaseKit
import ChaseLogCore
import MapCore

/// Feeds the Chase tab's layers on the main Map (spec 20): "My marks" (the open chase's marks, or the last 24 hours'
/// when no chase is open) and "Today's chase route" (the open chase's GPS track, or the last chase if it ended today).
@MainActor
final class ChaseMapFeeder {
    static let shared = ChaseMapFeeder()
    private var cancellables = Set<AnyCancellable>()
    private var trackToken: UUID?
    private var lastRoutePush = Date.distantPast

    func start() {
        guard cancellables.isEmpty else { return }
        let center = MapLayerCenter.shared
        center.register(ChaseMarksLayer())
        center.register(ChaseRouteLayer())
        let log = ChaseLog.shared
        log.$marks.combineLatest(log.$chases)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.pushMarks()
                self?.pushRoute()
            }
            .store(in: &cancellables)
        // New track points: redraw the route at most every 15 s.
        trackToken = ChaseServices.shared.track.observe { _ in
            Task { @MainActor in
                let feeder = ChaseMapFeeder.shared
                guard Date().timeIntervalSince(feeder.lastRoutePush) > 15 else { return }
                feeder.pushRoute()
            }
        }
        pushMarks()
        pushRoute()
    }

    func pushMarks() {
        let log = ChaseLog.shared
        let marks: [ChaseMark]
        if let c = log.openChase {
            marks = log.marks(in: c)
        } else {
            let since = Date().addingTimeInterval(-24 * 3600)
            marks = log.marks.filter { $0.time >= since }
        }
        MapLayerCenter.shared.setGeoJSON(ChaseMarksLayer.geoJSON(marks), source: ChaseMarksLayer.source)
    }

    func pushRoute() {
        lastRoutePush = Date()
        let log = ChaseLog.shared
        let now = Date()
        let chase = log.openChase ?? log.chases.first.flatMap { c in
            Calendar.current.isDateInToday(c.end ?? c.start) ? c : nil
        }
        guard let chase else {
            MapLayerCenter.shared.setGeoJSON(GeoJSONBuilder(), source: ChaseRouteLayer.source)
            return
        }
        let points = ChaseServices.shared.track.points(from: chase.start, to: chase.end ?? now)
        MapLayerCenter.shared.setGeoJSON(ChaseRouteLayer.geoJSON(points, title: chase.title), source: ChaseRouteLayer.source)
    }
}
