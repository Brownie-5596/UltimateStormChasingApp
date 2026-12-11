import Foundation
import Network

/// Cellular / Low Data Mode / offline, for Data Saver.
@MainActor
final class NetworkWatch: ObservableObject {
    /// Cellular or a personal hotspot.
    @Published private(set) var expensive = false
    /// iOS Low Data Mode is on.
    @Published private(set) var constrained = false
    @Published private(set) var connected = true
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive
            let constrained = path.isConstrained
            let connected = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                if self.expensive != expensive { self.expensive = expensive }
                if self.constrained != constrained { self.constrained = constrained }
                if self.connected != connected { self.connected = connected }
            }
        }
        monitor.start(queue: DispatchQueue(label: "StormRadio.network"))
    }

    /// "Cellular · Low Data Mode", "Wi-Fi", "Offline".
    var description: String {
        guard connected else { return "Offline" }
        var parts = [expensive ? "Cellular or hotspot" : "Wi-Fi"]
        if constrained { parts.append("Low Data Mode") }
        return parts.joined(separator: " · ")
    }
}
