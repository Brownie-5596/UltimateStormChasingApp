import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore

/// Settings › Chasing › Roads & driving alerts.
struct RoadsSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = RoadsCenter.shared
    @ObservedObject private var sensor = SurfaceSensorService.shared
    @State private var confirmForget = false

    private var s: Binding<RoadsSettings> { services.binding(RoadsSettings.self) }
    private var map: MapSettings { services.chase.module(MapSettings.self) }

    var body: some View {
        Form {
            alertsSection
            optionsSection
            dataSection
            fixesSection
            sensorSection
            drivenSection
        }
        .navigationTitle("Roads & driving alerts")
    }

    // MARK: Alerts

    private var alertsSection: some View {
        Section {
            if !map.drivingAlerts {
                Label("Driving alerts are off for the whole map (Settings › Map).", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            ForEach(RoadAlertKind.allCases) { kind in
                let binding = alertBinding(kind)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: binding.on) { Label(kind.title, systemImage: kind.systemImage) }
                    if binding.wrappedValue.on {
                        Stepper(value: binding.miles, in: 0.25...3, step: 0.25) {
                            Text("Warn \(Self.miles(binding.wrappedValue.miles)) ahead").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Driving alerts")
        } footer: {
            Text("Shown on the map and spoken through the radio's voice with a short tone, never over a warning. Each alert also needs its map layer switched on (stop signs: Stop signs & intersections; railroads: Railroads & crossings; closed roads: My road fixes; the rest: Road surface). Each place is said once every 15 minutes.")
        }
    }

    private func alertBinding(_ kind: RoadAlertKind) -> Binding<RoadAlertSetting> {
        Binding(get: { s.wrappedValue.alert(kind) }, set: { s.wrappedValue.setAlert(kind, $0) })
    }

    static func miles(_ m: Double) -> String {
        switch m {
        case 0.25: return "a quarter mile"
        case 0.5: return "half a mile"
        case 0.75: return "three quarters of a mile"
        case 1: return "1 mile"
        default: return String(format: "%g miles", m)
        }
    }

    // MARK: Options

    private var optionsSection: some View {
        Section {
            Stepper(value: s.intersectionMinMPH, in: 0...65, step: 5) {
                Text(s.wrappedValue.intersectionMinMPH == 0 ? "Intersection alerts at any speed"
                     : "Intersection alerts at \(Int(s.wrappedValue.intersectionMinMPH)) mph or faster")
            }
            Toggle("Probable stop signs too", isOn: s.assumedStops)
            Toggle("Uncontrolled gravel-to-gravel intersections", isOn: s.uncontrolledOnGravel)
            Stepper(value: s.busyTrainsPerDay, in: 5...60, step: 5) {
                Text("A railroad is busy at \(s.wrappedValue.busyTrainsPerDay) trains a day")
            }
        } header: {
            Text("Intersections and railroads")
        } footer: {
            Text("Probable stop signs aren't mapped: they're where a minor road meets a highway or a bigger road out in the country, where there's almost always a stop sign. Gravel roads cross every mile on the section grid, so uncontrolled gravel-to-gravel crossings are off unless you want them. Railroad train counts come from the Federal Railroad Administration.")
        }
    }

    // MARK: Data

    private var dataSection: some View {
        Section {
            if center.loadedStates.isEmpty {
                Text("No road files downloaded yet.").foregroundStyle(.secondary)
            }
            ForEach(center.loadedStates, id: \.state) { entry in
                LabeledContent(ChaseRegion.name(entry.state), value: entry.version.isEmpty ? "loaded" : "data from \(entry.version)")
            }
            ForEach(center.loadProblems.keys.sorted(), id: \.self) { name in
                Label("\(name) couldn't be read", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            NavigationLink { MapDownloadsView() } label: { Label("Offline maps (download roads)", systemImage: "arrow.down.circle") }
        } header: {
            Text("Road data")
        } footer: {
            Text("Each state's roads file holds the map layers; a small alerts file and an unpaved-roads file come with it. Download them under Roads for the states you picked. Road surface comes from the state DOT where it has a layer, otherwise OpenStreetMap; gray roads have no surface information.")
        }
    }

    // MARK: Fixes

    private var fixesSection: some View {
        Section {
            let _ = center.correctionsRevision
            NavigationLink { RoadFixesListView() } label: {
                LabeledContent {
                    Text("\(center.corrections.marks.count)" + (center.corrections.suggestions.isEmpty ? "" : " + \(center.corrections.suggestions.count) suggested"))
                } label: {
                    Label("My road fixes", systemImage: "pencil.and.outline")
                }
            }
            if !center.corrections.marks.isEmpty,
               let url = Storage.exportFile(center.corrections.exportGeoJSON(), name: "road-fixes-\(Self.stamp()).geojson") {
                ShareLink(item: url) { Label("Export fixes for the map data", systemImage: "square.and.arrow.up") }
            }
        } header: {
            Text("Your road fixes")
        } footer: {
            Text("To fix a road, tap it on the map, then Fix this road. Fixes work offline and change the map right away. To put them into the downloaded map for good, export them, save the file on your PC in the project's data/pipelines/roads/corrections folder, and the next map build uses them.")
        }
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    // MARK: Surface detection

    private var sensorSection: some View {
        Section {
            Toggle(isOn: s.surfaceDetection) { Label("Feel the road surface while driving", systemImage: "waveform.path") }
            if s.wrappedValue.surfaceDetection {
                VStack(alignment: .leading) {
                    Text("Sensitivity")
                    Slider(value: s.surfaceSensitivity, in: 0.5...2, step: 0.25) {
                        Text("Sensitivity")
                    } minimumValueLabel: {
                        Text("Fewer")
                    } maximumValueLabel: {
                        Text("More")
                    }
                }
                if sensor.running {
                    LabeledContent("Right now", value: nowText)
                }
            }
        } header: {
            Text("Surface detection")
        } footer: {
            Text("Uses the iPad's motion sensor between 20 and 75 mph. When a smooth or rough stretch of at least half a mile doesn't match the map, it's added to My road fixes as a suggestion for you to keep or throw away. It works best with the iPad in a firm mount. It's a guess, so nothing changes until you keep it.")
        }
    }

    private var nowText: String {
        guard let r = sensor.lastRoughness else { return "waiting (drive over 20 mph)" }
        let guess = sensor.lastGuess.map { "feels \($0.title.lowercased())" } ?? "not sure"
        return String(format: "%@ (%.3f g)", guess, r)
    }

    // MARK: Driven

    private var drivenSection: some View {
        Section {
            LabeledContent("Roads I've driven", value: String(format: "%.0f mi", center.drivenMiles))
            Picker("Show on the map", selection: s.drivenDays) {
                Text("Last 30 days").tag(30)
                Text("Last year").tag(366)
                Text("Everything").tag(3650)
            }
            Button("Forget roads I've driven", role: .destructive) { confirmForget = true }
        } header: {
            Text("Roads I've driven")
        } footer: {
            Text("Made from your GPS track every 10 minutes, kept even after old track days are deleted. Turn on the Roads I've driven layer on the map to see them, colored by how recent they are.")
        }
        .confirmationDialog("Forget every road you've driven?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget them", role: .destructive) { center.clearDriven() }
        } message: {
            Text("They come back from your GPS track for the days still on the iPad.")
        }
    }
}
