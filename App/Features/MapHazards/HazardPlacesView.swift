import SwiftUI
import ChaseKit
import StormRadioCore
import HazardsCore

/// The nearest places to stop: towns, rest areas and open emergency shelters.
struct HazardPlacesView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if let you = model.youPoint {
                Section {
                    ForEach(WinterStore.shared.places(near: you)) { c in row(c) }
                } footer: {
                    Text("Straight-line distances. The real way there isn't checked: an orange note only means a reported closure is in that direction. Any place can be past a closure nobody reported, and a small town may have nothing open. Truck stops aren't in here yet: there is no free list the app can use.")
                }
            } else {
                ContentUnavailableView("Your location isn't known yet", systemImage: "location.slash")
            }
        }
        .navigationTitle("Places to stop near you")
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
