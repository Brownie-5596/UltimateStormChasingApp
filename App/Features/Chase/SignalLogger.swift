import Foundation
import Network
import UIKit
import CoreTelephony
import StormRadioCore
import ChaseKit
import ChaseLogCore

/// Logs whether data works along the route (spec 06, "cell signal logging"). iOS gives apps no signal strength, so
/// each check records: the network path (Wi-Fi / cellular, "expensive" = cellular or hotspot, Low Data Mode), the
/// iPhone's radio technology (LTE / 5G; nothing on a Wi-Fi iPad), and a tiny request's round trip. Each check uses
/// well under 1 KB.
@MainActor
final class SignalLogger {
    private let monitor = NWPathMonitor()
    private var path: NWPath?
    private let telephony = CTTelephonyNetworkInfo()
    var lastPoint: GeoPoint?

    /// Apple's tiny "are we online" page (the same one iOS uses for hotspot logins).
    static let probeURL = URL(string: "https://www.apple.com/library/test/success.html")!

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 10
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    init() {
        monitor.pathUpdateHandler = { [weak self] p in
            Task { @MainActor in self?.path = p }
        }
        monitor.start(queue: DispatchQueue(label: "chaselog.signal"))
    }

    var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    func sample(at p: TrackPoint?) async -> SignalSample {
        let path = self.path
        let interface: String
        if let path, path.status == .satisfied {
            if path.usesInterfaceType(.wifi) { interface = "wifi" } else if path.usesInterfaceType(.cellular) { interface = "cellular" }
            else if path.usesInterfaceType(.wiredEthernet) { interface = "wired" } else { interface = "other" }
        } else {
            interface = "none"
        }
        let radio = SignalLog.radioName(telephony.serviceCurrentRadioAccessTechnology?.values.first)
        var worked = false
        var latency: Int?
        if path?.status == .satisfied {
            var req = URLRequest(url: Self.probeURL)
            req.httpMethod = "HEAD"
            let start = Date()
            if let (_, resp) = try? await session.data(for: req), let h = resp as? HTTPURLResponse, h.statusCode < 500 {
                worked = true
                latency = Int(Date().timeIntervalSince(start) * 1000)
            }
        }
        return SignalSample(time: p?.time ?? Date(), lat: p?.lat, lon: p?.lon, device: device, interface: interface,
                            expensive: path?.isExpensive ?? false, constrained: path?.isConstrained ?? false, radio: radio,
                            dataWorked: worked, latencyMs: latency)
    }
}
