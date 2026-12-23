import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore

/// The map's layer menu: presets, base map and imagery, then every module's layers grouped by category.
/// Layer choices are saved per radio profile (Chase, Home, Winter…).
struct MapLayerMenu: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = MapLayerCenter.shared
    @Environment(\.dismiss) private var dismiss

    private var settings: Binding<MapSettings> { services.binding(MapSettings.self) }
    private var s: MapSettings { services.chase.module(MapSettings.self) }
    private var profileID: String { model.settings.activeProfileID }
    private var profileName: String { model.profile.name }

    var body: some View {
        NavigationStack {
            Form {
                presetSection
                baseSection
                if s.baseMode.showsImagery { imagerySection }
                bordersSection
                ForEach(MapLayerGroup.allCases, id: \.self) { group in
                    let infos = services.registry.mapLayers(in: group).filter { !MapEngineInfo.borderLayers.contains($0.id) }
                    if !infos.isEmpty {
                        Section {
                            ForEach(infos) { info in layerRow(info) }
                            if group == .weather { weatherOptions }
                        } header: {
                            Text(group.title)
                        } footer: {
                            if group == .weather {
                                Text("Layers are saved for the \(profileName) profile.")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Layers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    // MARK: Presets

    private var presetSection: some View {
        Section {
            HStack(spacing: 10) {
                ForEach(MapPreset.all) { preset in
                    Button {
                        var m = s
                        m.apply(preset, layers: services.registry.mapLayers(), members: center.presetMembers, profile: profileID)
                        services.chase.setModule(m)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: preset.systemImage).font(.title2)
                            Text(preset.title).font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 64)
                    }
                    .buttonStyle(.bordered)
                    .tint(s.lastPreset == preset.id ? Color.accentColor : Color.secondary)
                }
            }
        } header: {
            Text("Presets")
        } footer: {
            Text("Chase: alerts, reports, chasers over imagery. Winter: road map with county lines. Night photo: dark map with hillshade.")
        }
    }

    // MARK: Base map

    private var baseSection: some View {
        Section("Base map") {
            Picker("Show", selection: settings.baseMode) {
                ForEach(BaseMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            if s.baseMode == .map {
                Picker("Map style", selection: settings.baseStyle) {
                    ForEach(BaseMapStyle.allCases) { style in Text(style.title).tag(style) }
                }
            }
            Toggle(isOn: settings.night) { Label("Night (dark map, dimmed imagery)", systemImage: "moon") }
            Toggle(isOn: settings.hillshade) { Label("Hillshade", systemImage: "mountain.2") }
            if s.hillshade {
                Picker("Terrain from", selection: settings.hillshadeSource) {
                    ForEach(HillshadeSource.all) { h in Text(h.name).tag(h.id) }
                }
            }
        }
    }

    // MARK: Imagery

    private var imagerySection: some View {
        let available = ImageryCatalog.available(hasKey: { MapKeys.has($0) })
        let current = ImageryCatalog.resolve(id: s.imageryID, hasKey: { MapKeys.has($0) })
        return Section {
            Picker("Imagery", selection: settings.imageryID) {
                ForEach(available) { src in
                    VStack(alignment: .leading) {
                        Text(src.name)
                        Text(src.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(src.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            VStack(alignment: .leading) {
                Text("Imagery opacity: \(Int((s.imageryOpacity * 100).rounded()))%")
                Slider(value: settings.imageryOpacity, in: 0.2...1)
            }
            if current.sharper != nil {
                Toggle("Sharper aerial photos when zoomed in close", isOn: settings.sharperImagery)
            }
        } header: {
            Text("Imagery")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(current.attribution)
                if !current.offlineAllowed { Text("Online only: \(current.name) can't be saved for offline use.") }
                Text(MapKeys.has(ImageryCatalog.esriKeyAccount)
                     ? "Esri World Imagery is the fastest way to get sharp photos close up."
                     : "Esri World Imagery is the fastest way to get sharp photos close up: add a free Esri key in Settings › Map.")
            }
        }
    }

    // MARK: Borders

    private var bordersSection: some View {
        Section {
            ForEach(MapEngineInfo.borderLayers, id: \.self) { id in
                let info = MapEngineInfo.layer(id)
                layerRow(info)
                if let kind = BorderKind.of(layerID: id) {
                    NavigationLink {
                        BorderStyleView(kind: kind)
                    } label: {
                        HStack(spacing: 12) {
                            LinePreview(style: s.borders.style(kind)).frame(width: 90, height: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(info.title) look")
                                Text(s.borders.style(kind).summary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.leading, 36)
                }
            }
        } header: {
            Text("Borders")
        } footer: {
            Text("Every state, drawn over imagery and roads and under alerts. With State lines on, the street map's own dotted state lines are hidden.")
        }
    }

    // MARK: Layers

    private func visible(_ info: MapLayerInfo) -> Binding<Bool> {
        Binding(get: { services.chase.module(MapSettings.self).isVisible(info, profile: profileID) },
                set: { on in
                    var m = services.chase.module(MapSettings.self)
                    m.setVisible(on, layer: info.id, profile: profileID)
                    services.chase.setModule(m)
                })
    }

    @ViewBuilder
    private func layerRow(_ info: MapLayerInfo) -> some View {
        let drawn = center.layer(info.id)
        Toggle(isOn: visible(info)) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title)
                    if drawn == nil {
                        Text("Not drawn yet").font(.caption).foregroundStyle(.secondary)
                    } else if info.offline {
                        Text("Works offline once downloaded").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: info.systemImage)
            }
        }
        .disabled(drawn == nil)
        if let legend = drawn?.legend, !legend.isEmpty, s.isVisible(info, profile: profileID) {
            MapLegendView(items: legend)
        }
    }

    @ViewBuilder
    private var weatherOptions: some View {
        Toggle(isOn: settings.alertsWholeUS) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Whole U.S.")
                Text(s.alertsWholeUS
                     ? "N W S alerts for the whole country (more data)."
                     : "N W S alerts for ND, SD, NE, MN, IA, KS and their neighbors, plus wherever the map is looking.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onChange(of: s.alertsWholeUS) { _, _ in Task { await MapAlertsCenter.shared.refresh() } }
        NavigationLink {
            AlertLookView()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Alert look")
                Text("Fill \(Int((s.alertLook.fillOpacity * 100).rounded()))%, outline \(String(format: "%.1f", s.alertLook.outlineWidth)) pt")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Picker("Storm reports from the last", selection: settings.reportHours) {
            ForEach([3, 6, 12, 24, 48], id: \.self) { Text("\($0) hours").tag($0) }
        }
        .onChange(of: s.reportHours) { _, _ in
            MapReportsCenter.shared.push()
            Task { await MapReportsCenter.shared.refresh() }
        }
        Toggle("Tap the map for scanners", isOn: settings.tapForScanners)
    }
}

/// A layer's legend: small swatches with labels.
struct MapLegendView: View {
    let items: [MapLegendItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                HStack(spacing: 10) {
                    swatch(item).frame(width: 28, height: 16)
                    Text(item.label).font(.caption)
                }
            }
        }
        .padding(.leading, 36)
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func swatch(_ item: MapLegendItem) -> some View {
        let color = Color(mapHex: item.color)
        switch item.swatch {
        case .line:
            Capsule().fill(color).frame(height: 3)
        case .dashed:
            Path { p in
                p.move(to: CGPoint(x: 0, y: 8))
                p.addLine(to: CGPoint(x: 28, y: 8))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 3, dash: [5, 3]))
        case .fill:
            RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.35)).overlay(RoundedRectangle(cornerRadius: 3).stroke(color, lineWidth: 1.5))
        case .dot:
            Circle().fill(color).frame(width: 10, height: 10)
        case .icon:
            IconImage(item.systemName ?? "circle.fill").foregroundStyle(color)
        }
    }
}

/// Layers › Borders › "<kind> look": the switch and every line control for one kind of border.
struct BorderStyleView: View {
    let kind: BorderKind
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices

    private var s: MapSettings { services.chase.module(MapSettings.self) }
    private var info: MapLayerInfo { MapEngineInfo.layer(kind.layerID) }
    private var profileID: String { model.settings.activeProfileID }

    private var style: Binding<MapLineStyle> {
        Binding(get: { services.chase.module(MapSettings.self).borders.style(kind) },
                set: { new in
                    var m = services.chase.module(MapSettings.self)
                    m.borders.setStyle(new, for: kind)
                    services.chase.setModule(m)
                })
    }

    private var visible: Binding<Bool> {
        Binding(get: { services.chase.module(MapSettings.self).isVisible(info, profile: profileID) },
                set: { on in
                    var m = services.chase.module(MapSettings.self)
                    m.setVisible(on, layer: info.id, profile: profileID)
                    services.chase.setModule(m)
                })
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: visible) { Label("Show \(info.title.lowercased())", systemImage: info.systemImage) }
            } footer: {
                Text("Saved for the \(model.profile.name) profile.")
            }
            Section {
                LineStyleEditor(style: style)
            } header: {
                Text("Look")
            } footer: {
                Text("On the light street map, light lines are drawn dark with a light outline so they show.")
            }
            if kind == .counties {
                Section {
                    Picker("Show county lines from", selection: services.binding(MapSettings.self).borders.countyMinZoom) {
                        ForEach(BorderSettings.countyZoomChoices, id: \.self) { z in
                            Text(BorderSettings.zoomName(z)).tag(z)
                        }
                    }
                } footer: {
                    Text("Zoom 4 shows several states on the screen, zoom 8 about one county. County names show from zoom 8.")
                }
            }
            Section {
                Button("Back to the default look") { style.wrappedValue = BorderSettings.defaultStyle(kind) }
            }
        }
        .navigationTitle(info.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Layers › Weather › Alert look: fill opacity and outline thickness of the N W S alert layers.
struct AlertLookView: View {
    @EnvironmentObject var services: ChaseServices

    private var look: Binding<MapAlertLook> { services.binding(MapSettings.self).alertLook }

    var body: some View {
        Form {
            Section {
                OpacitySlider(title: "Fill opacity", opacity: look.fillOpacity, range: MapAlertLook.fillRange)
                ThicknessSlider(title: "Outline thickness", width: look.outlineWidth, range: MapAlertLook.widthRange,
                                color: NWSHazardColors.color("Tornado Warning"))
            } header: {
                Text("Warnings")
            } footer: {
                Text("Watches, advisories and statements change with these and stay a bit lighter than warnings. Turn the fill down when a statewide advisory covers the whole screen.")
            }
            Section {
                Button("Back to the default look") { look.wrappedValue = MapAlertLook() }
            }
        }
        .navigationTitle("Alert look")
        .navigationBarTitleDisplayMode(.inline)
    }
}
