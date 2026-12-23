import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore
import HazardsCore

/// Settings › Chasing › Road hazards & 511.
struct HazardsSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = HazardsCenter.shared
    @ObservedObject private var location = AppModel.shared.location

    private var s: Binding<HazardsSettings> { services.binding(HazardsSettings.self) }
    private var map: MapSettings { services.chase.module(MapSettings.self) }

    var body: some View {
        Form {
            statusSection
            weatherSection
            alertsSection
            optionsSection
        }
        .navigationTitle("Road hazards & 511")
        .onAppear { center.refreshPosition() }
    }

    // MARK: Status

    private var statusSection: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(HazardState.allCases) { stateRow($0, now: ctx.date) }
                }
                .padding(.vertical, 4)
            }
            Button { center.checkRoads(force: true); center.checkWinter(force: true) } label: { Label("Check now", systemImage: "arrow.clockwise") }
                .disabled(!center.checking.isEmpty)
        } header: {
            Text("State road reports")
        } footer: {
            Text("Checked every 5 minutes while you drive (Data Saver doesn't slow that down), every 5 to 10 minutes with the Map open, and less often otherwise. "
                 + "Old reports are drawn faded. A state only says \"No closures reported\" after a complete, recent check.")
        }
    }

    private func stateRow(_ state: HazardState, now: Date) -> some View {
        let status = center.store.status(state)
        let wanted = center.wantedStates.contains(state)
        let good = status.isTrustworthy(now: now)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: !wanted ? "minus.circle" : good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(!wanted ? Color.secondary : good ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.name).font(.headline)
                if !wanted {
                    Text(s.wrappedValue.statesOff.contains(state) ? "Turned off below." : "Not near you, so not checked.").foregroundStyle(.secondary)
                } else {
                    Text(status.summary(now: now)).foregroundStyle(good ? Color.secondary : .orange)
                    if let e = status.error { Text("Last try: \(e)").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer()
            if center.checking.contains(state) { ProgressView() }
        }
    }

    // MARK: Stations and places

    private var weatherSection: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                if let text = HazardPosition.problemText(center.position, now: ctx.date) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(text + " More states are checked until it's known.", systemImage: "location.slash").foregroundStyle(.orange)
                        Button { location.requestPermission(); center.refreshPosition(force: true) } label: { Label("Get my position now", systemImage: "location").padding(.vertical, 6) }.buttonStyle(.bordered)
                    }
                }
            }
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                if let t = center.stationsChecked {
                    let age = ctx.date.timeIntervalSince(t)
                    Label("Road and airport stations checked \(HazardWords.ago(age))", systemImage: age < 2400 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(age < 2400 ? Color.secondary : .orange)
                } else {
                    Label("Some stations near you haven't been read yet, so ice and whiteouts may be missed.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            NavigationLink { HazardPlacesView() } label: { Label("Places to stop near you", systemImage: "house.fill") }
        } header: {
            Text("Black ice and whiteouts")
        } footer: {
            Text("Black ice is worked out from pavement temperature and moisture. South Dakota and Kansas don't share pavement temperatures, so there it's a rougher guess from airport weather.")
        }
    }

    // MARK: Alerts

    private var alertsSection: some View {
        Section {
            if !map.drivingAlerts {
                Label("Driving alerts are off for the whole map (Settings › Map).", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Toggle(isOn: s.closedAhead) { Label("Road closed ahead", systemImage: "nosign") }
            Toggle(isOn: s.noTravelAhead) { Label("No travel advised ahead", systemImage: "exclamationmark.octagon.fill") }
            Toggle(isOn: s.iceAhead) { Label("Black ice likely on the bridge ahead", systemImage: "thermometer.snowflake") }
            Toggle(isOn: s.whiteoutAlert) { Label("Low visibility near you, with the nearest place to stop", systemImage: "eye.slash.fill") }
            if s.wrappedValue.whiteoutAlert {
                Picker("Low visibility means", selection: s.whiteoutMiles) {
                    Text("¼ mile or less").tag(0.25)
                    Text("½ mile or less").tag(0.5)
                    Text("1 mile or less").tag(1.0)
                }
            }
            if s.wrappedValue.closedAhead || s.wrappedValue.noTravelAhead {
                Stepper(value: s.sameRoadMiles, in: 2...20, step: 1) { Text("Look \(Int(s.wrappedValue.sameRoadMiles)) miles along the highway you're on") }
                Stepper(value: s.straightMiles, in: 1...10, step: 1) { Text("Look \(Int(s.wrappedValue.straightMiles)) miles straight ahead on other roads") }
            }
        } header: {
            Text("Driving alerts")
        } footer: {
            Text("Shown on the map and spoken through the radio's voice, never over a warning. Each needs its map layer switched on (the Winter preset has them all). "
                 + "The states mostly report highways: a closed county or township road usually isn't in here.")
        }
    }

    // MARK: Options

    private var optionsSection: some View {
        Section {
            Toggle("Check all six states", isOn: s.allStates)
            ForEach(HazardState.allCases) { state in
                Toggle(state.name, isOn: Binding(get: { !s.wrappedValue.statesOff.contains(state) },
                                                 set: { on in if on { s.wrappedValue.statesOff.remove(state) } else { s.wrappedValue.statesOff.insert(state) } }))
            }
            Toggle("Also draw roads reported normal (green)", isOn: s.showNormal)
        } header: {
            Text("Options")
        } footer: {
            Text("Normally only states within about 120 miles of you are checked.")
        }
    }
}
