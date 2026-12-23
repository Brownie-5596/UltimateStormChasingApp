import SwiftUI
import ChaseKit
import MapCore
import MapToolsCore

/// Settings › Chasing › Escape & intercept.
struct MapToolsSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = MapToolsCenter.shared

    private var s: Binding<MapToolsSettings> { services.binding(MapToolsSettings.self) }

    var body: some View {
        Form {
            Section {
                NavigationLink { MapDownloadsView() } label: { Label("Offline maps (download routing roads)", systemImage: "arrow.down.circle") }
                LabeledContent("Loaded now", value: center.loadedStates.isEmpty ? "None" : center.loadedStates.joined(separator: ", "))
            } header: { Text("Roads") } footer: {
                Text("Get every state you chase in and the ones next to it. Routes stop at the edge of what's downloaded.")
            }
            Section {
                Picker("Dirt roads", selection: s.rules.dirt) {
                    Text("Only when dry").tag(RoadRules.Dirt.whenDry)
                    Text("Always").tag(RoadRules.Dirt.always)
                    Text("Never").tag(RoadRules.Dirt.never)
                }
                Toggle("Use minimum maintenance roads and trails", isOn: s.rules.minimumMaintenance)
                Stepper("Gravel: \(Int(s.wrappedValue.rules.gravelMPH)) mph", value: s.rules.gravelMPH, in: 20...60, step: 5)
                Stepper("Dirt: \(Int(s.wrappedValue.rules.dirtMPH)) mph", value: s.rules.dirtMPH, in: 10...50, step: 5)
            } header: { Text("Roads you'll drive") } footer: {
                Text("\"Only when dry\" still uses dirt as a last resort when mud couldn't be checked, and says so.")
            }
            Section {
                Stepper("Stand \(Int(s.wrappedValue.intercept.offsetMiles)) miles right of its path", value: s.intercept.offsetMiles, in: 3...15)
                Stepper("Be there \(Int(s.wrappedValue.intercept.marginMinutes)) minutes early", value: s.intercept.marginMinutes, in: 5...45, step: 5)
                Stepper("Tank: \(Int(s.wrappedValue.tankGallons)) gallons", value: s.tankGallons, in: 10...45)
                Stepper("Mileage: \(Int(s.wrappedValue.mpg)) mpg", value: s.mpg, in: 5...40)
            } header: { Text("Intercept") }
            Section {
                Toggle("Road goes into a storm's core or hook side", isOn: s.stormSideAlerts)
                Toggle("Busy road ahead (chasers)", isOn: s.busyRoadAlerts)
                Toggle("No data ahead before", isOn: s.deadZoneAlerts)
            } header: { Text("Driving alerts") } footer: {
                Text("Shown and spoken while you drive, when \"Escape and intercept routes\" is on in the map's layers and driving alerts are on in Settings › Map. The storm alert needs storm data under 10 minutes old, and silence doesn't mean the road is clear.")
            }
        }
        .navigationTitle("Escape & intercept")
    }
}
