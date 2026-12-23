import SwiftUI
import CoreLocation
import ChaseKit
import MapCore
import StormRadioCore
import HazardsCore

/// The nearest places to stop: towns, rest areas and open emergency shelters.
struct HazardPlacesView: View {
    @ObservedObject private var location = AppModel.shared.location
    @Environment(\.openURL) private var openURL
    /// The spot the list is sorted from. Follows you in steps, so rows don't jump under your finger.
    @State private var origin: GeoPoint?

    var body: some View {
        List {
            if let here = HazardsCenter.shared.position {
                TimelineView(.periodic(from: .now, by: 15)) { ctx in positionRow(here, now: ctx.date) }
                Section {
                    ForEach(WinterStore.shared.places(near: origin ?? here.point)) { c in row(c) }
                } footer: {
                    Text("Straight-line distances. The real way there isn't checked: an orange note only means a reported closure is in that direction. Any place can be past a closure nobody reported, and a small town may have nothing open. Truck stops aren't in here yet: there is no free list the app can use.")
                }
            } else {
                ContentUnavailableView("Your location isn't known yet", systemImage: "location.slash")
                askButton
            }
        }
        .navigationTitle("Places to stop near you")
        .onAppear {
            location.want("hazard-places")
            HazardsCenter.shared.refreshPosition(force: true)
            follow()
        }
        .onDisappear { location.unwant("hazard-places") }
        .onReceive(location.$location) { _ in
            // The new value is in place after this change is published.
            DispatchQueue.main.async { follow() }
        }
    }

    private func follow() {
        guard let p = HazardsCenter.shared.position?.point else { return }
        if origin.map({ Geo.distanceMiles($0, p) > 0.25 }) ?? true { origin = p }
    }

    private func positionRow(_ p: HazardPosition, now: Date) -> some View {
        let good = p.isCurrent(now)
        return VStack(alignment: .leading, spacing: 8) {
            Label(p.listText(now: now), systemImage: good ? "location.fill" : "exclamationmark.triangle.fill")
                .font(good ? .subheadline : .headline).foregroundStyle(good ? Color.secondary : .orange)
            if !good {
                if location.authorization == .denied || location.authorization == .restricted { Text(LivePosition.deniedHelp).font(.subheadline) }
                askButton
            }
        }
        .padding(.vertical, 4)
    }

    private var askButton: some View {
        Button { location.requestPermission(); HazardsCenter.shared.refreshPosition(force: true) } label: {
            Label("Get my position now", systemImage: "location").padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
    }

    private func row(_ c: WhiteoutCall.Choice) -> some View {
        HStack(spacing: 14) {
            Image(systemName: c.refuge.kind.symbol).font(.title2).foregroundStyle(.green).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.refuge.name).font(.headline)
                Text("\(c.refuge.kind.label), \(c.miles < 10 ? String(format: "%.1f", c.miles) : "\(Int(c.miles.rounded()))") mi \(Compass.abbreviation(for: c.bearing))")
                    .foregroundStyle(.secondary)
                if c.pastClosure { Label("Seems to be past a road reported closed", systemImage: "nosign").font(.subheadline).foregroundStyle(.orange) }
                if let n = c.refuge.note, !n.isEmpty { Text(n).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Button {
                if let url = URL(string: "http://maps.apple.com/?daddr=\(c.refuge.point.lat),\(c.refuge.point.lon)&dirflg=d") { openURL(url) }
            } label: {
                Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond").padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }
}
