import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore
import HazardsCore
import RoadsCore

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
            groundSection
            plowSection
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

    // MARK: Mud, low water, heavy rain, deer

    private var groundSection: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                VStack(alignment: .leading, spacing: 10) {
                    sourceRow("Rain totals (NOAA radar)", "rain", ctx.date)
                    sourceRow("Ground temperature (Open-Meteo)", "ground", ctx.date)
                    sourceRow("River gauges", "gauges", ctx.date)
                    sourceRow("Streams forecast to flood", "rising", ctx.date)
                    sourceRow("Heavy rain on radar", "radar", ctx.date)
                }
                .padding(.vertical, 4)
            }
            let files = center.ground.files
            if files.isEmpty {
                NavigationLink { MapDownloadsView() } label: { Label("Soil, crossings and deer aren't downloaded yet. Get \"Mud, low water & deer\" in Offline maps.", systemImage: "arrow.down.circle").foregroundStyle(.orange) }
            } else {
                Label("Downloaded: \(files.map(\.state).joined(separator: ", "))", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
            }
            // With files and a position, the line below says it for where you are.
            if files.isEmpty || center.position == nil, RoadsAheadStore.shared.surfaceStates.isEmpty {
                Label("Mud alerts also need the Roads download, which says which roads are unpaved.", systemImage: "arrow.down.circle").foregroundStyle(.orange)
            }
            if !files.isEmpty, let you = center.position?.point,
               let t = center.ground.missingFilesText(you, layers: [HazardsInfo.mud, HazardsInfo.water, HazardsInfo.deer], now: Date()) {
                Label(t, systemImage: "arrow.down.circle").foregroundStyle(.orange)
            }
            ForEach(center.fileProblems.sorted { $0.key < $1.key }, id: \.key) { Text("\($0.key): \($0.value)").font(.caption).foregroundStyle(.orange) }
            NavigationLink { HazardMarksView(new: nil) } label: { Label("My mud and water marks", systemImage: "mappin.and.ellipse") }
        } header: {
            Text("Mud, low water, heavy rain and deer")
        } footer: {
            Text("These are estimates from rain, soil and land cover, not reports. Frozen ground doesn't count as mud and snow doesn't count as rain. "
                 + "To mark a muddy road, zoom in on the map, tap it, then tap Muddy here.")
        }
    }

    // MARK: Plows

    private var plowSection: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(PlowFeeds.states) { sourceRow($0.name, "plows-\($0.rawValue)", ctx.date) }
                    if EngineConnection.shared.isSetUp { sourceRow("Recorded by your PC", "plow-log", ctx.date) }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Snow plows")
        } footer: {
            Text("\"Last plowed\" is worked out from where plows were seen, because the states don't publish it. The app only sees them while the map is open or you drive with a plow layer on; your PC can record them all storm. "
                 + "No plow seen doesn't mean not plowed. No plow list was found for South Dakota.")
        }
    }

    private func sourceRow(_ title: String, _ key: String, _ now: Date) -> some View {
        let s = center.sources[key]
        let good = s?.worked != nil && s?.error == nil
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: s == nil ? "minus.circle" : good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(s == nil ? Color.secondary : good ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(s?.worked.map { "Downloaded \(HazardWords.ago(now.timeIntervalSince($0)))" } ?? (s == nil ? "Not checked yet: its layer is off, or you haven't opened the Map" : "Hasn't worked yet"))
                    .font(.caption).foregroundStyle(.secondary)
                if let e = s?.error { Text("Last try: \(e)").font(.caption).foregroundStyle(.orange) }
            }
        }
    }

    private func voice(_ title: String, _ icon: String, _ b: Binding<AlertVoice>) -> some View {
        Picker(selection: b) { ForEach(AlertVoice.allCases, id: \.self) { Text($0.title).tag($0) } } label: { Label(title, systemImage: icon) }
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
            voice("Low-water crossing ahead after heavy rain", "water.waves", s.waterAhead)
            voice("Hydroplaning risk ahead", "cloud.heavyrain", s.hydroAhead)
            voice("Muddy road ahead", "drop.triangle", s.mudAhead)
            voice("Deer more likely at dawn and dusk", "hare", s.deerAhead)
            if s.wrappedValue.closedAhead || s.wrappedValue.noTravelAhead {
                Stepper(value: s.sameRoadMiles, in: 2...20, step: 1) { Text("Look \(Int(s.wrappedValue.sameRoadMiles)) miles along the highway you're on") }
                Stepper(value: s.straightMiles, in: 1...10, step: 1) { Text("Look \(Int(s.wrappedValue.straightMiles)) miles straight ahead on other roads") }
            }
        } header: {
            Text("Driving alerts")
        } footer: {
            Text("Shown on the map and spoken through the radio's voice, never over a warning. Each needs its map layer switched on (the Chase, Winter and Night photo presets keep them all on). "
                 + "The states mostly report highways: a closed county or township road usually isn't in here. "
                 + "So the radio doesn't talk all the time, mud is spoken at most once an hour, hydroplaning every half hour, each ford every 10 minutes and deer once a morning or evening. The rest are banners. Closures, ice and whiteouts always go first.")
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
