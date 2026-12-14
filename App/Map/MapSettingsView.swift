import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore

/// Settings › Map: the Esri key, driving alerts, offline maps and the map cache.
struct MapSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = MapLayerCenter.shared
    @State private var esriKey = ""
    @State private var hasEsri = MapKeys.has(ImageryCatalog.esriKeyAccount)
    @State private var cacheMessage: String?

    private var settings: Binding<MapSettings> { services.binding(MapSettings.self) }
    private var s: MapSettings { services.chase.module(MapSettings.self) }

    var body: some View {
        Form {
            esriSection
            Section {
                Toggle("Show what's on the road ahead", isOn: settings.drivingAlerts)
                Toggle("Say it out loud", isOn: settings.speakDrivingAlerts)
                    .disabled(!s.drivingAlerts)
                Stepper("Look \(String(format: "%.1f", s.aheadMiles)) miles ahead", value: settings.aheadMiles, in: 0.5...5, step: 0.5)
            } header: {
                Text("While driving")
            } footer: {
                Text("Map layers that are turned on can warn about things on the road ahead, like a county line or a railroad crossing. Spoken hints never talk over warnings, and stay quiet while the radio is snoozed.")
            }
            Section {
                NavigationLink { MapDownloadsView() } label: { Label("Offline maps", systemImage: "arrow.down.circle") }
                Button("Clear imagery and map cache") {
                    ImageryPackCenter.shared.clearBrowsingCache { error in
                        cacheMessage = error ?? "Cleared."
                    }
                }
                if let cacheMessage { Text(cacheMessage).font(.caption).foregroundStyle(.secondary) }
            } header: {
                Text("Offline")
            } footer: {
                Text("Clearing the cache keeps downloaded map files and saved imagery areas.")
            }
            if !center.styleProblems.isEmpty {
                Section("Map layer problems") {
                    ForEach(center.styleProblems, id: \.self) { Text($0).font(.caption) }
                }
            }
            Section("Map data") {
                Text("Base map: OpenFreeMap, © OpenMapTiles, © OpenStreetMap contributors. Imagery: USGS The National Map (public domain). Terrain: AWS Terrain Tiles / Mapterhorn. State and county lines: U.S. Census Bureau. N W S office areas: National Weather Service. Country lines: Natural Earth.")
                    .font(.caption)
            }
        }
        .navigationTitle("Map")
    }

    private var esriSection: some View {
        Section {
            if hasEsri {
                LabeledContent("Esri World Imagery", value: "Key saved")
                Button("Remove key", role: .destructive) {
                    MapKeys.set(nil, for: ImageryCatalog.esriKeyAccount)
                    hasEsri = false
                    if s.imageryID == ImageryCatalog.esriID {
                        var m = s
                        m.imageryID = ImageryCatalog.usgsID
                        services.chase.setModule(m)
                    }
                }
            } else {
                SecureField("Paste your ArcGIS key", text: $esriKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save key") {
                    MapKeys.set(esriKey, for: ImageryCatalog.esriKeyAccount)
                    hasEsri = MapKeys.has(ImageryCatalog.esriKeyAccount)
                    esriKey = ""
                }
                .disabled(esriKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text("Esri World Imagery (optional key)")
        } footer: {
            Text("""
            Sharper imagery in some places. Free up to 2 million map tiles a month. To get a key: sign up for a free \
            ArcGIS Location Platform account, then Content › New item › Developer credentials › API key credentials, \
            turn on the Basemaps privilege, pick an expiration date (up to a year) and copy the key. It's kept in this \
            iPad's Keychain, never in exported settings. Then pick Esri in the map's layer menu.
            """)
        }
    }
}
