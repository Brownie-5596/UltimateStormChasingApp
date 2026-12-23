import SwiftUI
import Combine
import CoreLocation
import ChaseKit
import StormRadioCore
import MapCore

/// "Ahead of me": asks every visible layer what's on the road ahead with each new location while driving, shows a
/// banner on the map and (if allowed) says it through the radio's voice, without talking over alerts.
@MainActor
final class DrivingAlertMonitor: ObservableObject {
    static let shared = DrivingAlertMonitor()

    /// The banner on the map.
    @Published private(set) var current: DrivingAlert?

    private var fixes: [TrackPoint] = []
    private var gate = DrivingAlertGate()
    private var cancellable: AnyCancellable?
    private var hideTask: Task<Void, Never>?

    func start() {
        guard cancellable == nil else { return }
        cancellable = AppModel.shared.location.$location
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] loc in self?.update(loc) }
    }

    private func update(_ loc: CLLocation) {
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 100 else { return }
        let p = TrackPoint(time: loc.timestamp, lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                           speed: loc.speed >= 0 ? loc.speed : nil, course: loc.course >= 0 ? loc.course : nil,
                           accuracy: loc.horizontalAccuracy)
        if let last = fixes.last, p.time <= last.time { return }
        fixes.append(p)
        fixes.removeAll { p.time.timeIntervalSince($0.time) > 180 }

        let s = ChaseServices.shared.chase.module(MapSettings.self)
        guard s.drivingAlerts, let ctx = AheadOfMe.context(from: fixes, lookaheadMiles: s.aheadMiles, now: Date()) else { return }
        let profile = AppModel.shared.settings.activeProfileID
        var found: [DrivingAlert] = []
        for layer in MapLayerCenter.shared.layers where s.isVisible(layer.info, profile: profile) {
            for var a in layer.drivingAlerts(ctx) {
                if a.layerID.isEmpty { a.layerID = layer.info.id }
                found.append(a)
            }
        }
        let model = AppModel.shared
        // Only when the radio has nothing playing or waiting: in its queue, an alert could come out after you've passed
        // the spot. Until then it waits here, and is said if it's still ahead.
        let mayTalk = s.speakDrivingAlerts && !model.isSnoozed && !model.speech.isBusy && model.speech.queue.isEmpty
        let next = gate.next(found, now: p.time, mayTalk: mayTalk)
        if let a = next.show { show(a) }
        if let a = next.say { speak(a) }
    }

    private func show(_ a: DrivingAlert) {
        current = a
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled else { return }
            self?.current = nil
        }
    }

    func dismiss() {
        hideTask?.cancel()
        current = nil
    }

    private func speak(_ a: DrivingAlert) {
        MapLayerCenter.shared.layers.first { $0.info.id == a.layerID }?.alertSpoken(a)
        AppModel.shared.speech.enqueue(Announcement(date: Date(), category: .system, title: a.title, spokenText: a.spoken,
                                                    mode: .toneThenSpeak, tone: .blip, priority: 2, notify: false))
    }
}
