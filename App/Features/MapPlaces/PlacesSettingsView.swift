import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore
import PlacesCore

/// Settings › Chasing › Gas, hail cover & viewpoints (also the slider button in Chase › Places).
struct PlacesSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = PlacesCenter.shared

    private var b: Binding<PlacesSettings> { services.binding(PlacesSettings.self) }
    private var s: PlacesSettings { b.wrappedValue }

    var body: some View {
        Form {
            Section {
                Stepper(value: b.truckHeightInches, in: 60...168, step: 1) {
                    LabeledContent("Truck height", value: PlacesSettings.heightText(inches: s.truckHeightInches))
                }
            } footer: {
                Text("With everything on the roof: antennas, light bar, hail guard. 6 ft 6 in is only a starting guess; measure the truck.")
            }

            Section {
                Toggle("Hide places closed right now", isOn: b.hideClosed)
                Toggle("Hide cover too low for the truck", isOn: b.hideTooLow)
                Toggle("Gas: only open 24 hours", isOn: b.only24h)
                Toggle("Gas: only with diesel", isOn: b.onlyDiesel)
                Toggle("Gas: only where you can probably pay at the pump", isOn: b.onlyPayAtPump)
            } header: {
                Text("Filters")
            } footer: {
                Text("The first two never hide a place whose hours or clearance aren't known; it stays, drawn gray. The three gas filters show only stations known to match.")
            }

            Section("Hail cover to show") {
                ForEach([PlaceItem.Kind.gas, .garage, .carwash, .covered, .roof], id: \.self) { k in
                    Toggle(isOn: shown(k)) { Label(Self.title(k), systemImage: PlaceCards.coverSymbol(k)) }
                }
            }

            Section {
                Toggle("Last-gas warning", isOn: b.lastGasOn)
                if s.lastGasOn {
                    Stepper(value: b.lastGasMiles, in: 15...100, step: 5) { Text("Warn when the next gas is \(Int(s.lastGasMiles)) miles or more") }
                    Stepper(value: b.tankRangeMiles, in: 0...600, step: 25) {
                        Text(s.tankRangeMiles == 0 ? "Full tank range: not set" : "A full tank goes \(Int(s.tankRangeMiles)) miles")
                    }
                }
                if !services.chase.module(MapSettings.self).drivingAlerts {
                    Label("Driving alerts are off for the whole map (Settings › Map).", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } header: {
                Text("Last gas")
            } footer: {
                Text("Spoken while you drive: near the last station or after you pass it, once for each stretch without gas, and again if it turns out longer. Never over a warning, and only when the Gas stations layer is on. It follows the main roads: a station down any road ahead counts, so it stays quiet when you could turn off to get gas. Near a state line it needs the next state's file too: it stays quiet, or says \"at least\", rather than guess.")
            }

            Section {
                ViewDirectionPicker(direction: b.viewDirection)
                Stepper(value: b.viewMinMiles, in: 1...25) { Text("See at least \(s.viewMinMiles) miles") }
            } header: {
                Text("Viewpoints")
            } footer: {
                Text("Pick the direction the storm is in.")
            }

            Section {
                ForEach(ChasePart.allCases) { p in
                    Stepper(value: weight(p), in: 0...5, step: 0.5) {
                        LabeledContent(p.title, value: s.weight(p) == 0 ? "Off" : String(format: "%g", s.weight(p)))
                    }
                }
                Button("Back to the default weights") { b.wrappedValue.weights = ChasePart.defaultWeights }
            } header: {
                Text("Chaseability: how much each part counts")
            } footer: {
                Text("Hexagons where you've driven get \(ChaseScore.drivenBonus) extra points. A hexagon with almost no roads can't score high, however open it is. Parts with no data are left out.")
            }

            Section {
                if center.versions.isEmpty { Text("No places files on this iPad.").foregroundStyle(.secondary) }
                ForEach(center.versions.sorted { $0.key < $1.key }, id: \.key) { state, v in LabeledContent(state, value: "Data from \(v)") }
                ForEach(center.loadProblems.sorted { $0.key < $1.key }, id: \.key) { name, _ in
                    Label("\(name) can't be read. Delete it and download it again.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } header: {
                Text("Files")
            } footer: {
                Text("Download on Wi-Fi: Map tab › Offline maps (the down-arrow button) › Places. Gas and buildings © OpenStreetMap contributors and All the Places; ground height USGS; tree heights © Meta and World Resources Institute (CC BY 4.0).")
            }
        }
        .navigationTitle("Gas, hail cover & viewpoints")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func shown(_ k: PlaceItem.Kind) -> Binding<Bool> {
        Binding(get: { !s.hiddenCover.contains(k.rawValue) }, set: { on in
            b.wrappedValue.hiddenCover.removeAll { $0 == k.rawValue }
            if !on { b.wrappedValue.hiddenCover.append(k.rawValue) }
        })
    }

    private func weight(_ p: ChasePart) -> Binding<Double> {
        Binding(get: { s.weight(p) }, set: { b.wrappedValue.weights[p.rawValue] = $0 })
    }

    static func title(_ k: PlaceItem.Kind) -> String {
        switch k {
        case .gas: return "Gas station canopies"
        case .garage: return "Parking garages"
        case .carwash: return "Car washes"
        case .covered: return "Covered parking"
        case .roof: return "Big roofs and overhangs"
        default: return "Other"
        }
    }
}
