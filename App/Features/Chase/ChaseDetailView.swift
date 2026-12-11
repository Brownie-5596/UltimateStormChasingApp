import SwiftUI
import MapKit
import StormRadioCore
import ChaseKit
import ChaseLogCore

/// One chase: summary, map, warnings you were inside, reports, journal, outcome, photos, costs, Kestrel, marks and exports.
struct ChaseDetailView: View {
    let chaseID: String
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var log = ChaseLog.shared
    @State private var sheet: Sheet?
    @State private var confirmDelete = false
    @State private var confirmEnd = false
    @State private var newTag = ""
    @State private var editingMark: ChaseMark?
    @Environment(\.dismiss) private var dismiss

    enum Sheet: Identifiable {
        case journal, kestrel(KestrelReading?), fuel(FuelFill?), expense(ChaseExpense?)
        var id: String {
            switch self {
            case .journal: return "journal"
            case .kestrel(let k): return "k" + (k?.id ?? "new")
            case .fuel(let f): return "f" + (f?.id ?? "new")
            case .expense(let x): return "x" + (x?.id ?? "new")
            }
        }
    }

    var body: some View {
        Group {
            if let c = log.chase(chaseID) {
                content(c)
            } else {
                ContentUnavailableView("Chase not found", systemImage: "questionmark.folder")
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .journal: JournalEntrySheet(chaseID: chaseID)
            case .kestrel(let k): KestrelEntrySheet(chaseID: chaseID, existing: k)
            case .fuel(let f): FuelEntrySheet(chaseID: chaseID, existing: f)
            case .expense(let x): ExpenseEntrySheet(chaseID: chaseID, existing: x)
            }
        }
        .sheet(item: $editingMark) { m in MarkEditSheet(mark: m) }
    }

    private func content(_ c: ChaseRecord) -> some View {
        let binding = log.binding(chaseID)
        return Form {
            Section {
                TextField("Title", text: binding.title).font(.title3.bold())
                LabeledContent("Started", value: c.start.formatted(date: .abbreviated, time: .shortened))
                if let end = c.end {
                    LabeledContent("Ended", value: end.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Button("End this chase", systemImage: "flag.checkered") { confirmEnd = true }
                }
            }
            summarySection(c)
            Section("Map") {
                ChaseMapView(chase: c, marks: log.marks(in: c))
                    .frame(height: 360)
                    .listRowInsets(EdgeInsets())
            }
            warningsSection(c)
            reportsSection(c)
            outcomeSection(c, binding)
            Section("Decision journal") {
                NavigationLink { DecisionJournalView(chaseID: chaseID) } label: {
                    VStack(alignment: .leading) {
                        Text(c.journal.target.isEmpty ? "Target, reasoning, lessons" : c.journal.target)
                        if !c.journalEntries.isEmpty {
                            Text("\(c.journalEntries.count) note\(c.journalEntries.count == 1 ? "" : "s") during the chase")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Add a note", systemImage: "square.and.pencil") { sheet = .journal }
            }
            Section("Photos") {
                if !c.photos.isEmpty {
                    PhotoStrip(photos: c.photos) { p in log.removePhoto(p, from: chaseID) }
                }
                PhotoAddButton { data in log.addPhoto(data, to: chaseID) }
            }
            costsSection(c)
            kestrelSection(c)
            marksSection(c)
            let recs = log.recoveries.filter { $0.chaseID == c.id }
            if !recs.isEmpty {
                Section("Recoveries") {
                    ForEach(recs) { r in
                        NavigationLink { RecoveryEditView(recoveryID: r.id) } label: { RecoveryRow(r: r) }
                    }
                }
            }
            Section {
                ExportButtons(label: "Export this chase") { log.exportFiles(chaseID) }
            } header: {
                Text("Export")
            } footer: {
                Text("GPX for maps, JSON with everything (the media tools and the season files read it), and CSV tables for spreadsheets.")
            }
            Section {
                Button("Delete chase", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } footer: {
                Text("Deleting a chase keeps the GPS track and marks; only this log entry goes.")
            }
        }
        .navigationTitle(c.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if c.summary == nil || c.isOpen { log.refreshSummary(chaseID) } }
        .confirmationDialog("Delete this chase?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { log.delete(c); dismiss() }
        }
        .confirmationDialog("End this chase?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End chase") { log.endChase() }
        }
    }

    // MARK: Summary

    @ViewBuilder private func summarySection(_ c: ChaseRecord) -> some View {
        Section {
            if let s = c.summary {
                StatGrid(minWidth: 120) {
                    StatTile(value: Fmt.number(s.miles, digits: 0), caption: "miles")
                    StatTile(value: ChaseStats.durationText(seconds: s.hours * 3600), caption: "total time")
                    StatTile(value: ChaseStats.durationText(seconds: s.drivingHours * 3600), caption: "driving")
                    StatTile(value: s.maxMph.map { Fmt.number($0, digits: 0) } ?? "–", caption: "top mph")
                    StatTile(value: "\(s.counties.count)", caption: "counties")
                    StatTile(value: s.states.isEmpty ? "–" : s.states.joined(separator: " "), caption: "states")
                    if let far = s.maxMilesFromHome {
                        StatTile(value: Fmt.number(far, digits: 0), caption: "mi from \(s.homeName ?? "home")")
                    }
                    StatTile(value: "\(s.warningsInside.count)", caption: "warnings inside",
                             tint: s.tornadoWarnings.isEmpty ? .primary : .red)
                    StatTile(value: "\(s.stops)", caption: "stops")
                    if let sunset = s.sunset { StatTile(value: sunset.chaseLogClock, caption: "sunset") }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                if !s.counties.isEmpty {
                    DisclosureGroup("Counties (\(s.counties.count))") {
                        Text(s.counties.joined(separator: " · ")).font(.callout)
                    }
                }
            } else if log.summaryRefreshing {
                ProgressView("Working out the summary…")
            } else {
                Text("No summary yet.").foregroundStyle(.secondary)
            }
            Button("Recalculate from the track", systemImage: "arrow.clockwise") { log.refreshSummary(chaseID) }
                .disabled(log.summaryRefreshing)
        } header: {
            Text("Summary")
        } footer: {
            if let s = c.summary, s.pointCount == 0 {
                Text("No GPS track for this chase. The track records while monitoring is on.")
            }
        }
    }

    // MARK: Warnings and reports

    @ViewBuilder private func warningsSection(_ c: ChaseRecord) -> some View {
        let inside = c.summary?.warningsInside ?? []
        Section {
            if inside.isEmpty {
                Text(c.warnings.isEmpty ? "No warnings were saved during this chase." : "You weren't inside any of the \(c.warnings.count) warning versions saved.")
                    .foregroundStyle(.secondary)
            }
            ForEach(inside) { w in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Image(systemName: w.event.contains("Tornado") ? "tornado" : "cloud.bolt.fill")
                            .foregroundStyle(ChaseMapView.color(for: w.event))
                        Text(w.event).font(.headline)
                        if w.emergency { Text("EMERGENCY").font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 4).background(.purple) }
                        else if w.pds { Text("PDS").font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 4).background(.red) }
                    }
                    Text("\(w.minutes) min inside · \(w.firstInside.chaseLogClock)–\(w.lastInside.chaseLogClock)\(w.office.map { " · \($0)" } ?? "")")
                        .font(.callout).foregroundStyle(.secondary)
                    let tags = [w.tornadoDetection, w.damageTag, w.maxHailInches.map { "\(Fmt.number($0, digits: 2))\" hail" },
                                w.maxWindMPH.map { "\($0) mph" }].compactMap { $0 }
                    if !tags.isEmpty { Text(tags.joined(separator: " · ")).font(.caption) }
                }
            }
        } header: {
            Text("Warnings you were inside")
        } footer: {
            Text("Worked out from your GPS track and each warning's polygon (all its updates) saved while the chase was running.")
        }
    }

    @ViewBuilder private func reportsSection(_ c: ChaseRecord) -> some View {
        Section {
            if c.reports.isEmpty {
                Text("No storm reports near your route.").foregroundStyle(.secondary)
            }
            ForEach(c.reports.sorted { $0.time < $1.time }) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(.headline)
                    Text("\(r.time.chaseLogClock) · \(Fmt.number(r.closestMiles, digits: 1)) mi from your route · \(r.source)")
                        .font(.caption).foregroundStyle(.secondary)
                    if let remark = r.remark, !remark.isEmpty { Text(remark).font(.caption) }
                }
            }
            NavigationLink("Send a report (N W S, mPING)") { ReportLinksView() }
        } header: {
            Text("Storm reports near your route")
        } footer: {
            Text("Local storm reports within \(Fmt.number(ChaseLog.shared.settings.reportRadiusMiles, digits: 0)) miles of where you drove, saved while the chase was running.")
        }
    }

    // MARK: Outcome

    @ViewBuilder private func outcomeSection(_ c: ChaseRecord, _ b: Binding<ChaseRecord>) -> some View {
        Section("What you saw") {
            Stepper(value: b.tornadoCount, in: 0...99) {
                LabeledContent("Tornadoes", value: "\(c.tornadoCount)")
            }
            NumberField(title: "Largest hail", value: b.largestHailInches, unit: "in", digits: 2)
            TextField("Notes", text: b.notes, axis: .vertical).lineLimit(2...10)
            if !c.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(c.tags, id: \.self) { t in
                            Button {
                                var x = c
                                x.tags.removeAll { $0 == t }
                                log.update(x, saveNow: true)
                            } label: {
                                Label(t, systemImage: "xmark.circle.fill").font(.callout)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            HStack {
                TextField("Add a tag (bust, tornado, hail, blizzard…)", text: $newTag)
                    .onSubmit(addTag)
                Button("Add", action: addTag).disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func addTag() {
        let t = newTag.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty, var c = log.chase(chaseID), !c.tags.contains(t) else { newTag = ""; return }
        c.tags.append(t)
        log.update(c, saveNow: true)
        newTag = ""
    }

    // MARK: Costs and Kestrel

    @ViewBuilder private func costsSection(_ c: ChaseRecord) -> some View {
        Section {
            ForEach(c.fuel) { f in
                Button { sheet = .fuel(f) } label: {
                    HStack {
                        Image(systemName: "fuelpump.fill")
                        VStack(alignment: .leading) {
                            Text([f.gallons.map { "\(Fmt.number($0, digits: 1)) gal" }, f.place].compactMap { $0 }.joined(separator: " · "))
                            Text(f.time.chaseLogClock).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(f.cost.map(Fmt.money) ?? "–")
                    }
                }
                .foregroundStyle(.primary)
            }
            ForEach(c.expenses) { x in
                Button { sheet = .expense(x) } label: {
                    HStack {
                        Image(systemName: "dollarsign.circle")
                        Text(x.kind.title + (x.note.map { " · \($0)" } ?? ""))
                        Spacer()
                        Text(Fmt.money(x.amount))
                    }
                }
                .foregroundStyle(.primary)
            }
            HStack {
                Button("Fuel", systemImage: "fuelpump") { sheet = .fuel(nil) }
                Spacer()
                Button("Other cost", systemImage: "plus") { sheet = .expense(nil) }
            }
            .buttonStyle(.bordered)
        } header: {
            Text("Fuel and costs")
        } footer: {
            let miles = c.summary?.miles ?? 0
            if c.totalCost > 0 {
                Text("Total \(Fmt.money(c.totalCost)) (fuel \(Fmt.money(c.fuelCost)))"
                     + (miles > 1 ? " · \(Fmt.money(c.totalCost / miles)) a mile" : "")
                     + (c.gallons > 0 && miles > 1 ? " · \(Fmt.number(miles / c.gallons, digits: 1)) mpg (rough)" : ""))
            }
        }
    }

    @ViewBuilder private func kestrelSection(_ c: ChaseRecord) -> some View {
        Section {
            ForEach(c.kestrel) { k in
                Button { sheet = .kestrel(k) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k.summaryText).foregroundStyle(.primary)
                        Text(k.time.chaseLogClock + (k.note.map { " · \($0)" } ?? "")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button("Add a Kestrel reading", systemImage: "wind") { sheet = .kestrel(nil) }
        } header: {
            Text("Kestrel readings")
        }
    }

    @ViewBuilder private func marksSection(_ c: ChaseRecord) -> some View {
        let ms = log.marks(in: c)
        Section("Marks (\(ms.count))") {
            if ms.isEmpty { Text("No marks during this chase.").foregroundStyle(.secondary) }
            ForEach(ms.reversed()) { m in
                Button { editingMark = m } label: { MarkRow(mark: m) }.foregroundStyle(.primary)
            }
        }
    }
}

extension KestrelReading {
    /// "84.2°F · dew 68 · 12 mph G 21"
    var summaryText: String {
        var parts: [String] = []
        if let t = tempF { parts.append("\(Fmt.number(t, digits: 1))°F") }
        if let d = dewpointF { parts.append("dew \(Fmt.number(d, digits: 0))") }
        if let h = humidity, dewpointF == nil { parts.append("\(Fmt.number(h, digits: 0))% RH") }
        if let w = windMph {
            parts.append("\(Fmt.number(w, digits: 0)) mph" + (gustMph.map { " G \(Fmt.number($0, digits: 0))" } ?? ""))
        }
        if let wc = windChillF { parts.append("wind chill \(Fmt.number(wc, digits: 0))") }
        if let p = pressureInHg { parts.append("\(Fmt.number(p, digits: 2)) inHg") }
        return parts.isEmpty ? "Reading" : parts.joined(separator: " · ")
    }
}

// MARK: - Map

/// Apple Maps view of a chase: route, marks, the warning polygons you were inside, and reports.
struct ChaseMapView: View {
    let chase: ChaseRecord
    let marks: [ChaseMark]

    struct Pin: Identifiable {
        let id: String
        let coordinate: CLLocationCoordinate2D
        let title: String
        let systemImage: String
        let color: Color
    }

    struct Poly: Identifiable {
        let id: String
        let coordinates: [CLLocationCoordinate2D]
        let color: Color
    }

    static func color(for event: String) -> Color {
        if event.contains("Tornado") { return .red }
        if event.contains("Severe Thunderstorm") { return .orange }
        if event.contains("Blizzard") || event.contains("Snow Squall") || event.contains("Winter") { return .cyan }
        if event.contains("Flood") { return .green }
        return .purple
    }

    /// Loaded once (and again when the chase's summary changes), off the main thread, so typing elsewhere on the
    /// screen doesn't re-read the track files.
    @State private var route: [CLLocationCoordinate2D] = []
    @State private var routeLoaded = false

    private var routeKey: String {
        "\(chase.id)|\(chase.end?.timeIntervalSince1970 ?? 0)|\(chase.summary?.pointCount ?? 0)"
    }

    private func loadRoute() async {
        let track = ChaseServices.shared.track
        let start = chase.start, end = chase.effectiveEnd(), saved = chase.summary?.route ?? []
        let line = await Task.detached(priority: .userInitiated) { () -> [GeoPoint] in
            let pts = track.points(from: start, to: end)
            return pts.count >= 2 ? Season.thinRoute(pts, everyMiles: 0.1) : saved
        }.value
        route = line.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        routeLoaded = true
    }

    private var pins: [Pin] {
        var out: [Pin] = marks.compactMap { m in
            guard let lat = m.lat, let lon = m.lon else { return nil }
            return Pin(id: "m" + m.id, coordinate: .init(latitude: lat, longitude: lon), title: m.label ?? m.time.chaseLogClock,
                       systemImage: MarkLabels.systemImage(for: m.label), color: .blue)
        }
        out += chase.reports.map { r in
            Pin(id: "r" + r.id, coordinate: .init(latitude: r.lat, longitude: r.lon), title: r.typeText,
                systemImage: r.category.lowercased().contains("tor") ? "tornado" : (r.category.lowercased().contains("hail") ? "cloud.hail" : "exclamationmark.triangle"),
                color: .gray)
        }
        return out
    }

    private var polys: [Poly] {
        let keys = Set((chase.summary?.warningsInside ?? []).map(\.key))
        var out: [Poly] = []
        // Latest version of each warning you were inside.
        var latest: [String: WarningSnapshot] = [:]
        for s in chase.warnings where keys.contains(s.key) {
            if let old = latest[s.key], old.validFrom > s.validFrom { continue }
            latest[s.key] = s
        }
        for (key, s) in latest {
            guard let shape = s.shape else { continue }
            for (i, p) in shape.polygons.enumerated() where p.outer.count >= 3 {
                out.append(Poly(id: "\(key)-\(i)", coordinates: p.outer.map { .init(latitude: $0.lat, longitude: $0.lon) },
                                color: Self.color(for: s.event)))
            }
        }
        return out
    }

    var body: some View {
        let pins = pins, polys = polys
        Map(initialPosition: .automatic) {
            ForEach(polys) { p in
                MapPolygon(coordinates: p.coordinates)
                    .foregroundStyle(p.color.opacity(0.15))
                    .stroke(p.color, lineWidth: 2)
            }
            MapPolyline(coordinates: route)
                .stroke(.blue, lineWidth: 4)
            ForEach(pins) { p in
                Annotation(p.title, coordinate: p.coordinate) {
                    Image(systemName: p.systemImage)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(Circle().fill(p.color))
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .overlay {
            if !routeLoaded {
                ProgressView()
            } else if route.isEmpty && pins.isEmpty {
                Text("No GPS track for this chase").padding(8).background(.thinMaterial, in: Capsule())
            }
        }
        // Redraw so the map frames the route once it's loaded.
        .id(routeLoaded)
        .task(id: routeKey) { await loadRoute() }
    }
}

// MARK: - Export files

extension ChaseLog {
    static let appName = "Ultimate Chase"

    func exportBundle(_ id: String) -> ChaseExporter.Bundle? {
        guard let c = chase(id) else { return nil }
        let s = settings
        let track = services.track.points(from: c.start, to: c.effectiveEnd())
        let signal = s.exportIncludeSignal ? store.signal(from: c.start, to: c.effectiveEnd()) : nil
        return ChaseExporter.export(chase: c, track: track, marks: marks, recoveries: recoveries, signal: signal, homes: s.homes, app: Self.appName)
    }

    /// Writes GPX, JSON and every CSV for one chase into a fresh temporary folder.
    func exportFiles(_ id: String) -> [URL] {
        guard let b = exportBundle(id) else { return [] }
        let dir = Self.exportFolder()
        var urls: [URL] = []
        func write(_ name: String, _ data: Data?) {
            guard let data else { return }
            let url = dir.appendingPathComponent(name)
            if (try? data.write(to: url)) != nil { urls.append(url) }
        }
        write(ExportKit.fileName(for: b.export, kind: .gpx), ExportKit.gpx(b.export).data(using: .utf8))
        write(ExportKit.fileName(for: b.export, kind: .json), try? ExportKit.json(b.export))
        for f in ChaseExporter.csvFiles(b) {
            write(ExportKit.fileName(for: b.export, kind: .csv, suffix: f.suffix), f.text.data(using: .utf8))
        }
        return urls
    }

    /// The season: one JSON with every chase, one GPX, and a CSV table of chases.
    func seasonFiles(year: Int) -> [URL] {
        let list = Season.chases(chases, year: year)
        let exports = list.compactMap { exportBundle($0.id)?.export }
        let totals = Season.totals(year: year, chases: list, marks: marks, recoveries: recoveries)
        let season = ChaseExporter.season(year: year, totals: totals, chases: exports, app: Self.appName)
        let dir = Self.exportFolder()
        var urls: [URL] = []
        func write(_ name: String, _ data: Data?) {
            guard let data else { return }
            let url = dir.appendingPathComponent(name)
            if (try? data.write(to: url)) != nil { urls.append(url) }
        }
        write("chase-season-\(year).json", try? ChaseExporter.json(season))
        write("chase-season-\(year).gpx", ChaseExporter.seasonGPX(season).data(using: .utf8))
        write("chase-season-\(year)-chases.csv", ChaseExporter.seasonCSV(list).data(using: .utf8))
        return urls
    }

    static func exportFolder() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ChaseExport", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
