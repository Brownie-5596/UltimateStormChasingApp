import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore
import MapLibre

/// Offline maps: pick states, download each package's files from the GitHub releases, and save imagery of an area.
struct MapDownloadsView: View {
    /// The map, for "save imagery of what's on the map" (nil when opened from Settings).
    var controller: MapController?
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var downloads = LayerDownloadCenter.shared
    @ObservedObject private var imagery = ImageryPackCenter.shared
    @State private var detail = 14
    @State private var areaName = ""

    private var mapSettings: Binding<MapSettings> { services.binding(MapSettings.self) }

    var body: some View {
        List {
            statesSection
            ForEach(downloads.packages) { p in packageSection(p) }
            imagerySection
            Section {
            } footer: {
                Text("The app never downloads imagery for the world: it keeps what you've looked at (up to 400 MB) plus the areas you save, so limiting the region wouldn't save space.")
            }
        }
        .navigationTitle("Offline maps")
        .refreshable { await downloads.refreshAll() }
        .task {
            imagery.start()
            await downloads.refreshAll()
        }
    }

    // MARK: States

    private var statesSection: some View {
        Section {
            ForEach(ChaseRegion.states) { st in
                Toggle(st.name, isOn: Binding(
                    get: { services.chase.module(MapSettings.self).downloadStates.contains(st.id) },
                    set: { on in
                        var m = services.chase.module(MapSettings.self)
                        m.downloadStates.removeAll { $0 == st.id }
                        if on { m.downloadStates.append(st.id) }
                        services.chase.setModule(m)
                    }))
            }
            Toggle("Big downloads on Wi-Fi only", isOn: $services.chase.offline.wifiOnly)
        } header: {
            Text("States")
        } footer: {
            Text("Map files are downloaded for these states. Your phone's hotspot counts as cellular. Pull down to check for updates.")
        }
    }

    // MARK: Packages

    @ViewBuilder
    private func packageSection(_ p: LayerPackage) -> some View {
        let st = downloads.state[p.id]
        let plan = downloads.plan(p.id)
        let planned = Set(plan.map(\.entry.name))
        let extra = services.offline.items(module: p.id).filter { !planned.contains($0.name) && $0.name.hasSuffix(".pmtiles") }
        Section {
            if st?.manifest == nil {
                Text(st?.error ?? (downloads.checking ? "Checking…" : "Not checked yet."))
                    .foregroundStyle(.secondary)
            } else if plan.isEmpty {
                Text("No files for the states you picked.").foregroundStyle(.secondary)
            }
            ForEach(plan) { f in fileRow(f) }
            ForEach(extra) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.title)
                        Text("\(OfflineStore.sizeText(item.sizeBytes)) · saved \(item.savedAt.ago) · not in your states")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) { downloads.delete(p.id, name: item.name) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete")
                }
            }
            let needed = plan.filter { $0.status != .upToDate && !downloads.isDownloading($0) }
            if !needed.isEmpty {
                Button {
                    downloads.downloadAll(p.id)
                } label: {
                    Label("Download \(OfflineStore.sizeText(DownloadPlanner.bytesToDownload(needed)))", systemImage: "arrow.down.circle")
                }
                if !services.bigDownloadsAllowed {
                    Button("Download now over cellular") { downloads.downloadAll(p.id, anyNetwork: true) }
                }
            }
        } header: {
            Text(p.title)
        } footer: {
            if !p.detail.isEmpty { Text(p.detail) }
        }
    }

    private func fileRow(_ f: PlannedFile) -> some View {
        let meta = services.offline.meta(module: f.package, name: f.entry.name)
        let progress = downloads.progress[f.id]
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.entry.title ?? ChaseRegion.name(f.entry.region))
                    Text(statusText(f, meta: meta)).font(.caption).foregroundStyle(f.status == .updateAvailable ? Color.orange : Color.secondary)
                }
                Spacer()
                if progress != nil {
                    Button("Stop") { downloads.cancel(f) }.buttonStyle(.bordered)
                } else if f.status != .upToDate {
                    Button(f.status == .updateAvailable ? "Update" : "Get") { downloads.download(f) }.buttonStyle(.bordered)
                } else {
                    Button(role: .destructive) { downloads.delete(f.package, name: f.entry.name) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete")
                }
            }
            if let progress { ProgressView(value: progress) }
            if let err = downloads.errors[f.id] { Text(err).font(.caption).foregroundStyle(.red) }
        }
    }

    private func statusText(_ f: PlannedFile, meta: OfflineMeta?) -> String {
        let size = OfflineStore.sizeText(f.entry.bytes)
        switch f.status {
        case .upToDate: return "\(size) · downloaded \(meta?.downloadedAt.ago ?? "")"
        case .updateAvailable: return "\(size) · update available (yours is from \(meta?.downloadedAt.ago ?? "before"))"
        case .notDownloaded: return "\(size) · not downloaded"
        }
    }

    // MARK: Imagery

    private var imagerySection: some View {
        Section {
            if let box = controller?.visibleBox {
                Picker("Detail", selection: $detail) {
                    Text("Overview").tag(12)
                    Text("Roads and fields").tag(14)
                    Text("Sharpest").tag(16)
                }
                .pickerStyle(.segmented)
                let bytes = ImageryPackCenter.estimate(box, maxZoom: detail)
                TextField("Name (e.g. Target area)", text: $areaName)
                Button {
                    imagery.save(name: areaName.isEmpty ? "Saved area" : areaName, box: box, maxZoom: detail, anyNetwork: false)
                    areaName = ""
                } label: {
                    Label("Save USGS imagery of the map on screen (about \(OfflineStore.sizeText(bytes)))", systemImage: "square.and.arrow.down")
                }
                .disabled(bytes > ImageryPackCenter.limitBytes)
                if bytes > ImageryPackCenter.limitBytes {
                    Text("Too big: zoom the map in or pick less detail.").font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text("Open this from the map to save imagery of the area on screen.").foregroundStyle(.secondary)
            }
            if let err = imagery.lastError { Text(err).font(.caption).foregroundStyle(.red) }
            if imagery.pausedForWiFi { Text("Paused until you're on Wi-Fi.").font(.caption).foregroundStyle(.orange) }
            ForEach(imagery.packs) { p in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(p.name)
                        Spacer()
                        if !p.done && p.state != .active {
                            Button("Resume") { imagery.resume(p) }.buttonStyle(.bordered)
                        }
                        Button(role: .destructive) { imagery.remove(p) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Delete")
                    }
                    Text("\(OfflineStore.sizeText(Int64(p.bytes))) · saved \(p.created.ago)\(p.done ? "" : " · \(Int(p.fraction * 100))%")")
                        .font(.caption).foregroundStyle(.secondary)
                    if !p.done { ProgressView(value: p.fraction) }
                }
            }
        } header: {
            Text("Imagery for no-signal areas")
        } footer: {
            Text("USGS imagery only (Esri's terms don't allow saving it). Imagery you've looked at recently is also kept and shows without signal.")
        }
    }
}
