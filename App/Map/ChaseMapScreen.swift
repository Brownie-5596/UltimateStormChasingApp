import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore

/// The Map tab: MapLibre map with big buttons on the right (layers, follow, north up, storm, offline maps),
/// driving alerts at the bottom and a card sheet for anything tapped.
struct ChaseMapScreen: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @StateObject private var map = MapController()
    @ObservedObject private var driving = DrivingAlertMonitor.shared
    @ObservedObject private var downloads = LayerDownloadCenter.shared
    @ObservedObject private var mapAlerts = MapAlertsCenter.shared
    @Environment(\.openURL) private var openURL
    @State private var showLayers = false
    @State private var showDownloads = false
    /// A card button's screen, from the floating card.
    @State private var cardRoute: MapRoute?

    /// One card and no alerts: it floats over the map instead of a sheet.
    private func floats(_ r: MapTapResult) -> Bool { !r.hasAlerts && r.cards.count == 1 }

    private var glance: Bool { services.chase.display.glanceMode }
    private var buttonSize: CGFloat { glance ? 64 : 52 }

    private var chasersOn: Bool {
        services.chase.module(MapSettings.self).isVisible(MapEngineInfo.layer(MapEngineInfo.chasers), profile: model.settings.activeProfileID)
    }

    var body: some View {
        ZStack {
            MapLibreView(controller: map)
                .ignoresSafeArea(.container, edges: .horizontal)
            VStack(spacing: 8) {
                topBanners
                Spacer()
                if let r = map.tapResult, floats(r) {
                    MapFloatingCard(result: r,
                                    onAction: { action, card in
                                        MapActions.perform(action, card: card, openURL: openURL) { cardRoute = MapRoute($0) }
                                    },
                                    onScanners: { map.tapResult?.cards = [] },
                                    onClose: { map.tapResult = nil })
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, buttonSize + 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if let alert = driving.current { drivingBanner(alert) }
                HStack {
                    PositionStatusView(compact: true)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            HStack {
                Spacer()
                buttons
            }
            .padding(.trailing, 10)
            .padding(.top, 10)
        }
        .animation(.easeOut(duration: 0.2), value: map.tapResult?.id)
        .sheet(item: Binding(get: { map.tapResult.flatMap { floats($0) ? nil : $0 } },
                             set: { if $0 == nil, let r = map.tapResult, !floats(r) { map.tapResult = nil } })) { result in
            MapTapSheet(result: result)
                .environmentObject(model)
                .environmentObject(services)
                .presentationDetents(!result.hasAlerts && result.cards.isEmpty ? [.height(300), .medium, .large] : [.medium, .large])
        }
        .sheet(item: $cardRoute) { r in
            NavigationStack {
                MapRouteView(route: r.route)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { cardRoute = nil } }
                    }
            }
            .environmentObject(model)
            .environmentObject(services)
        }
        .onAppear {
            MapAlertsCenter.shared.mapAppeared()
            MapReportsCenter.shared.mapAppeared()
            model.location.want("map")
        }
        .onDisappear {
            MapAlertsCenter.shared.mapDisappeared()
            MapReportsCenter.shared.mapDisappeared()
            model.location.unwant("map")
        }
        .sheet(item: Binding(get: { map.chaserSheet.map(MapRoute.init) }, set: { map.chaserSheet = $0?.route })) { ref in
            NavigationStack { ChaserDetailView(chaserID: ref.route) }
                .environmentObject(model)
                .environmentObject(services)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showLayers) {
            MapLayerMenu()
                .environmentObject(model)
                .environmentObject(services)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showDownloads) {
            NavigationStack {
                MapDownloadsView(controller: map)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showDownloads = false } }
                    }
            }
            .environmentObject(model)
            .environmentObject(services)
        }
        .task(id: chasersOn) {
            // Chaser positions only while this map shows them (every 2 min, 5 with Data Saver), like the old map.
            guard chasersOn else { return }
            model.mapChasersVisible = true
            defer { model.mapChasersVisible = false }
            while !Task.isCancelled {
                await model.refreshChaserPositions()
                try? await Task.sleep(nanoseconds: UInt64(model.savingData ? 300 : 120) * 1_000_000_000)
            }
        }
    }

    // MARK: Buttons

    private var buttons: some View {
        VStack(spacing: 10) {
            mapButton("Layers", systemImage: "square.3.layers.3d") { showLayers = true }
            mapButton(map.followMode.title, systemImage: map.followMode.systemImage, active: map.followMode != .off) {
                map.cycleFollow()
            }
            mapButton("North up", systemImage: "location.north.line", active: abs(map.direction) > 1) { map.northUp() }
                .rotationEffect(.degrees(-map.direction))
            mapButton("Where am I relative to the storm", systemImage: "scope") { map.showStormRelative() }
            mapButton("Offline maps", systemImage: downloads.updatesAvailable > 0 ? "arrow.down.circle.fill" : "arrow.down.circle",
                      active: downloads.updatesAvailable > 0) { showDownloads = true }
            Spacer()
        }
    }

    private func mapButton(_ label: String, systemImage: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: buttonSize * 0.42, weight: .semibold))
                .frame(width: buttonSize, height: buttonSize)
                .foregroundStyle(active ? Color.white : Color.primary)
                .background(active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Banners

    @ViewBuilder
    private var topBanners: some View {
        VStack(spacing: 8) {
            if !model.network.connected {
                banner(systemImage: "wifi.slash", text: "No signal: showing downloaded maps and saved imagery.", color: .orange)
            }
            if let text = map.relativeText {
                banner(systemImage: "scope", text: text, color: .red) { map.relativeText = nil }
            }
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                if let text = mapAlerts.staleText(now: ctx.date) {
                    banner(systemImage: "clock.badge.exclamationmark", text: text, color: .orange)
                }
                if let text = HazardsCenter.shared.mapBanner(now: ctx.date) {
                    banner(systemImage: "road.lanes", text: text, color: .orange)
                }
            }
            if map.loadingSharper {
                banner(systemImage: "photo", text: "Loading sharper photos…", color: .secondary)
            }
            if let err = map.loadError {
                banner(systemImage: "exclamationmark.triangle", text: "The map didn't load: \(err)", color: .yellow)
            }
        }
        .padding(.trailing, buttonSize + 12)
        .frame(maxWidth: 700)
    }

    private func banner(systemImage: String, text: String, color: Color, close: (() -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(color).font(glance ? .title2 : .headline)
            Text(text).font(glance ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let close {
                Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Close")
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func drivingBanner(_ a: DrivingAlert) -> some View {
        HStack(spacing: 12) {
            Image(systemName: a.systemImage)
                .font(glance ? .title : .title2)
                .foregroundStyle(.white)
                .frame(width: glance ? 56 : 44, height: glance ? 56 : 44)
                .background(Color(mapHex: a.color), in: Circle())
            Text(a.title)
                .font(glance ? .title2.weight(.bold) : .headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { driving.dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44) }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(maxWidth: 700)
        .padding(.bottom, 24)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// A card button's destination.
struct MapRoute: Identifiable, Hashable {
    let route: String
    var id: String { route }
    init(_ route: String) { self.route = route }
}
