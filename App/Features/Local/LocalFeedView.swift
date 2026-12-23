import SwiftUI
import StormRadioCore
import ChaseKit
import LocalCore

/// Feed › Local: local reports ranked by urgency, duplicates merged, with who-to-call, the report formatter, the map
/// and replay one tap away. Shown inside Feed's NavigationStack (so no NavigationStack here).
struct LocalFeedView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @Environment(\.horizontalSizeClass) private var width
    @ObservedObject private var store = LocalStore.shared
    @ObservedObject private var engine = EngineConnection.shared
    @State private var topic = LocalTopic.all
    @State private var showWhoToCall = false
    @State private var showFormatter = false

    private var settings: LocalSettings { services.chase.module(LocalSettings.self) }
    private var glance: Bool { services.chase.display.glanceMode }

    var body: some View {
        let all = store.visible(settings: settings, model: model)
        let shown = glance ? Array(all.filter(LocalTopic.important.matches).prefix(6)) : all.filter(topic.matches)
        let roads = Official511.now()
        List {
            Section {
                LocalActionBar(showWhoToCall: $showWhoToCall, showFormatter: $showFormatter)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                statusLine(total: all.count)
                if !glance {
                    Picker("Show", selection: $topic) {
                        ForEach(LocalTopic.allCases, id: \.self) { t in
                            Text(width == .compact ? t.label : "\(t.label) (\(all.filter(t.matches).count))").tag(t)
                        }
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
                            LocalClusterRow(cluster: c, you: model.youPoint, glance: glance, road511: roads.match(c), buttons: !glance)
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
                TimelineView(.periodic(from: .now, by: 10)) { t in
                    Label(engine.line(now: t.date), systemImage: engine.icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(engine.color)
                }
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
    /// What the state's own road reports say about it.
    var road511: Official511.Match?
    /// Open the post, True and False under the text.
    var buttons = false

    var body: some View {
        let r = cluster.primary
        let color = LocalStyle.color(cluster.urgency.level)
        // The colored bar is an overlay, so it is exactly as tall as the text (a bare shape in the HStack would
        // stretch to fill whatever height it's offered, like the whole map).
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    IconImage(LocalStyle.icon(cluster)).foregroundStyle(color)
                    if cluster.isOld { Pill(text: "Old post", color: .gray) }
                    else if cluster.urgency.level >= .notable { Pill(text: cluster.urgency.level.label, color: color) }
                    Text(cluster.sources.count > 1 ? "\(r.source) +\(cluster.sources.count - 1)" : r.source)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(cluster.isTimeUnknown ? "time unknown" : cluster.shownAt.ago).font(.caption).foregroundStyle(.secondary)
                }
                Text(r.text)
                    .font(glance ? .title3 : .body)
                    .lineLimit(glance ? 3 : 4)
                    .foregroundStyle(cluster.isOld || cluster.verdict == "false" ? .secondary : .primary)
                LocalTrustLines(cluster: cluster, road511: road511)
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
                if buttons { LocalAnswerButtons(cluster: cluster) }
            }
        }
        .padding(.leading, 18)
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 6) }
        .padding(.vertical, 4)
        .accessibilityElement(children: buttons ? .contain : .combine)
    }
}

extension EngineConnection {
    var icon: String {
        switch state() {
        case .connected: return "checkmark.circle.fill"
        case .backup: return "arrow.triangle.branch"
        case .waiting, .notSetUp: return "desktopcomputer"
        case .unreachable: return "wifi.slash"
        }
    }

    var color: Color {
        switch state() {
        case .connected: return .green
        case .backup, .unreachable: return .orange
        case .waiting, .notSetUp: return .secondary
        }
    }
}

/// Who says so, what it's about, what 511 says, and any caution.
struct LocalTrustLines: View {
    let cluster: LocalCluster
    var road511: Official511.Match?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(cluster.trustLine, systemImage: cluster.trust.systemImage)
                .foregroundStyle(cluster.trust == .official ? Color.green : cluster.trust == .known ? Color.blue : Color.secondary)
            let off511 = cluster.isOff511(road511, wasListed: LocalStore.shared.listed511[cluster.id])
            if let line = cluster.closureLine(off511: off511) { Label(line, systemImage: off511 ? "questionmark.circle" : "nosign") }
            if let line = cluster.reopenLine(road511) { Label(line, systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
            if let m = road511 { Label(m.text, systemImage: "signpost.right") }
            if let d = cluster.damage { Label(d.line, systemImage: "house") }
            if cluster.stayClear {
                Label("Stay clear: rescue or closed area", systemImage: "hand.raised.fill").foregroundStyle(.red)
            }
            if let why = cluster.oldWhy { Label(why, systemImage: "clock.arrow.circlepath").foregroundStyle(.orange) }
            if cluster.verdict == "true" { Label("You marked it true", systemImage: "hand.thumbsup") }
            if cluster.verdict == "false" { Label("You marked it false", systemImage: "hand.thumbsdown") }
        }
        .font(.subheadline)
    }
}

/// **Open the post**, **True**, **False**.
struct LocalAnswerButtons: View {
    @ObservedObject private var engine = EngineConnection.shared
    let cluster: LocalCluster

    var body: some View {
        HStack(spacing: 10) {
            if let url = cluster.primary.link {
                Button { UIApplication.shared.open(url) } label: {
                    Label("Open the post", systemImage: "arrow.up.forward.square").frame(minHeight: 36)
                }
            }
            answer("True", "hand.thumbsup", .right)
            answer("False", "hand.thumbsdown", .wrong)
        }
        .font(.subheadline)
        .buttonStyle(.bordered)
    }

    private func answer(_ title: String, _ icon: String, _ v: EngineLink.Verdict) -> some View {
        let on = cluster.verdict == v.rawValue
        return Button { engine.vote(cluster, v) } label: {
            Label(title, systemImage: on ? icon + ".fill" : icon).frame(minHeight: 36)
        }
        .tint(on ? (v == .right ? .green : .red) : .secondary)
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
            let match = Official511.now().match(c)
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
                    LocalTrustLines(cluster: c, road511: match)
                    LocalAnswerButtons(cluster: c)
                    if match != nil, let site = Official511.website(c.place?.state) {
                        Link(destination: site) { Label("Open the state's road page", systemImage: "signpost.right") }
                    }
                    // Broadcastify's feeds for that county, played in the app like everywhere else.
                    if let county = c.place?.resolvedCounty, c.place?.precision?.isRough != true {
                        CountyScannerRow(county: county, detail: "Listen to scanners here")
                    }
                    LabeledContent("First said by", value: c.firstSource)
                    LabeledContent("First reported", value: c.isTimeUnknown ? "Time unknown" : c.firstAt.formatted(date: .omitted, time: .shortened) + " (\(c.firstAt.ago))")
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
                            Text(r.isTimeUnknown ? "time unknown" : (r.timeApproximate == true ? "about " : "") + r.postedAt.formatted(date: .abbreviated, time: .shortened))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        LocalReportOrigin(report: r)
                        if let url = r.link {
                            Link(destination: url) { Label("Open the post", systemImage: "arrow.up.forward.square") }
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

/// One report's label, what it quotes or mentions, and the source's record.
struct LocalReportOrigin: View {
    let report: LocalReport

    var body: some View {
        Label(report.trustLevel.label, systemImage: report.trustLevel.systemImage).font(.subheadline)
        if let o = report.origin {
            let when = o.postedAt.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            if let u = o.link {
                Link(destination: u) { Label(o.line + when, systemImage: "quote.bubble") }
            } else {
                Label(o.line + when, systemImage: "quote.bubble")
            }
        }
        if report.isOld { Label(report.oldWhy ?? "Old post", systemImage: "clock.arrow.circlepath").foregroundStyle(.orange) }
        if let t = report.trackRecord { Label(t.line, systemImage: "chart.bar").font(.caption).foregroundStyle(.secondary) }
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
