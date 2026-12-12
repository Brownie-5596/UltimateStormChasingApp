import SwiftUI
import StormRadioCore
import ChaseKit
import LocalCore

/// Feed › Local: local reports ranked by urgency, duplicates merged, with who-to-call, the report formatter, the map
/// and replay one tap away. Shown inside Feed's NavigationStack (so no NavigationStack here).
struct LocalFeedView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = LocalStore.shared
    @State private var onlyImportant = false
    @State private var showWhoToCall = false
    @State private var showFormatter = false

    private var settings: LocalSettings { services.chase.module(LocalSettings.self) }
    private var glance: Bool { services.chase.display.glanceMode }

    var body: some View {
        let all = store.visible(settings: settings, model: model)
        let important = all.filter { $0.urgency.level >= .notable }
        let shown = glance ? Array(important.prefix(6)) : (onlyImportant ? important : all)
        List {
            Section {
                LocalActionBar(showWhoToCall: $showWhoToCall, showFormatter: $showFormatter)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                statusLine(total: all.count)
                if !glance {
                    Picker("Show", selection: $onlyImportant) {
                        Text("Everything (\(all.count))").tag(false)
                        Text("Urgent & notable (\(important.count))").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
            Section {
                if shown.isEmpty {
                    emptyState
                } else {
                    ForEach(shown) { c in
                        NavigationLink {
                            LocalClusterDetailView(clusterID: c.id)
                        } label: {
                            LocalClusterRow(cluster: c, you: model.youPoint, glance: glance)
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                var s = settings
                                s.mutes.reportIDs.append(contentsOf: c.reports.map(\.id))
                                services.chase.setModule(s)
                            } label: { Label("Hide", systemImage: "eye.slash") }
                            .tint(.gray)
                            Button {
                                var s = settings
                                if !s.mutes.sources.contains(c.primary.source) { s.mutes.toggleSource(c.primary.source) }
                                services.chase.setModule(s)
                            } label: { Label("Mute source", systemImage: "speaker.slash") }
                            .tint(.orange)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await store.refresh(services: services, model: model, force: true) }
        .task {
            // While the screen is open, keep it fresh even when the radio isn't monitoring.
            while !Task.isCancelled {
                await store.refresh(services: services, model: model)
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        .onChange(of: settings.merge) { _, _ in store.remerge(settings: settings, force: false) }
        .onChange(of: settings.keywords) { _, _ in store.remerge(settings: settings, force: false) }
        .sheet(isPresented: $showWhoToCall) {
            NavigationStack {
                WhoToCallView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showWhoToCall = false } } }
            }
        }
        .sheet(isPresented: $showFormatter) {
            NavigationStack {
                ReportFormatterView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showFormatter = false } } }
            }
        }
    }

    @ViewBuilder
    private func statusLine(total: Int) -> some View {
        let hidden = store.hiddenCount(settings: settings, model: model)
        HStack(spacing: 8) {
            if store.loading { ProgressView().controlSize(.small) }
            VStack(alignment: .leading, spacing: 2) {
                Text(store.lastRefresh.map { "Checked \($0.ago)" } ?? "Not checked yet")
                    .font(.subheadline)
                Text("\(settings.scope.label)\(settings.scope == .withinMiles ? " (\(Int(settings.radiusMiles)) mi)" : "")"
                     + (hidden > 0 ? " · \(hidden) hidden by filters" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            NavigationLink {
                LocalSourcesView()
            } label: {
                Label("Sources", systemImage: "antenna.radiowaves.left.and.right")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline)
            }
            .fixedSize()
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.clusters.isEmpty ? "No local reports yet" : "Nothing matches your filters")
                .font(.headline)
            Text(store.clusters.isEmpty
                 ? "Reports appear here from the background engine, NWS storm reports, IEMBot, and any Bluesky or RSS sources you add. Pull down to check now."
                 : "Change where reports come from or your mutes in Local settings.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if store.clusters.isEmpty && !settings.sources.showSamples {
                Button("Show example items") {
                    var s = settings
                    s.sources.showSamples = true
                    services.chase.setModule(s)
                    Task { await store.refresh(services: services, model: model, force: true) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 8)
    }
}

/// The row of big buttons at the top of Feed › Local.
struct LocalActionBar: View {
    @Binding var showWhoToCall: Bool
    @Binding var showFormatter: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                bigButton("Who to call", "phone.fill", .green) { showWhoToCall = true }
                bigButton("Make a report", "square.and.pencil", .blue) { showFormatter = true }
                // The main Map, with the Local reports layer on and zoomed to the reports.
                bigButton("Map", "map", .teal) { LocalMapFeeder.shared.showOnMap() }
                NavigationLink { LocalReplayView() } label: { chip("Replay", "clock.arrow.circlepath", .purple) }
                NavigationLink { LocalSettingsView() } label: { chip("Settings", "gearshape", .gray) }
            }
        }
    }

    private func bigButton(_ title: String, _ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { chip(title, icon, color) }.buttonStyle(.plain)
    }

    private func chip(_ title: String, _ icon: String, _ color: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(color)
    }
}

/// Colors and icons for urgency.
enum LocalStyle {
    static func color(_ u: LocalUrgency) -> Color {
        switch u {
        case .critical: return .red
        case .notable: return .orange
        case .normal: return .blue
        case .low: return .gray
        }
    }

    /// Same icon as the map pin (the app's report icons, `Image(icon:)`).
    static func icon(_ c: LocalCluster) -> String { LocalMapLayer.icon(c) }

    /// "12 mi SW" from you.
    static func distance(_ p: GeoPoint?, from you: GeoPoint?) -> String? {
        guard let p, let you else { return nil }
        let d = Geo.distanceMiles(you, p)
        if d < 1 { return "here" }
        return "\(Int(d.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: you, to: p)))"
    }
}

/// One group in the list.
struct LocalClusterRow: View {
    let cluster: LocalCluster
    let you: GeoPoint?
    var glance = false

    var body: some View {
        let r = cluster.primary
        let color = LocalStyle.color(cluster.urgency.level)
        // The colored bar is an overlay, so it is exactly as tall as the text (a bare shape in the HStack would
        // stretch to fill whatever height it's offered, like the whole map).
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    IconImage(LocalStyle.icon(cluster)).foregroundStyle(color)
                    if cluster.urgency.level >= .notable { Pill(text: cluster.urgency.level.label, color: color) }
                    Text(cluster.sources.count > 1 ? "\(r.source) +\(cluster.sources.count - 1)" : r.source)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(cluster.lastAt.ago).font(.caption).foregroundStyle(.secondary)
                }
                Text(r.text)
                    .font(glance ? .title3 : .body)
                    .lineLimit(glance ? 3 : 4)
                HStack(spacing: 8) {
                    if let place = cluster.place, !place.label.isEmpty {
                        Label(place.label, systemImage: "mappin.and.ellipse").lineLimit(1)
                    }
                    if let d = LocalStyle.distance(cluster.point, from: you) { Text(d).bold() }
                    if cluster.hasPhoto { Image(systemName: "photo") }
                    if cluster.hasVideo { Image(systemName: "video") }
                    if cluster.reports.count > 1 { Text("\(cluster.reports.count) reports") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 18)
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 6) }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Everything about one group: each source's report, links, and mute buttons.
struct LocalClusterDetailView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = LocalStore.shared
    let clusterID: String
    @State private var keyword = ""

    private var settings: LocalSettings { services.chase.module(LocalSettings.self) }

    var body: some View {
        if let c = store.clusters.first(where: { $0.id == clusterID }) {
            List {
                Section {
                    HStack {
                        Pill(text: c.urgency.level.label, color: LocalStyle.color(c.urgency.level))
                        if !c.urgency.matched.isEmpty {
                            Text("Matched: \(c.urgency.matched.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let place = c.place {
                        LabeledContent("Place", value: place.label.isEmpty ? "Unknown" : place.label)
                        if let d = LocalStyle.distance(c.point, from: model.youPoint) {
                            LabeledContent("From you", value: d)
                        }
                    }
                    LabeledContent("First reported", value: c.firstAt.formatted(date: .omitted, time: .shortened) + " (\(c.firstAt.ago))")
                    if c.point != nil {
                        Button { LocalMapFeeder.shared.showOnMap(clusterID: c.id) } label: { Label("Show on map", systemImage: "map") }
                    }
                    Button {
                        let policy = LocalSpeechPolicy(settings: settings.speech)
                        model.speech.speakNow(Announcement(date: Date(), category: .report, title: policy.title(c),
                                                           spokenText: policy.spokenText(c, you: model.youPoint),
                                                           notify: false))
                    } label: { Label("Read aloud", systemImage: "speaker.wave.2") }
                }
                ForEach(c.reports.sorted { $0.postedAt > $1.postedAt }) { r in
                    Section {
                        Text(r.text).textSelection(.enabled)
                        HStack {
                            Label(r.sourceKind.label, systemImage: r.sourceKind.systemImage)
                            Spacer()
                            Text(r.postedAt.formatted(date: .omitted, time: .shortened))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        if let url = r.link {
                            Link(destination: url) { Label("Open the original", systemImage: "arrow.up.forward.square") }
                        }
                        Button {
                            var s = settings
                            s.mutes.toggleSource(r.source)
                            services.chase.setModule(s)
                        } label: {
                            Label(settings.mutes.sources.contains(r.source) ? "Unmute \(r.source)" : "Mute \(r.source)",
                                  systemImage: "speaker.slash")
                        }
                    } header: {
                        Text(r.source)
                    }
                }
                Section("Mute") {
                    if let county = c.place?.resolvedCounty {
                        Button {
                            var s = settings
                            s.mutes.toggleCounty(county.fips)
                            services.chase.setModule(s)
                        } label: {
                            Label(settings.mutes.counties.contains(county.fips) ? "Unmute \(county.displayName)" : "Mute \(county.displayName)",
                                  systemImage: "map")
                        }
                    }
                    HStack {
                        TextField("Mute a word or phrase", text: $keyword)
                            .textInputAutocapitalization(.never)
                        Button("Mute") {
                            var s = settings
                            s.mutes.toggleKeyword(keyword)
                            services.chase.setModule(s)
                            keyword = ""
                        }
                        .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Button(role: .destructive) {
                        var s = settings
                        s.mutes.reportIDs.append(contentsOf: c.reports.map(\.id))
                        services.chase.setModule(s)
                    } label: { Label("Hide this item", systemImage: "eye.slash") }
                }
            }
            .navigationTitle(c.primary.source)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("This item is gone", systemImage: "tray", description: Text("It's older than a day or was merged."))
        }
    }
}

/// How each source did on its last check, plus the radio's scanner news accounts.
struct LocalSourcesView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var store = LocalStore.shared

    var body: some View {
        List {
            Section("Last check") {
                if store.status.isEmpty { Text("Nothing checked yet. Pull down on Feed › Local to check now.") }
                ForEach(store.status.values.sorted { $0.name < $1.name }) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(s.name).font(.headline)
                            Spacer()
                            Text("\(s.count) items").foregroundStyle(.secondary)
                        }
                        if let u = s.updated {
                            Text(s.fromCache ? "Saved copy from \(u.ago) (no signal)" : "Checked \(u.ago)")
                                .font(.caption).foregroundStyle(s.fromCache ? .orange : .secondary)
                        }
                        if let e = s.error { Text(e).font(.caption).foregroundStyle(.orange) }
                    }
                    .padding(.vertical, 2)
                }
            }
            let accounts = model.settings.general.scanner.accounts
            if !accounts.isEmpty {
                Section {
                    ForEach(accounts) { a in
                        if let url = URL(string: a.url) {
                            Link(destination: url) {
                                Label(a.name + (a.states.isEmpty ? "" : " · \(a.states.joined(separator: ", "))"),
                                      systemImage: "arrow.up.forward.square")
                            }
                        }
                    }
                } header: {
                    Text("Scanner news accounts")
                } footer: {
                    Text("Your scanner news accounts from the radio. The background engine reads X and Facebook pages; for pings without the engine, turn on post notifications for these accounts in the X or Facebook app.")
                }
            }
            Section {
                NavigationLink { LocalSettingsView() } label: { Label("Add or change sources", systemImage: "plus.circle") }
            }
        }
        .navigationTitle("Local sources")
    }
}
