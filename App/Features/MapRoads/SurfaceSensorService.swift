import Foundation
import Combine
import CoreLocation
import CoreMotion
import ChaseKit
import StormRadioCore
import RoadsCore

/// Surface detection (optional, Settings › Chase modules › Roads & driving alerts): reads the iPad's motion sensor
/// about 50 times a second while it's switched on, rates how rough the ride is, and hands long stretches to
/// `RoadsCenter.felt`, which keeps the ones that differ from the map as suggested fixes.
/// Motion data needs no permission. Nothing here touches the audio session.
@MainActor
final class SurfaceSensorService: ObservableObject {
    static let shared = SurfaceSensorService()

    @Published private(set) var running = false
    /// The latest rating, for the settings page ("Feels paved right now").
    @Published private(set) var lastGuess: RoadClass?
    @Published private(set) var lastRoughness: Double?

    private let motion = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "roads.surface"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        return q
    }()
    private let worker = Worker()
    private var locationSub: AnyCancellable?

    func apply(_ s: RoadsSettings) {
        worker.setSensitivity(s.surfaceSensitivity)
        if s.surfaceDetection { start() } else { stop() }
    }

    private func start() {
        guard !running, motion.isDeviceMotionAvailable else { return }
        running = true
        locationSub = AppModel.shared.location.$location
            .compactMap { $0 }
            .sink { [worker] loc in
                guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 50 else { return }
                worker.setLocation(GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude),
                                   mph: loc.speed >= 0 ? loc.speed * 2.236_936 : 0, time: loc.timestamp)
            }
        motion.deviceMotionUpdateInterval = 1.0 / 50
        motion.startDeviceMotionUpdates(to: queue, withHandler: Self.handler(worker))
    }

    /// Runs on the motion queue (not the main thread).
    nonisolated private static func handler(_ worker: Worker) -> CMDeviceMotionHandler {
        { m, _ in
            guard let m else { return }
            let g = m.gravity
            let a = m.userAcceleration
            let len = (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot()
            guard len > 0.5 else { return }
            // Acceleration along gravity = up and down, whichever way the iPad is mounted.
            let vertical = (a.x * g.x + a.y * g.y + a.z * g.z) / len
            let result = worker.add(vertical, time: Date())
            if result.window != nil || result.stretch != nil {
                Task { @MainActor in SurfaceSensorService.shared.handle(result) }
            }
        }
    }

    private func stop() {
        guard running else { return }
        motion.stopDeviceMotionUpdates()
        locationSub = nil
        running = false
        lastGuess = nil
        lastRoughness = nil
        if let s = worker.finish() { RoadsCenter.shared.felt(s) }
    }

    private func handle(_ r: Worker.Result) {
        if let w = r.window {
            lastGuess = w.guess
            lastRoughness = w.roughness
        }
        if let s = r.stretch { RoadsCenter.shared.felt(s) }
    }

    /// The classifier and stretcher, used from the motion queue.
    final class Worker: @unchecked Sendable {
        struct Result: Sendable {
            var window: VibrationClassifier.Window?
            var stretch: SurfaceStretcher.Stretch?
        }

        private let lock = NSLock()
        private var classifier = VibrationClassifier()
        private var stretcher = SurfaceStretcher()
        private var point: GeoPoint?
        private var mph = 0.0
        private var fixTime = Date.distantPast

        func setSensitivity(_ s: Double) {
            lock.lock(); classifier.sensitivity = s; lock.unlock()
        }

        func setLocation(_ p: GeoPoint, mph: Double, time: Date) {
            lock.lock(); point = p; self.mph = mph; fixTime = time; lock.unlock()
        }

        func add(_ verticalG: Double, time: Date) -> Result {
            lock.lock()
            defer { lock.unlock() }
            // No fresh GPS or too slow: start over, and end any stretch.
            guard let point, time.timeIntervalSince(fixTime) < 5, mph >= classifier.minMPH else {
                classifier.reset()
                return Result(window: nil, stretch: stretcher.finish())
            }
            guard let w = classifier.add(time: time, verticalG: verticalG, point: point, speedMPH: mph) else { return Result() }
            return Result(window: w, stretch: stretcher.add(w))
        }

        func finish() -> SurfaceStretcher.Stretch? {
            lock.lock(); defer { lock.unlock() }
            classifier.reset()
            return stretcher.finish()
        }
    }
}
