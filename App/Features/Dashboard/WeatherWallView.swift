import SwiftUI
import ChaseKit
import StormRadioCore
import DashboardCore

/// Dashboard › Weather wall: the UND-style wall of panels, centered on your GPS position or a picked place.
struct WeatherWallView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = DashboardStore.shared
    @State private var open: PanelID?

    private var settings: DashboardSettings { services.chase.module(DashboardSettings.self) }
    private var glance: Bool { services.chase.display.glanceMode }
    private var mode: DashboardMode { store.effectiveMode(settings.mode) }

    private var panels: [PanelID] {
        let near = store.region.map { PanelSources.nearGrandForks($0.point) } ?? false
        return PanelLayout.panels(for: mode, nearGrandForks: near).filter { !settings.hiddenPanels.contains($0.rawValue) }
    }

    /// Big-text mode needs only the numbers.
    private var needed: [PanelID] { glance ? [.surface, .stormMotion, .storms] : panels }

    private var taskKey: String {
        "\(settings.regionID)|\(mode.rawValue)|\(glance)|\(settings.mesoParam)|\(settings.satellite.rawValue)|\(store.wssiLayer)"
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        WallHeader(mode: mode)
                        if store.region == nil {
                            noLocation
                        } else if glance {
                            BigTextBoard(width: geo.size.width)
                        } else {
                            let cols = PanelLayout.columns(for: mode, width: geo.size.width)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: cols),
                                      spacing: 14) {
                                ForEach(panels) { p in
                                    PanelTile(panel: p, tall: mode == .road) { open = p }
                                }
                            }
                        }
                    }
                    .padding()
                }
                .refreshable { await store.refresh(needed, force: true) }
            }
            .navigationTitle("Weather wall")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await store.refresh(needed, force: true) }
                    } label: {
                        if store.loading.isEmpty { Image(systemName: "arrow.clockwise") } else { ProgressView() }
                    }
                    .accessibilityLabel("Refresh")
                }
            }
            .fullScreenCover(item: $open) { p in
                PanelFullScreen(panel: p).environmentObject(model).environmentObject(services)
            }
            .task(id: taskKey) {
                store.requestLocationIfNeeded()
                while !Task.isCancelled {
                    await store.refresh(needed)
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                }
            }
            .onChange(of: model.location.location) { _, _ in
                guard settings.preset == nil, store.region == nil else { return }
                Task { await store.refresh(needed) }
            }
            // Keeps a live position while the wall is on screen (coarse; stops when you leave).
            .onAppear { model.location.want("dashboard.wall", precise: false) }
            .onDisappear { model.location.unwant("dashboard.wall") }
        }
    }

    private var noLocation: some View {
        ContentUnavailableView {
            Label("Where are you?", systemImage: "location.slash")
        } description: {
            Text("Turn on the radio's power button (it follows your GPS), allow location for Ultimate Chase, or pick a place in the menu at the top.")
        } actions: {
            Button("Find me now") { store.requestLocationIfNeeded() }.buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }
}

/// Region menu, mode buttons, big-text switch.
struct WallHeader: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = DashboardStore.shared
    let mode: DashboardMode

    private var binding: Binding<DashboardSettings> { services.binding(DashboardSettings.self) }
    private var settings: DashboardSettings { binding.wrappedValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Menu {
                    Picker("Center on", selection: binding.regionID) {
                        Label("My GPS position", systemImage: "location.fill").tag("gps")
                        ForEach(settings.presets) { p in Label(p.name, systemImage: "building.2").tag(p.id) }
                        ForEach(settings.targets) { t in Label(t.name, systemImage: "scope").tag(t.id) }
                    }
                } label: {
                    Label(store.region?.name ?? "Pick a place", systemImage: settings.regionID == "gps" ? "location.fill" : "mappin")
                        .font(.headline)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
                Spacer()
                Button {
                    services.chase.display.glanceMode.toggle()
                } label: {
                    Label("Big text", systemImage: services.chase.display.glanceMode ? "textformat.size.larger" : "textformat.size")
                        .font(.headline)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(services.chase.display.glanceMode ? Color.accentColor : Color.secondary.opacity(0.15)))
                        .foregroundStyle(services.chase.display.glanceMode ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DashboardMode.allCases) { m in
                        let selected = settings.mode == m
                        Button {
                            binding.wrappedValue.mode = m
                        } label: {
                            Label(m == .auto && selected ? "Auto: \(mode.title)" : m.title, systemImage: m.systemImage)
                                .font(selected ? .callout.weight(.semibold) : .callout)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(Capsule().fill(selected ? Color.accentColor : Color.secondary.opacity(0.15)))
                                .foregroundStyle(selected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let info = store.info {
                Text("NWS \(info.cwa)" + (info.radarStation.map { " · radar \($0)" } ?? "") + (info.city.map { " · near \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// One tile on the wall: title, age, a small preview. Tap to open it full screen.
struct PanelTile: View {
    @ObservedObject private var store = DashboardStore.shared
    let panel: PanelID
    let tall: Bool
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(panel.title, systemImage: panel.systemImage).font(.headline).lineLimit(1)
                Spacer(minLength: 4)
                if store.isLoading(panel) { ProgressView() }
                if store.error(panel) != nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .accessibilityLabel(store.error(panel) ?? "")
                }
                if let d = store.fetchedAt(panel) { AgeText(date: d, staleAfter: panel == .initiation ? InitiationReading.staleAfter : 30 * 60) }
                Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(.secondary).font(.caption)
            }
            PanelPreview(panel: panel)
                .frame(maxWidth: .infinity)
                .frame(height: tall ? 320 : 220, alignment: .top)
                .clipped()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens full screen")
    }
}

/// A panel opened full screen.
struct PanelFullScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DashboardStore.shared
    let panel: PanelID

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let e = store.error(panel) {
                        Label(e, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    }
                    PanelDetail(panel: panel)
                }
                .padding()
                .frame(maxWidth: 1200)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(panel.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }.font(.headline)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack {
                        if let d = store.fetchedAt(panel) { AgeText(date: d, staleAfter: panel == .initiation ? InitiationReading.staleAfter : 30 * 60) }
                        Button {
                            Task { await store.refresh([panel], force: true) }
                        } label: {
                            if store.isLoading(panel) { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                        }
                        .accessibilityLabel("Refresh")
                    }
                }
            }
            .task { await store.refresh([panel]) }
        }
    }
}

// MARK: - Big text

/// Huge numbers readable at a glance while driving.
struct BigTextBoard: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = DashboardStore.shared
    let width: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let items = readouts(now: ctx.date)
            let cols = width > 1000 ? 3 : (width > 640 ? 2 : 1)
            if items.isEmpty {
                ContentUnavailableView("Loading", systemImage: "hourglass", description: Text("The numbers show up as the panels load."))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: cols), spacing: 14) {
                    ForEach(items) { r in BigReadout(readout: r) }
                }
            }
        }
    }

    private func readouts(now: Date) -> [GlanceReadout] {
        let near = store.nearestObs(count: 1).first
        // These boxes have no room for an age, so without a recent copy they're left out.
        let oldRadar = store.radarProfile != nil && now.timeIntervalSince(store.vwp?.value.time ?? now) > 3600
        let oldStorms = now.timeIntervalSince(store.storms?.fetchedAt ?? now) > 20 * 60
        let kin = oldRadar ? store.currentModelSounding?.windProfile.summary : store.bestKinematics?.summary
        let sb = store.currentModelSounding.flatMap { ParcelMath.indices($0).parcel(.surface)?.cape }
        let cells = oldStorms ? [] : store.storms?.value.cells ?? []
        let top = store.region.flatMap { ProbSevere.nearby(cells, to: $0.point, within: 60).first }
        let sunset = store.region.flatMap { SunTimes.nextSunset(after: now, at: $0.point, timeZone: store.timeZone) }
        let wait = LightningSafety.remaining(since: store.lastStrike, minutes: store.settings.lightningMinutes, now: now)
        return Glance.readouts(ob: near?.ob, obMiles: near?.miles, kinematics: kin, sbCAPE: sb, nearest: top,
                               sunset: sunset, now: now, lightningRemaining: wait)
    }
}

struct BigReadout: View {
    let readout: GlanceReadout

    private var tint: Color {
        switch readout.tone {
        case .danger: return .red
        case .caution: return .orange
        case .good: return .green
        case .normal: return .primary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(readout.label).font(.title3.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            Text(readout.value)
                .font(.system(size: 84, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.3)
            if let d = readout.detail {
                Text(d).font(.title3).lineLimit(2).minimumScaleFactor(0.6)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemBackground)))
        .accessibilityElement(children: .combine)
    }
}
