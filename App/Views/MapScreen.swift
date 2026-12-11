import SwiftUI
import MapKit
import StormRadioCore

extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    init(_ c: CLLocationCoordinate2D) { self.init(lat: c.latitude, lon: c.longitude) }
}

/// Map of active alerts, storm reports, mesoscale discussions and your monitoring area.
struct MapScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selected: [ActiveAlertInfo] = []
    @State private var showSheet = false
    @State private var tappedCounty: County?
    @State private var tapScanners = true
    @State private var showChasers = true
    @State private var chaserSheet: String?
    @State private var showReports = true
    @State private var showMDs = true
    @State private var showOutOfRange = true

    private var alerts: [ActiveAlertInfo] {
        model.activeAlerts.filter { ($0.inRange || showOutOfRange) && $0.alert.geometry != nil }.prefix(150).map { $0 }
    }

    var body: some View {
        NavigationStack {
            MapReader { proxy in
                Map(position: $camera) {
                    UserAnnotation()
                    areaContent
                    ForEach(alerts) { info in
                        let color = Theme.color(forEvent: info.alert.event)
                        ForEach(Array((info.alert.geometry?.polygons ?? []).enumerated()), id: \.offset) { _, poly in
                            MapPolygon(coordinates: poly.outer.map { $0.coordinate })
                                .foregroundStyle(color.opacity(info.inRange ? 0.25 : 0.10))
                                .stroke(color, lineWidth: info.inRange ? 2 : 1)
                        }
                    }
                    if showMDs {
                        ForEach(model.mds.filter { Date().timeIntervalSince($0.issued) < 4 * 3600 && $0.polygon.count >= 3 }) { md in
                            MapPolyline(coordinates: (md.polygon + [md.polygon[0]]).map { $0.coordinate })
                                .stroke(.blue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            if let c = md.shape.flatMap(Geo.centroid) {
                                Annotation("MD \(md.number)", coordinate: c.coordinate) {
                                    Image(systemName: "doc.text.magnifyingglass")
                                        .padding(4).background(.blue.opacity(0.8), in: Circle()).foregroundStyle(.white)
                                }
                            }
                        }
                    }
                    if showChasers { chaserContent }
                    if showReports {
                        ForEach(model.reports.prefix(200)) { r in
                            Annotation(r.category.label, coordinate: r.point.coordinate) {
                                Image(systemName: Theme.icon(forReport: r.category))
                                    .font(.caption)
                                    .padding(5)
                                    .background(Theme.color(forReport: r.category), in: Circle())
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                }
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                    MapScaleView()
                }
                .onTapGesture { pt in
                    guard let c = proxy.convert(pt, from: .local) else { return }
                    let p = GeoPoint(c)
                    selected = model.activeAlerts.filter { $0.alert.geometry.map { Geo.contains($0, p) } ?? false }
                    tappedCounty = tapScanners ? CountyDirectory.nearest(to: p) : nil
                    showSheet = !selected.isEmpty || tappedCounty != nil
                    if tapScanners {
                        // The closest county center can be wrong near a border; ask the NWS which county this is.
                        Task { if let exact = await model.county(at: p) { tappedCounty = exact } }
                    }
                }
            }
            .navigationTitle("Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Storm reports", isOn: $showReports)
                        Toggle("Mesoscale discussions", isOn: $showMDs)
                        Toggle("Alerts outside my distances", isOn: $showOutOfRange)
                        Toggle("Tap for scanners", isOn: $tapScanners)
                        Toggle("Chasers & spotters", isOn: $showChasers)
                    } label: { Image(systemName: "square.3.layers.3d") }
                }
            }
            .sheet(isPresented: $showSheet) {
                NavigationStack {
                    List {
                        if !selected.isEmpty {
                            Section("Alerts here") {
                                ForEach(selected) { info in
                                    NavigationLink { AlertDetailView(info: info) } label: { AlertRow(info: info) }
                                }
                            }
                        }
                        if let c = tappedCounty {
                            Section {
                                CountyScannerRow(county: c, detail: "Scanners here")
                                let others = selected.flatMap { CountyDirectory.counties(for: $0.alert) }
                                    .reduce(into: [County]()) { out, x in if x != c && !out.contains(x) { out.append(x) } }
                                ForEach(others.prefix(6)) { x in CountyScannerRow(county: x, detail: "In this alert") }
                            } header: {
                                Text("Scanners")
                            } footer: {
                                Text("Turn this off with the layers button.")
                            }
                        }
                    }
                    .navigationTitle(selected.isEmpty ? (tappedCounty?.displayName ?? "Here") : "Here")
                    .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents(selected.isEmpty ? [.height(220), .medium] : [.medium, .large])
            }
            .sheet(item: Binding(get: { chaserSheet.map { ChaserRef(id: $0) } }, set: { chaserSheet = $0?.id })) { ref in
                NavigationStack { ChaserDetailView(chaserID: ref.id) }
                    .presentationDetents([.medium, .large])
            }
            .task(id: showChasers) {
                // Chaser positions only while this map shows them (every 2 min, 5 with Data Saver).
                guard showChasers else { return }
                model.mapChasersVisible = true
                defer { model.mapChasersVisible = false }
                while !Task.isCancelled {
                    await model.refreshChaserPositions()
                    try? await Task.sleep(nanoseconds: UInt64(model.savingData ? 300 : 120) * 1_000_000_000)
                }
            }
        }
    }

    /// Chasers you follow (where they share their position) and other SpotterNetwork spotters nearby.
    @MapContentBuilder
    private var chaserContent: some MapContent {
        let followed = model.chaserStates.filter { $0.position != nil }
        let followedNames = Set(followed.compactMap { $0.position?.name })
        let ref = model.currentReferencePoint
        let radius = model.settings.general.chasers.spotterRadiusMiles
        let others = model.settings.general.chasers.showSpotters ? model.spotters.filter { s in
            !followedNames.contains(s.name) && (s.time.map { Date().timeIntervalSince($0) < 6 * 3600 } ?? false)
                && (ref.map { Geo.distanceMiles($0, s.point) <= radius } ?? false)
        }.prefix(200).map { $0 } : []
        ForEach(others) { s in
            Annotation(s.hasStream ? s.name : "", coordinate: s.point.coordinate) {
                Circle()
                    .fill(s.hasStream ? Color.red : Color.cyan)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(.white, lineWidth: 1))
            }
        }
        ForEach(followed) { st in
            if let p = st.position {
                Annotation(st.chaser.name, coordinate: p.point.coordinate) {
                    Button { chaserSheet = st.chaser.id } label: {
                        Image(systemName: st.live != nil ? "video.circle.fill" : "person.crop.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white, st.live != nil ? Color.red : Color.blue)
                    }
                }
            }
        }
    }

    @MapContentBuilder
    private var areaContent: some MapContent {
        let loc = model.profile.location
        if loc.areaMode == .polygon, loc.polygon.count >= 3 {
            MapPolyline(coordinates: (loc.polygon + [loc.polygon[0]]).map { $0.coordinate })
                .stroke(.white, style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
        } else if let ref = model.currentReferencePoint {
            MapCircle(center: ref.coordinate, radius: loc.radiusMiles * 1609.344)
                .foregroundStyle(.clear)
                .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        }
        if loc.mode == .fixed, let p = loc.fixedPoint {
            Annotation(loc.fixedName.isEmpty ? "Fixed point" : loc.fixedName, coordinate: p.coordinate) {
                Image(systemName: "mappin.circle.fill").font(.title2).foregroundStyle(.red)
            }
        }
    }
}

/// Identifies a chaser for a sheet.
private struct ChaserRef: Identifiable {
    let id: String
}
