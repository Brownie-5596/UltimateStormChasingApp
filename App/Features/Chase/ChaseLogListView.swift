import SwiftUI
import MapKit
import StormRadioCore
import ChaseKit
import ChaseLogCore

/// Chase › Log & season: every chase, plus the season totals and maps.
struct ChaseLogListView: View {
    @ObservedObject private var log = ChaseLog.shared
    @State private var mode = Mode.chases
    @State private var search = ""
    @State private var startSheet = false

    enum Mode: String, CaseIterable { case chases = "Chases", season = "Season" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding([.horizontal, .top])
                switch mode {
                case .chases: chaseList
                case .season: SeasonView()
                }
            }
            .navigationTitle("Log & season")
            .toolbar {
                if log.openChase == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Start chase", systemImage: "plus") { startSheet = true }
                    }
                }
            }
            .sheet(isPresented: $startSheet) { StartChaseSheet() }
        }
    }

    private var filtered: [ChaseRecord] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return log.chases }
        return log.chases.filter { c in
            c.title.lowercased().contains(q) || c.tags.contains { $0.contains(q) } || c.notes.lowercased().contains(q)
                || (c.summary?.states.contains { $0.lowercased() == q } ?? false)
                || (c.summary?.counties.contains { $0.lowercased().contains(q) } ?? false)
        }
    }

    private var chaseList: some View {
        List {
            if log.chases.isEmpty {
                ContentUnavailableView("No chases yet", systemImage: "car.side",
                                       description: Text("Start a chase on My chase (or let it start by itself when you leave home)."))
            }
            ForEach(groupedYears, id: \.self) { year in
                Section(String(year)) {
                    ForEach(filtered.filter { Calendar.current.component(.year, from: $0.start) == year }) { c in
                        NavigationLink { ChaseDetailView(chaseID: c.id) } label: { ChaseRow(c: c) }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Title, tag, county or state")
    }

    private var groupedYears: [Int] {
        Array(Set(filtered.map { Calendar.current.component(.year, from: $0.start) })).sorted(by: >)
    }
}

struct ChaseRow: View {
    let c: ChaseRecord

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: c.isOpen ? "record.circle" : (c.tornadoCount > 0 ? "tornado" : "car.side"))
                .font(.title2)
                .foregroundStyle(c.isOpen ? .red : (c.tornadoCount > 0 ? .orange : .secondary))
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.title).font(.headline)
                Text(c.start.formatted(date: .abbreviated, time: .shortened) + (c.isOpen ? " · going now" : ""))
                    .font(.caption).foregroundStyle(.secondary)
                if let s = c.summary {
                    Text([
                        "\(Fmt.number(s.miles, digits: 0)) mi",
                        s.states.isEmpty ? nil : s.states.joined(separator: " "),
                        s.warningsInside.isEmpty ? nil : "\(s.warningsInside.count) warnings inside",
                        c.tornadoCount > 0 ? "\(c.tornadoCount) tornado\(c.tornadoCount == 1 ? "" : "es")" : nil,
                        c.largestHailInches.map { "\(Fmt.number($0, digits: 2))\" hail" },
                    ].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout)
                }
                if !c.tags.isEmpty {
                    Text(c.tags.map { "#\($0)" }.joined(separator: " ")).font(.caption).foregroundStyle(.tint)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// The season: totals, a map of every route (or a heat map of where you drove), and the season export.
struct SeasonView: View {
    @ObservedObject private var log = ChaseLog.shared
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var heat = false

    private var years: [Int] {
        let y = Season.years(log.chases)
        return y.isEmpty ? [Calendar.current.component(.year, from: Date())] : y
    }

    var body: some View {
        let list = Season.chases(log.chases, year: year)
        let t = Season.totals(year: year, chases: list, marks: log.marks, recoveries: log.recoveries)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Picker("Year", selection: $year) {
                        ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    Toggle("Heat map", isOn: $heat).fixedSize()
                }
                SeasonMapView(chases: list, heat: heat)
                    .frame(height: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                ChaseCard(title: "\(String(year)) season", systemImage: "calendar") {
                    StatGrid(minWidth: 120) {
                        StatTile(value: "\(t.chases)", caption: "chases")
                        StatTile(value: Fmt.thousands(t.miles), caption: "miles")
                        StatTile(value: Fmt.number(t.hours, digits: 0), caption: "hours out")
                        StatTile(value: "\(t.tornadoes)", caption: "tornadoes", tint: t.tornadoes > 0 ? .orange : .primary)
                        StatTile(value: t.largestHailInches.map { "\(Fmt.number($0, digits: 2))\"" } ?? "–", caption: "largest hail")
                        StatTile(value: "\(t.warningsInside)", caption: "warnings inside")
                        StatTile(value: "\(t.tornadoWarningsInside)", caption: "tornado warnings inside", tint: t.tornadoWarningsInside > 0 ? .red : .primary)
                        StatTile(value: "\(t.warningMinutes)", caption: "minutes in warnings")
                        StatTile(value: t.states.isEmpty ? "–" : "\(t.states.count)", caption: t.states.joined(separator: " "))
                        StatTile(value: "\(t.counties)", caption: "counties")
                        StatTile(value: "\(t.marks)", caption: "marks")
                        StatTile(value: "\(t.recoveries)", caption: "recoveries")
                    }
                }
                ChaseCard(title: "Money", systemImage: "dollarsign.circle") {
                    StatGrid(minWidth: 120) {
                        StatTile(value: Fmt.money(t.fuelCost), caption: "fuel")
                        StatTile(value: Fmt.money(t.totalCost), caption: "everything")
                        StatTile(value: t.costPerMile.map(Fmt.money) ?? "–", caption: "per mile")
                        StatTile(value: Fmt.number(t.gallons, digits: 0), caption: "gallons")
                    }
                }
                ChaseCard(title: "Export the season", systemImage: "square.and.arrow.up") {
                    Text("One JSON with every chase (for the media tools), a GPX with every route and mark, and a CSV table of chases.")
                        .font(.callout).foregroundStyle(.secondary)
                    ExportButtons(label: "Export \(String(year))") { log.seasonFiles(year: year) }
                }
            }
            .padding()
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .onAppear { if !years.contains(year) { year = years.first ?? year } }
    }
}

struct SeasonMapView: View {
    let chases: [ChaseRecord]
    let heat: Bool

    struct Line: Identifiable {
        let id: String
        let coords: [CLLocationCoordinate2D]
        let color: Color
    }

    struct Cell: Identifiable {
        let id: String
        let coords: [CLLocationCoordinate2D]
        let opacity: Double
    }

    /// Routes by chase id. Saved summary routes are used as is; only chases without one read the track files, once,
    /// off the main thread.
    @State private var loaded: [String: [GeoPoint]] = [:]

    private var loadKey: String { chases.map { "\($0.id):\($0.summary?.route.count ?? 0)" }.joined(separator: ",") }

    private var routes: [(ChaseRecord, [GeoPoint])] {
        chases.map { c in
            if let r = c.summary?.route, r.count >= 2 { return (c, r) }
            return (c, loaded[c.id] ?? [])
        }
    }

    private func loadMissing() async {
        let track = ChaseServices.shared.track
        let missing = chases.filter { ($0.summary?.route.count ?? 0) < 2 && loaded[$0.id] == nil }
            .map { (id: $0.id, start: $0.start, end: $0.effectiveEnd()) }
        guard !missing.isEmpty else { return }
        let found = await Task.detached(priority: .userInitiated) { () -> [String: [GeoPoint]] in
            var out: [String: [GeoPoint]] = [:]
            for m in missing { out[m.id] = Season.thinRoute(track.points(from: m.start, to: m.end), everyMiles: 0.5) }
            return out
        }.value
        loaded.merge(found) { _, new in new }
    }

    var body: some View {
        let routes = routes
        let lines: [Line] = routes.filter { $0.1.count >= 2 }.map { c, r in
            Line(id: c.id, coords: r.map { .init(latitude: $0.lat, longitude: $0.lon) },
                 color: c.tornadoCount > 0 ? .red : (c.summary?.warningsInside.isEmpty == false ? .orange : .blue))
        }
        let cells: [Cell] = {
            guard heat else { return [] }
            let h = Season.heat(routes: routes.map(\.1))
            let maxCount = Double(h.map(\.count).max() ?? 1)
            return h.map { c in
                let d = c.size / 2
                return Cell(id: "\(c.lat),\(c.lon)", coords: [
                    .init(latitude: c.lat - d, longitude: c.lon - d), .init(latitude: c.lat - d, longitude: c.lon + d),
                    .init(latitude: c.lat + d, longitude: c.lon + d), .init(latitude: c.lat + d, longitude: c.lon - d),
                ], opacity: 0.15 + 0.6 * sqrt(Double(c.count) / maxCount))
            }
        }()
        Map(initialPosition: .automatic) {
            ForEach(cells) { c in
                MapPolygon(coordinates: c.coords).foregroundStyle(Color.red.opacity(c.opacity))
            }
            if !heat {
                ForEach(lines) { l in
                    MapPolyline(coordinates: l.coords).stroke(l.color, lineWidth: 3)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .overlay(alignment: .bottomLeading) {
            if !heat && !lines.isEmpty {
                HStack(spacing: 10) {
                    legend(.blue, "chase")
                    legend(.orange, "inside a warning")
                    legend(.red, "tornado")
                }
                .font(.caption)
                .padding(6)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(8)
            }
        }
        .overlay {
            if lines.isEmpty { Text("No routes this season yet").padding(8).background(.thinMaterial, in: Capsule()) }
        }
        .id(lines.count)
        .task(id: loadKey) { await loadMissing() }
    }

    private func legend(_ c: Color, _ s: String) -> some View {
        HStack(spacing: 4) { Capsule().fill(c).frame(width: 14, height: 4); Text(s) }
    }
}
