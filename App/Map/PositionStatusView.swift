import SwiftUI
import CoreLocation
import MapCore

/// Where your position comes from, in one line ("GPS, ±5 m", "Wi-Fi estimate, ±80 m, 20 s ago", "No position yet"),
/// with plain help when location is off or only approximate (spec 20). Shown on the Map and on Chase › My chase.
struct PositionStatusView: View {
    @ObservedObject private var location: LocationService
    var compact = false
    @State private var showHelp = false

    init(location: LocationService = AppModel.shared.location, compact: Bool = false) {
        self.location = location
        self.compact = compact
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { ctx in
            Button { tapped() } label: {
                HStack(spacing: 6) {
                    Image(systemName: icon).foregroundStyle(color)
                    Text(text(now: ctx.date)).lineLimit(compact ? 1 : 3).multilineTextAlignment(.leading)
                    if problem != nil { Image(systemName: "info.circle").foregroundStyle(.secondary) }
                }
                .font(compact ? .caption.weight(.semibold) : .subheadline)
                .padding(.horizontal, compact ? 10 : 0)
                .padding(.vertical, compact ? 6 : 0)
                .frame(minHeight: compact ? 32 : 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your position: \(text(now: ctx.date))")
        }
        .alert("Your position", isPresented: $showHelp) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private var problem: String? {
        switch location.authorization {
        case .denied, .restricted: return LivePosition.deniedHelp
        default: return location.reducedAccuracy ? LivePosition.preciseOffHelp : nil
        }
    }

    private func text(now: Date) -> String {
        if location.authorization == .denied || location.authorization == .restricted { return "Location is off for this app" }
        guard let l = location.location, l.horizontalAccuracy >= 0 else {
            return location.authorization == .notDetermined ? "No position yet (tap to allow location)" : "No position yet"
        }
        let accessory: Bool
        if #available(iOS 15, *) { accessory = l.sourceInformation?.isProducedByAccessory ?? false } else { accessory = false }
        var s = LivePosition.describe(accuracy: l.horizontalAccuracy, fromAccessory: accessory,
                                      ageSeconds: max(0, now.timeIntervalSince(l.timestamp)))
        if location.reducedAccuracy { s += " (approximate)" }
        return s
    }

    private var icon: String {
        if problem != nil { return "location.slash" }
        guard let l = location.location else { return "location" }
        return l.horizontalAccuracy <= LivePosition.gpsAccuracyMeters ? "location.fill" : "wifi"
    }

    private var color: Color {
        if problem != nil { return .orange }
        return location.location == nil ? .secondary : .blue
    }

    private func tapped() {
        if problem != nil { showHelp = true; return }
        location.requestPermission()
        location.requestOnce()
    }
}
