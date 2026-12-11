import SwiftUI
import MapKit
import StormRadioCore
import ChaseKit
import LocalCore

// Spec 01's map engine isn't merged yet, so Local draws its own MapKit maps here. The "local.reports" layer is declared
// in LocalInfo.manifest, and LocalMapLayer.geoJSON gives the map engine its data when it lands.

/// A group with a place, for map content (which can't hold `if` statements).
struct LocalPinItem: Identifiable {
    var cluster: LocalCluster
    var coordinate: CLLocationCoordinate2D
    var id: String { cluster.id }

    static func items(_ clusters: [LocalCluster]) -> [LocalPinItem] {
        clusters.compactMap { c in c.point.map { LocalPinItem(cluster: c, coordinate: $0.coordinate) } }
    }
}

/// A pin for one group.
struct LocalPin: View {
    let cluster: LocalCluster
    var selected = false

    var body: some View {
        let color = LocalStyle.color(cluster.urgency.level)
        ZStack {
            Circle().fill(color).frame(width: selected ? 40 : 30, height: selected ? 40 : 30)
            Image(systemName: LocalStyle.icon(cluster)).font(.system(size: selected ? 18 : 14, weight: .bold)).foregroundStyle(.white)
            if cluster.reports.count > 1 {
                Text("\(cluster.reports.count)")
                    .font(.caption2.bold())
                    .padding(3)
                    .background(.background, in: Circle())
                    .offset(x: 14, y: -14)
            }
        }
        .shadow(radius: 2)
    }
}

/// The local reports on a map (what the Feed › Local list shows, with its filters).
struct LocalMapView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = LocalStore.shared
    var focus: String?
    @State private var selected: String?
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)

    var body: some View {
        let clusters = store.visible(settings: services.chase.module(LocalSettings.self), model: model).filter { $0.point != nil }
        Map(position: $position, selection: $selected) {
            UserAnnotation()
            ForEach(LocalPinItem.items(clusters)) { item in
                Annotation(item.cluster.place?.label ?? item.cluster.primary.source, coordinate: item.coordinate) {
                    LocalPin(cluster: item.cluster, selected: selected == item.id)
                }
                .tag(item.id)
            }
        }
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
        .safeAreaInset(edge: .bottom) {
            if let id = selected, let c = clusters.first(where: { $0.id == id }) {
                NavigationLink { LocalClusterDetailView(clusterID: c.id) } label: {
                    LocalClusterRow(cluster: c, you: model.currentReferencePoint)
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .padding()
                }
                .buttonStyle(.plain)
            } else if clusters.isEmpty {
                Text("No local reports with a place yet")
                    .padding()
                    .background(.regularMaterial, in: Capsule())
                    .padding()
            }
        }
        .navigationTitle("Local reports map")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let focus, let p = clusters.first(where: { $0.id == focus })?.point {
                selected = focus
                position = .region(MKCoordinateRegion(center: p.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000))
            }
        }
    }
}

/// After the chase: scrub through what was reported, when, on a map, with your track.
struct LocalReplayView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = LocalStore.shared
    @State private var day = Date()
    @State private var startHour: Double = 12
    @State private var endHour: Double = 24
    @State private var fraction: Double = 1
    @State private var trail: Double = 0
    @State private var playing = false
    @State private var replay: LocalReplay?
    @State private var track: [TrackPoint] = []
    @State private var selected: String?
    @State private var position: MapCameraPosition = .automatic

    private var start: Date { Calendar.current.startOfDay(for: day).addingTimeInterval(startHour * 3600) }
    private var end: Date { Calendar.current.startOfDay(for: day).addingTimeInterval(endHour * 3600) }

    var body: some View {
        VStack(spacing: 0) {
            map
            controls
                .padding()
                .background(.bar)
        }
        .navigationTitle("Replay")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onChange(of: day) { _, _ in load() }
        .onChange(of: startHour) { _, _ in load() }
        .onChange(of: endHour) { _, _ in load() }
        .task(id: playing) {
            guard playing else { return }
            while playing && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                fraction = min(1, fraction + 0.004)
                if fraction >= 1 { playing = false }
            }
        }
    }

    private var now: Date { replay?.time(at: fraction) ?? end }

    private var map: some View {
        let visible = replay?.visible(at: now, trailMinutes: trail) ?? []
        let path = track.filter { $0.time <= now }.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        let you = path.suffix(1).map { YouPoint(coordinate: $0) }
        return Map(position: $position, selection: $selected) {
            MapPolyline(coordinates: path).stroke(.blue, lineWidth: 4)
            ForEach(you) { p in
                Annotation("You", coordinate: p.coordinate) {
                    Image(systemName: "car.fill").padding(6).background(.blue, in: Circle()).foregroundStyle(.white)
                }
            }
            ForEach(LocalPinItem.items(visible)) { item in
                Annotation(item.cluster.place?.label ?? item.cluster.primary.source, coordinate: item.coordinate) {
                    LocalPin(cluster: item.cluster, selected: selected == item.id)
                }
                .tag(item.id)
            }
        }
        .mapControls { MapCompass(); MapScaleView() }
        .safeAreaInset(edge: .bottom) {
            if let id = selected, let c = visible.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(c.firstAt.formatted(date: .omitted, time: .shortened)) · \(c.sources.joined(separator: ", "))")
                        .font(.caption.bold())
                    Text(c.primary.text).font(.callout).lineLimit(4)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding()
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DatePicker("Day", selection: $day, displayedComponents: .date).labelsHidden()
                Stepper("From \(Int(startHour)):00", value: $startHour, in: 0...23).fixedSize()
                Stepper("to \(Int(endHour)):00", value: $endHour, in: 1...30).fixedSize()
            }
            .font(.subheadline)
            histogram
            HStack(spacing: 12) {
                Button { if fraction >= 1 { fraction = 0 }; playing.toggle() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 48, height: 44)
                }
                .buttonStyle(.borderedProminent)
                Slider(value: $fraction, in: 0...1)
                Text(now.formatted(date: .omitted, time: .shortened)).font(.headline.monospacedDigit()).frame(minWidth: 80)
            }
            Picker("Show", selection: $trail) {
                Text("Everything so far").tag(0.0)
                Text("Last 30 min").tag(30.0)
                Text("Last 60 min").tag(60.0)
            }
            .pickerStyle(.segmented)
            Text("\(replay?.clusters.count ?? 0) reported items, \(track.count) track points")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var histogram: some View {
        let bars = replay?.histogram(buckets: 48) ?? []
        let top = max(1, bars.map(\.count).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 1) {
            ForEach(Array(bars.enumerated()), id: \.offset) { _, b in
                Rectangle()
                    .fill(b.count == 0 ? Color.secondary.opacity(0.15) : LocalStyle.color(b.urgency))
                    .frame(height: 4 + 30 * CGFloat(b.count) / CGFloat(top))
            }
        }
        .frame(height: 34)
    }

    private func load() {
        if endHour <= startHour { endHour = min(30, startHour + 1) }
        let reports = store.history.reports(from: start, to: end)
        replay = LocalReplay(reports: reports, start: start, end: end,
                             merger: services.chase.module(LocalSettings.self).merger)
        track = services.track.points(from: start, to: end)
        fraction = 1
        var coords = (replay?.clusters.compactMap(\.point) ?? []).map(\.coordinate)
        coords += track.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        if let r = Self.region(coords) { position = .region(r) }
    }

    struct YouPoint: Identifiable {
        var coordinate: CLLocationCoordinate2D
        var id: String { "you" }
    }

    static func region(_ coords: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard let first = coords.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for c in coords {
            minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude); maxLon = max(maxLon, c.longitude)
        }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(0.2, (maxLat - minLat) * 1.3), longitudeDelta: max(0.2, (maxLon - minLon) * 1.3)))
    }
}
