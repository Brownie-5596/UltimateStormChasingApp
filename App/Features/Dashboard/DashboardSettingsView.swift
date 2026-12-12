import SwiftUI
import ChaseKit
import StormRadioCore
import DashboardCore

/// Settings › Chasing › Dashboard.
struct DashboardSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @State private var addingPlace = false
    @State private var addingTarget = false
    @State private var addingAurora = false
    @State private var addingModel = false

    private var s: Binding<DashboardSettings> { services.binding(DashboardSettings.self) }

    var body: some View {
        Form {
            Section {
                Picker("Center the wall on", selection: s.regionID) {
                    Text("My GPS position").tag("gps")
                    ForEach(s.wrappedValue.presets) { p in Text(p.name).tag(p.id) }
                    ForEach(s.wrappedValue.targets) { p in Text(p.name).tag(p.id) }
                }
                Picker("Mode", selection: s.mode) {
                    ForEach(DashboardMode.allCases) { m in Label(m.title, systemImage: m.systemImage).tag(m) }
                }
            } footer: {
                Text("Auto picks Night after dusk, Winter from November to March, Planning before 1 PM, and On the road after.")
            }

            Section {
                ForEach(s.wrappedValue.presets) { p in PlaceRow(place: p) }
                    .onDelete { s.wrappedValue.presets.remove(atOffsets: $0) }
                Button { addingPlace = true } label: { Label("Add a place", systemImage: "plus") }
            } header: {
                Text("Places")
            } footer: {
                Text("Places you can center the wall on. Swipe left on a row to delete it.")
            }

            Section {
                ForEach(s.wrappedValue.targets) { p in PlaceRow(place: p) }
                    .onDelete { s.wrappedValue.targets.remove(atOffsets: $0) }
                Button { addingTarget = true } label: { Label("Add a backup target", systemImage: "scope") }
                Stepper(value: s.roadFactor, in: 1...2, step: 0.05) {
                    Text("Road miles = straight miles × \(String(format: "%.2f", s.wrappedValue.roadFactor))")
                }
                Stepper(value: s.averageMph, in: 30...75, step: 5) {
                    Text("Average speed \(Int(s.wrappedValue.averageMph)) mph")
                }
            } header: {
                Text("Backup targets")
            } footer: {
                Text("Second-choice targets, ranked on the wall by drive time from where you are.")
            }

            Section("Panels on the wall") {
                ForEach(PanelID.allCases) { p in
                    Toggle(isOn: Binding(
                        get: { !s.wrappedValue.hiddenPanels.contains(p.rawValue) },
                        set: { on in
                            var hidden = Set(s.wrappedValue.hiddenPanels)
                            if on { hidden.remove(p.rawValue) } else { hidden.insert(p.rawValue) }
                            s.wrappedValue.hiddenPanels = hidden.sorted()
                        })) {
                        Label(p.title, systemImage: p.systemImage)
                    }
                }
            }

            Section {
                Picker("Mesoanalysis tile", selection: s.mesoParam) {
                    ForEach(PanelSources.mesoParams, id: \.id) { p in Text(p.title).tag(p.id) }
                }
                Picker("Satellite", selection: s.satellite) {
                    ForEach(SatelliteChoice.allCases) { c in Text(c.title).tag(c) }
                }
                Stepper("Satellite loop: \(s.wrappedValue.loopFrames) pictures", value: s.loopFrames, in: 1...12)
                Stepper("Refresh at most every \(s.wrappedValue.refreshMinutes) min", value: s.refreshMinutes, in: 2...60)
            } header: {
                Text("Pictures and refresh")
            } footer: {
                Text("Panels only download while they're on screen. Data Saver doubles the wait and holds pictures until you tap them; the last copy always shows with its age.")
            }

            Section("Night & photo") {
                Stepper("Lightning countdown: \(s.wrappedValue.lightningMinutes) min", value: s.lightningMinutes, in: 10...60, step: 5)
                Stepper("Sprite storms from \(Int(s.wrappedValue.spriteMinMiles)) mi", value: s.spriteMinMiles, in: 40...200, step: 10)
                Stepper("Sprite storms to \(Int(s.wrappedValue.spriteMaxMiles)) mi", value: s.spriteMaxMiles, in: 150...400, step: 10)
            }

            Section {
                ForEach(s.wrappedValue.auroraLinks) { l in LinkSettingsRow(link: l) }
                    .onDelete { s.wrappedValue.auroraLinks.remove(atOffsets: $0) }
                Button { addingAurora = true } label: { Label("Add an aurora tool", systemImage: "plus") }
            } header: {
                Text("Aurora tools")
            } footer: {
                Text("Links shown in Night & photo. Swipe left to delete.")
            }

            Section {
                ForEach(s.wrappedValue.modelLinks) { l in LinkSettingsRow(link: l) }
                    .onDelete { s.wrappedValue.modelLinks.remove(atOffsets: $0) }
                Button { addingModel = true } label: { Label("Add a model site", systemImage: "plus") }
            } header: {
                Text("Model sites")
            }

            Section {
                let bytes = services.offline.totalBytes(module: DashboardInfo.cacheModule)
                Button("Delete saved panels (\(OfflineStore.sizeText(bytes)))", role: .destructive) {
                    try? services.offline.deleteAll(module: DashboardInfo.cacheModule)
                    services.offlineRevision += 1
                }
            } footer: {
                Text("The last copy of each panel, kept so the wall works without signal.")
            }
        }
        .navigationTitle("Dashboard")
        .sheet(isPresented: $addingPlace) {
            DashPlaceEditor(title: "New place") { s.wrappedValue.presets.append($0) }
        }
        .sheet(isPresented: $addingTarget) {
            DashPlaceEditor(title: "New backup target") { s.wrappedValue.targets.append($0) }
        }
        .sheet(isPresented: $addingAurora) {
            DashLinkEditor(title: "New aurora tool") { s.wrappedValue.auroraLinks.append($0) }
        }
        .sheet(isPresented: $addingModel) {
            DashLinkEditor(title: "New model site") { s.wrappedValue.modelLinks.append($0) }
        }
    }
}

private struct PlaceRow: View {
    let place: RegionPreset

    var body: some View {
        VStack(alignment: .leading) {
            Text(place.name)
            Text(String(format: "%.3f, %.3f", place.lat, place.lon)).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct LinkSettingsRow: View {
    let link: DashboardLink

    var body: some View {
        VStack(alignment: .leading) {
            Text(link.title)
            Text(link.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Name + position (typed, or "use my location").
struct DashPlaceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DashboardStore.shared
    let title: String
    let onSave: (RegionPreset) -> Void
    @State private var name = ""
    @State private var lat = ""
    @State private var lon = ""

    private var place: RegionPreset? {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty,
              let la = Double(lat.replacingOccurrences(of: ",", with: ".")),
              let lo = Double(lon.replacingOccurrences(of: ",", with: ".")),
              abs(la) <= 90, abs(lo) <= 180 else { return nil }
        return RegionPreset(name: name.trimmingCharacters(in: .whitespaces), lat: la, lon: lo)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (for example Norfolk)", text: $name)
                TextField("Latitude (for example 42.03)", text: $lat).keyboardType(.numbersAndPunctuation)
                TextField("Longitude (for example -97.42)", text: $lon).keyboardType(.numbersAndPunctuation)
                Button {
                    if let r = store.resolveRegionIgnoringPreset() {
                        lat = String(format: "%.4f", r.point.lat)
                        lon = String(format: "%.4f", r.point.lon)
                    } else {
                        store.requestLocationIfNeeded()
                    }
                } label: {
                    Label("Use my location", systemImage: "location")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let place { onSave(place); dismiss() }
                    }
                    .disabled(place == nil)
                }
            }
        }
    }
}

struct DashLinkEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let onSave: (DashboardLink) -> Void
    @State private var name = ""
    @State private var url = ""

    private var link: DashboardLink? {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, let parsed = URL(string: u),
              parsed.scheme == "https" || parsed.scheme == "http" else { return nil }
        return DashboardLink(title: name.trimmingCharacters(in: .whitespaces), url: u)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Web address (https://…)", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let link { onSave(link); dismiss() }
                    }
                    .disabled(link == nil)
                }
            }
        }
    }
}
