import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore
import PlacesCore

/// Chase › Places: the closest gas, hail cover, sturdy buildings and viewpoints, and your pull-off spots.
struct PlacesView: View {
    enum Page: String, CaseIterable, Identifiable {
        case gas = "Gas", cover = "Hail cover", sturdy = "Sturdy buildings", views = "Viewpoints", spots = "My spots"
        var id: String { rawValue }
    }

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = PlacesCenter.shared
    @State private var page = Page.gas

    private var s: PlacesSettings { services.chase.module(PlacesSettings.self) }
    private var store: PlacesStore { center.store }

    var body: some View {
        NavigationStack {
            // Open and closed follow the clock.
            TimelineView(.periodic(from: .now, by: 30)) { time in
                List {
                    Section {
                        Picker("Show", selection: $page) { ForEach(Page.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.menu)
                            .font(.headline)
                            .frame(minHeight: 44)
                    } footer: {
                        Text(dataText)
                    }
                    if let p = store.mine.problem {
                        Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if center.saveFailed {
                        Label("Your last change couldn't be saved. Is the iPad's storage full?", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                    content(now: time.date)
                }
            }
            .navigationTitle("Places")
            .toolbar {
                NavigationLink { PlacesSettingsView() } label: { Label("Filters and settings", systemImage: "slider.horizontal.3") }
            }
        }
    }

    private var dataText: String {
        guard !center.versions.isEmpty else {
            return center.loaded ? "No places files on this iPad yet. Get them on Wi-Fi: Map tab › Offline maps (the down-arrow button) › Places." : "Reading the places files…"
        }
        return "On this iPad: " + center.versions.sorted { $0.key < $1.key }.map { "\($0.key) (data from \($0.value))" }.joined(separator: ", ")
            + ". Other states show nothing."
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if page == .spots {
            spotsSections
        } else if let you = model.youPoint {
            switch page {
            case .gas: gasSections(you, now)
            case .cover: coverSections(you, now)
            case .sturdy: sturdySection(you, now)
            default: viewsSection(you)
            }
        } else {
            ContentUnavailableView("No position yet", systemImage: "location.slash", description: Text("Turn on location to see what's close."))
        }
    }

    // MARK: Gas

    @ViewBuilder
    private func gasSections(_ you: GeoPoint, _ now: Date) -> some View {
        let near = store.nearest(to: you, count: 15) { $0.kind == .gas && store.shows($0, now: now, settings: s) && store.mine.mark($0.id)?.tags.contains(.closed) != true }
        Section {
            if near.isEmpty { Text("No gas stations found within 100 miles with these filters.").foregroundStyle(.secondary) }
            ForEach(near) { n in
                NavigationLink { StationMarkView(station: n.item) } label: {
                    row(title: n.item.titleAndTown, detail: "\(PlaceCards.openText(n.item, now: now)) · Pay at pump: \(PayAtPump.of(n.item, mark: store.mine.mark(n.item.id)).text)",
                        miles: n.miles, bearing: n.bearing, icon: "fuelpump.fill", color: openColor(n.item, now))
                }
            }
        } header: {
            Text("Closest gas, straight line")
        } footer: {
            if near.contains(where: { OpeningHours.holiday(on: now, timeZone: $0.item.timeZone) != nil }) {
                Text("It's a holiday: hours may be different today.")
            }
        }
        Section {
            Button {
                center.change { $0.filledUp = Date() }
            } label: {
                Label("I just filled up", systemImage: "fuelpump.circle").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            let _ = center.revision
            if let t = store.mine.contents.filledUp {
                Text("Last fill-up: \(t.ago)\(now.timeIntervalSince(t) < LastGas.fillUpLasts ? "" : ". Too long ago to use; tap again next time.")").foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.tankRangeMiles > 0
                 ? "Used with your tank range (\(Int(s.tankRangeMiles)) miles) to warn when the next gas is past what's left. Miles come from the GPS track, which only records while the radio's power button is on: driving with it off isn't counted, so you may have less left. A fill-up counts for three days."
                 : "To be warned when the next gas is past your range, set how far a full tank goes: the slider button at the top right.")
        }
    }

    private func openColor(_ p: PlaceItem, _ now: Date) -> Color {
        guard let st = p.openState(at: now) else { return .gray }
        return st.isOpen ? .green : .red
    }

    // MARK: Cover and buildings

    @ViewBuilder
    private func coverSections(_ you: GeoPoint, _ now: Date) -> some View {
        let near = store.nearest(to: you, count: 20) { store.showsAsCover($0, now: now, settings: s) }
        Section {
            if near.isEmpty { Text("No hail cover found within 100 miles with these filters.").foregroundStyle(.secondary) }
            ForEach(near) { n in
                Button { center.showOnMap(n.item.point, layer: PlacesInfo.shelter) } label: {
                    row(title: n.item.titleAndTown,
                        detail: "\(n.item.kind == .gas ? (n.item.cn == 1 ? "Gas canopy" : "Gas canopy likely") : n.item.what) · \(PlaceCards.openText(n.item, now: now))\nClearance \(Clearance.check(n.item.clearanceFeet, truckInches: s.truckHeightInches).text(truckInches: s.truckHeightInches))\((n.item.ac ?? PlaceCards.accessNote(n.item)).map { "\n" + $0 } ?? "")",
                        miles: n.miles, bearing: n.bearing, icon: PlaceCards.coverSymbol(n.item.kind), color: clearanceColor(n.item))
                }
                .foregroundStyle(.primary)
            }
        } header: {
            Text("Closest hail cover, straight line")
        } footer: {
            Text("\(PlacesInfo.overpassNote) Tap a row to see it on the map.")
        }
    }

    private func clearanceColor(_ p: PlaceItem) -> Color {
        switch Clearance.check(p.clearanceFeet, truckInches: s.truckHeightInches) {
        case .fits: return .green
        case .tight: return .orange
        case .tooLow: return .red
        case .unknown: return .gray
        }
    }

    private func sturdySection(_ you: GeoPoint, _ now: Date) -> some View {
        Section {
            ForEach(store.nearest(to: you, count: 15) { $0.kind?.isSturdy == true }) { n in
                Button { center.showOnMap(n.item.point, layer: PlacesInfo.shelter) } label: {
                    row(title: n.item.titleAndTown, detail: "\(n.item.what) · \(PlaceCards.openText(n.item, now: now))", miles: n.miles, bearing: n.bearing,
                        icon: PlaceCards.coverSymbol(n.item.kind), color: .purple)
                }
                .foregroundStyle(.primary)
            }
        } header: {
            Text("Closest sturdy buildings, straight line")
        } footer: {
            Text("A last choice in a tornado if you can't drive out of its way. They may be locked. Inside: lowest floor, a small room in the middle, away from windows.")
        }
    }

    // MARK: Viewpoints

    private func viewsSection(_ you: GeoPoint) -> some View {
        let dir = s.viewDirection
        let near = store.spots.lazy
            .filter { abs($0.point.lat - you.lat) < 0.6 && abs($0.point.lon - you.lon) < 0.9 }
            .map { spot -> (spot: ViewSpot, miles: Double, see: Int) in
                let see = dir >= 0 ? ViewSpot.toward(dir, spot.miles) : (0..<8).map { ViewSpot.toward($0 * 2, spot.miles) }.max() ?? 0
                return (spot, Geo.distanceMiles(you, spot.point), see)
            }
            .filter { $0.see >= s.viewMinMiles }.sorted { $0.miles < $1.miles }.prefix(20)
        return Section {
            ViewDirectionPicker(direction: services.binding(PlacesSettings.self).viewDirection)
            if near.isEmpty { Text("No viewpoints within about 40 miles that see at least \(s.viewMinMiles) miles that way.").foregroundStyle(.secondary) }
            ForEach(Array(near), id: \.spot.id) { n in
                Button { center.showOnMap(n.spot.point, layer: PlacesInfo.viewpoints) } label: {
                    row(title: n.spot.road.isEmpty ? "Road with no name" : n.spot.road,
                        detail: "\(ViewSpot.grade(n.see))\(dir >= 0 ? " to the \(Compass.name(for: Double(dir) * 22.5))" : " in its best direction"), \(n.see) mi",
                        miles: n.miles, bearing: Geo.bearing(from: you, to: n.spot.point), icon: "binoculars.fill", color: n.see >= 15 ? .blue : .green)
                }
                .foregroundStyle(.primary)
            }
        } header: {
            Text("Closest viewpoints")
        } footer: {
            Text("Pick where the storm is. Worked out from ground height and trees, not visited: newer trees and buildings can block a view.")
        }
    }

    // MARK: My spots

    @ViewBuilder
    private var spotsSections: some View {
        let _ = center.revision
        let mine = store.mine.contents
        Section {
            if let you = model.livePoint {
                NavigationLink { PullOffEditView(spot: PullOff(point: you), isNew: true) } label: {
                    Label("Save where I am now", systemImage: "plus.circle.fill").font(.headline).frame(minHeight: 44)
                }
            } else {
                Text("No live position, so this spot can't be saved. You can still save a viewpoint: tap one on the map, then Save as a pull-off.").foregroundStyle(.secondary)
            }
        }
        Section("My pull-off spots") {
            if mine.pullOffs.isEmpty { Text("None yet.").foregroundStyle(.secondary) }
            ForEach(mine.pullOffs.sorted { $0.created > $1.created }) { p in
                NavigationLink { PullOffEditView(spot: p, isNew: false) } label: {
                    row(title: p.title, detail: [p.kind.title, p.note].filter { !$0.isEmpty }.joined(separator: " · "), miles: model.youPoint.map { Geo.distanceMiles($0, p.point) },
                        bearing: model.youPoint.map { Geo.bearing(from: $0, to: p.point) } ?? 0, icon: "parkingsign", color: .blue)
                }
            }
        }
        if !mine.stations.isEmpty {
            Section("Stations I marked") {
                ForEach(mine.stations.sorted { $0.value.updated > $1.value.updated }, id: \.key) { id, m in
                    let detail = m.tags.map(\.title).sorted().joined(separator: ", ")
                    if let st = store.item(id) {
                        NavigationLink { StationMarkView(station: st) } label: {
                            row(title: m.name, detail: detail, miles: nil, bearing: 0, icon: "fuelpump.fill", color: .gray)
                        }
                    } else {
                        row(title: m.name, detail: detail + " · not in the current data", miles: nil, bearing: 0, icon: "fuelpump.fill", color: .gray)
                    }
                }
            }
        }
        if !mine.pullOffs.isEmpty || !mine.stations.isEmpty { ExportMyPlacesRow(revision: center.revision) }
    }

    private func row(title: String, detail: String, miles: Double?, bearing: Double, icon: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.white).frame(width: 36, height: 36).background(color, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let miles {
                Text("\(AheadOfMe.shortDistance(miles)) \(Compass.abbreviation(for: bearing))").font(.headline).monospacedDigit()
            }
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// Shares your marks and spots as a chase export file (the PC tools read the same format). Photos aren't in it.
struct ExportMyPlacesRow: View {
    let revision: Int
    @State private var file: URL?

    var body: some View {
        Section {
            if let file {
                ShareLink(item: file) { Label("Share my spots and marks", systemImage: "square.and.arrow.up").frame(minHeight: 44) }
            }
        } footer: {
            Text("A chase data file with your pull-off spots and station marks. Photos stay on the iPad.")
        }
        .task(id: revision) {
            let export = PlacesStore.shared.mine.export(app: "Ultimate Chase")
            file = (try? ExportKit.json(export)).flatMap { Storage.exportFile($0, name: "my-places.json") }
        }
    }
}

/// Where the storm is: any, or one of eight directions.
struct ViewDirectionPicker: View {
    @Binding var direction: Int

    var body: some View {
        Picker("Look toward", selection: $direction) {
            Text("Any direction").tag(-1)
            ForEach(0..<8, id: \.self) { k in Text(Compass.name(for: Double(k) * 45).capitalized).tag(k * 2) }
        }
        .frame(minHeight: 44)
    }
}

/// A gas station with your marks.
struct StationMarkView: View {
    let station: PlaceItem
    @ObservedObject private var center = PlacesCenter.shared
    @Environment(\.openURL) private var openURL
    @State private var note = ""
    @State private var noteLoaded = false

    private var mark: StationMark? { center.store.mine.mark(station.id) }

    var body: some View {
        let _ = center.revision
        let card = PlaceCards.gas(station, mark: mark)
        Form {
            Section {
                ForEach(card.rows, id: \.self) { r in LabeledContent(r.label, value: r.value) }
            } header: {
                Text([station.title, station.t].compactMap { $0 }.joined(separator: " · "))
            }
            Section {
                ForEach(StationMark.Tag.allCases) { t in
                    let on = mark?.tags.contains(t) == true
                    Button { toggle(t) } label: {
                        HStack {
                            Label(t.title, systemImage: t.systemImage).foregroundStyle(.primary)
                            Spacer()
                            if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                TextField("Note", text: $note, axis: .vertical).onSubmit(saveNote)
            } header: {
                Text("What I know")
            } footer: {
                Text("Your marks beat the data. A station marked closed doesn't count for the last-gas warning.")
            }
            Section {
                Button {
                    if let u = URL(string: "http://maps.apple.com/?daddr=\(station.a),\(station.o)&dirflg=d") { openURL(u) }
                } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond").frame(minHeight: 44) }
                Button { center.showOnMap(station.point, layer: PlacesInfo.gas) } label: { Label("Show on the map", systemImage: "map").frame(minHeight: 44) }
            }
        }
        .navigationTitle(station.title)
        .onAppear {
            guard !noteLoaded else { return }
            noteLoaded = true
            note = mark?.note ?? ""
        }
        .onDisappear(perform: saveNote)
    }

    private func edit(_ body: (inout StationMark) -> Void) {
        var m = mark ?? StationMark(name: station.titleAndTown, point: station.point)
        body(&m)
        m.updated = Date()
        center.change { $0.stations[station.id] = m.tags.isEmpty && m.note.isEmpty ? nil : m }
    }

    private func toggle(_ t: StationMark.Tag) { edit { $0.toggle(t) } }

    private func saveNote() {
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard noteLoaded, n != (mark?.note ?? "") else { return }
        edit { $0.note = n }
    }
}

/// Add or change a pull-off spot.
struct PullOffEditView: View {
    @State var spot: PullOff
    let isNew: Bool
    @ObservedObject private var center = PlacesCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var photoProblem = false

    var body: some View {
        Form {
            Section {
                TextField("Name (optional)", text: $spot.name)
                Picker("Kind", selection: $spot.kind) { ForEach(PullOff.Kind.allCases) { Text($0.title).tag($0) } }
                TextField("Note: which side, how soft, what you see", text: $spot.note, axis: .vertical)
                LabeledContent("Position", value: String(format: "%.5f, %.5f", spot.lat, spot.lon))
            }
            Section("Photos") {
                PhotoAddButton(title: "Add photos") { data in
                    if let name = PlacesCenter.savePhoto(data) { spot.photos.append(name) } else { photoProblem = true }
                }
                if photoProblem { Text("A photo couldn't be saved.").foregroundStyle(.red) }
                if !spot.photos.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(spot.photos, id: \.self) { name in
                                if let u = PlacesCenter.photoURL(name), let img = UIImage(contentsOfFile: u.path) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 200, height: 150).clipShape(RoundedRectangle(cornerRadius: 10))
                                        .contextMenu { Button("Remove", role: .destructive) { spot.photos.removeAll { $0 == name } } }
                                }
                            }
                        }
                    }
                }
            }
            Section {
                Button(action: save) { Label("Save", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(.borderedProminent)
                if !isNew {
                    Button { center.showOnMap(spot.point, layer: PlacesInfo.pullOffs) } label: { Label("Show on the map", systemImage: "map").frame(minHeight: 44) }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete this spot", systemImage: "trash").frame(minHeight: 44) }
                }
            }
        }
        .navigationTitle(isNew ? "New pull-off spot" : spot.title)
        .confirmationDialog("Delete this spot and its photos?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                center.delete(center.store.mine.contents.pullOffs.first { $0.id == spot.id } ?? spot)
                dismiss()
            }
        }
    }

    private var saved: PullOff? { center.store.mine.contents.pullOffs.first { $0.id == spot.id } }

    private func save() {
        let removed = Set(saved?.photos ?? []).subtracting(spot.photos)
        center.change { c in
            if let i = c.pullOffs.firstIndex(where: { $0.id == spot.id }) { c.pullOffs[i] = spot } else { c.pullOffs.append(spot) }
        }
        guard !center.saveFailed else { return }
        for f in removed { if let u = PlacesCenter.photoURL(f) { try? FileManager.default.removeItem(at: u) } }
        dismiss()
    }
}
