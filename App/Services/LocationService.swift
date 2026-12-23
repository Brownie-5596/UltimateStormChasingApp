import CoreLocation
import Combine
import UIKit

/// Wraps CLLocationManager. Continuous background updates also keep the app running while you drive.
@MainActor
final class LocationService: NSObject, ObservableObject {
    @Published private(set) var location: CLLocation?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var lastError: String?

    var onUpdate: ((CLLocation) -> Void)?

    private let manager = CLLocationManager()
    private(set) var running = false

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        authorization = manager.authorizationStatus
        reducedAccuracy = manager.accuracyAuthorization == .reducedAccuracy
    }

    var authorizationText: String {
        switch authorization {
        case .notDetermined: return "Not asked yet"
        case .restricted: return "Restricted"
        case .denied: return "Denied — enable in iOS Settings"
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "While using (background OK while monitoring)"
        @unknown default: return "Unknown"
        }
    }

    func requestPermission() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    /// One location fix now. While updates already run, iOS only reports movement, so a parked iPad would never answer:
    /// starting them again makes it report at once (only with the app on screen, so background updates are never cut).
    func requestOnce() {
        guard manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse else { return }
        if running {
            guard UIApplication.shared.applicationState == .active else { return }
            manager.stopUpdatingLocation()
            manager.startUpdatingLocation()
            return
        }
        manager.requestLocation()
    }

    func requestAlways() {
        manager.requestAlwaysAuthorization()
    }

    /// Monitoring: `precise` = GPS mode (driving). Otherwise coarse updates that mainly keep the app alive.
    func start(precise: Bool) {
        want("monitoring", precise: precise, background: true)
    }

    /// Monitoring stopped (location keeps running if a screen or an open chase still wants it).
    func stop() {
        unwant("monitoring")
    }

    // MARK: Who wants location (spec 20)

    /// Who needs location right now: "monitoring", a screen on display ("map", "chase"), an open chase.
    /// Only monitoring and an open chase keep it running in the background (battery).
    private struct Want: Equatable { var precise: Bool; var background: Bool }
    private var wants: [String: Want] = [:]

    /// iOS gives this app only an approximate position (Precise Location is off for it).
    @Published private(set) var reducedAccuracy = false

    /// Asks for location updates (and for permission the first time). Safe to call repeatedly.
    func want(_ key: String, precise: Bool = true, background: Bool = false) {
        let w = Want(precise: precise, background: background)
        guard wants[key] != w || !running else { return }
        wants[key] = w
        apply()
    }

    func unwant(_ key: String) {
        guard wants.removeValue(forKey: key) != nil else { return }
        apply()
    }

    private var authorized: Bool {
        manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse
    }

    private func apply() {
        guard !wants.isEmpty else {
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
            running = false
            return
        }
        requestPermission()
        let precise = wants.values.contains { $0.precise }
        let background = wants.values.contains { $0.background }
        manager.desiredAccuracy = precise ? kCLLocationAccuracyNearestTenMeters : kCLLocationAccuracyKilometer
        manager.distanceFilter = precise ? 75 : 500
        if authorized {
            manager.allowsBackgroundLocationUpdates = background
            manager.showsBackgroundLocationIndicator = background
        }
        manager.startUpdatingLocation()
        running = true
    }
}

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            self.location = loc
            self.lastError = nil
            self.onUpdate?(loc)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in self.lastError = text }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        let reduced = manager.accuracyAuthorization == .reducedAccuracy
        Task { @MainActor in
            self.authorization = status
            self.reducedAccuracy = reduced
            if self.running, status == .authorizedAlways || status == .authorizedWhenInUse {
                self.apply()
            }
        }
    }
}
