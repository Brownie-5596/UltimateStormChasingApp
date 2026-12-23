import SwiftUI
import StormRadioCore
import ChaseKit
import MapToolsCore
import CoreCheckCore

/// Chase › Core check: the storms around you, and your sample log.
struct CoreCheckView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var center = CoreCheckCenter.shared

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 15)) { t in content(now: t.date) }
                .navigationTitle("Core check")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { CoreCheckSettingsView() } label: { Image(systemName: "gearshape") }.accessibilityLabel("Core check settings")
                    }
                }
        }
        .onAppear { model.location.want("corecheck") }
        .onDisappear { model.location.unwant("corecheck") }
        .task {
            while !Task.isCancelled {
                await center.refresh()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    private struct Row: Identifiable { var storm: CoreStorm; var miles: Double; var bearing: Double; var id: String { storm.id } }

    private func rows(now: Date) -> [Row] {
        guard let you = model.youPoint, let scan = center.scan else { return [] }
        var out: [Row] = []
        for s in scan.storms where Geo.distanceMiles(s.center, you) < 130 {
            let r = Row(storm: s, miles: s.miles(to: you, at: now), bearing: Geo.bearing(from: you, to: s.moved(to: now).center))
            if r.miles <= 100 { out.append(r) }
        }
        return out.sorted { $0.miles < $1.miles }
    }

    private func facts(_ c: CoreStorm) -> String {
        let hail = c.mesh.map(HailWords.estimate) ?? "not known"
        let tornado = c.probTor.map { "\(Int($0.rounded()))%" } ?? "not known"
        return "Hail \(hail). Tornado chance \(tornado)."
    }

    /// What the distances in the list are measured from, when it isn't where you are now.
    private func from(_ now: Date) -> String? {
        guard let l = model.location.location, l.horizontalAccuracy >= 0 else {
            return model.youPoint == nil ? nil : "Your position isn't known. Distances are from the radio's listening point, not from you."
        }
        let age = now.timeIntervalSince(l.timestamp)
        return age > PositionFix.parkedFor || age > PositionFix.freshFor && center.motion != .parked ? "Distances are from where you were \(RouteWords.ago(age))." : nil
    }

    private func content(now: Date) -> some View {
        List {
            Section {
                NavigationLink { CoreSamplesView() } label: { Label("Core samples", systemImage: "ruler").frame(minHeight: 44) }
            }
            Section {
                if let p = center.problem { Label("The last download failed. \(p)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                if let t = from(now) { Label(t, systemImage: "location.slash").foregroundStyle(.orange) }
                let list = rows(now: now)
                if model.youPoint == nil { Text("Waiting for your position.").foregroundStyle(.secondary) }
                else if center.scan == nil { Text(center.refreshing ? "Loading storms…" : "No radar data yet.").foregroundStyle(.secondary) }
                else if list.isEmpty { Text("No storms within 100 miles in this radar data.").foregroundStyle(.secondary) }
                ForEach(list.prefix(40)) { r in
                    NavigationLink { CoreCheckCardView(stormID: r.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.miles <= 0 ? (from(now) == nil ? "You're in it" : "Over that place") : "\(Int(r.miles.rounded(.up))) mi \(Compass.name(for: r.bearing))").font(.headline)
                            Text(facts(r.storm))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 52)
                    }
                }
            } header: { Text("Storms within 100 miles") } footer: {
                if let s = center.scan { Text("Radar from \(RouteWords.ago(now.timeIntervalSince(s.time))). Tap a storm to check its core.") }
            }
        }
        .refreshable { await center.refresh() }
    }
}

/// One storm's core check. Also opened from the map.
struct CoreCheckCardView: View {
    let stormID: String
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = CoreCheckCenter.shared
    @State private var storm: CoreStorm?
    @State private var result: CoreCheckCenter.Result?
    @State private var heading: Double?
    @State private var run = 0
    @State private var renumbered = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { t in
            ScrollView {
                VStack(spacing: 14) {
                    if let result { card(result, now: t.date) }
                    else if center.refreshing || center.scan == nil && center.problem == nil { ProgressView("Checking…").padding(40) }
                    else { verdictBox(.stayOut, "This storm isn't in the radar data. It couldn't be checked.") }
                }
                .padding()
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Core check")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.location.want("corecheck.card") }
        .onDisappear { model.location.unwant("corecheck.card") }
        .task(id: heading) {
            while !Task.isCancelled {
                await update()
                await center.refresh()
                await update()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        // Warnings and storms come in separately: neither waits for the other.
        .onChange(of: center.news) { _, _ in Task { await update() } }
    }

    private func update() async {
        // The same storm in the newest scan. NOAA sometimes gives it a new number: then only the storm that clearly covers
        // it. Else the last one seen, which says it's gone.
        guard let s = center.history.follow(storm?.id ?? stormID) ?? storm else { return }
        run += 1
        let mine = run
        if s.id != storm?.id ?? stormID { renumbered = true }
        storm = s
        center.open(s)
        let r = await center.check(s, heading: heading)
        guard mine == run, !Task.isCancelled else { return }
        result = r
        if r.situation.gone { center.sayGone(s, miles: r.miles) }
    }

    private func position(_ r: CoreCheckCenter.Result, _ now: Date) -> some View {
        let age = r.positionTime.map { "Your position is from \(RouteWords.ago(now.timeIntervalSince($0)))." }
        // Checked again every 15 seconds; when that stops working this turns orange by itself.
        let old = r.positionProblem == nil && r.positionTime.map { now.timeIntervalSince($0) > (center.motion == .parked ? 300 : 90) } ?? false
        return Group {
            if let p = r.positionProblem { note(p + " The road and your way out can't be checked from it.") }
            else if old, let age { note(age + " You may have moved since.") }
            else if let age { Text(age).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }

    @ViewBuilder
    private func card(_ r: CoreCheckCenter.Result, now: Date) -> some View {
        // Worked out again as it gets older: 5 minutes without new data turns it to "Stay out" by itself.
        let s = aged(r.situation, now), v = CoreVerdict.check(s, limits: services.chase.module(CoreCheckSettings.self).limits)
        verdictBox(v.level, v.level == .lower ? CoreVerdict.lowerNote : nil)
        HStack {
            if let m = r.miles, let b = r.bearing { Text(m <= 0 ? "You're in it" : "\(Int(m.rounded(.up))) mi \(Compass.name(for: b)) of you") }
            Spacer()
            Text("Radar from \(RouteWords.ago(now.timeIntervalSince(s.storm.time)))")
        }
        .font(.headline)
        position(r, now)
        if s.gone { note("This storm is gone from the newest radar data. It may have merged with another storm, split, or died. Below is the last that was seen of it. Go back and pick a storm again.") }
        else if renumbered { note("NOAA gave this storm a new number. This is the storm that now covers it.") }
        if let p = center.problem { note("The last download failed. \(p)") }
        ChaseCard(title: "Why", systemImage: "list.bullet") {
            if v.reasons.isEmpty { Text("Small hail estimate, no signs of rotation, a paved road and ways out on both sides.") }
            ForEach(v.reasons) { x in
                Label { Text(x.text) } icon: { Image(systemName: x.kind == .data ? "questionmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(color(x.level)) }
            }
        }
        if center.motion == .parked { headingCard }
        ForEach(CoreCard.sections(s)) { x in
            ChaseCard(title: x.title, systemImage: x.systemImage) {
                ForEach(Array(x.lines.enumerated()), id: \.offset) { Text($0.element) }
            }
        }
        if center.motion == .parked {
            NavigationLink { CoreSamplesView() } label: { Label("Core samples", systemImage: "ruler").frame(maxWidth: .infinity, minHeight: 56) }.buttonStyle(.bordered)
        }
        Text(CoreVerdict.always).font(.subheadline).foregroundStyle(.secondary)
        Text("Storm data from NOAA, updated about every 2 minutes. The road was last checked \(RouteWords.ago(now.timeIntervalSince(r.checkedAt))).")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func aged(_ s: CoreSituation, _ now: Date) -> CoreSituation { var s = s; s.now = now; return s }

    private func verdictBox(_ l: CoreVerdict.Level, _ text: String?) -> some View {
        VStack(spacing: 6) {
            Text(l.title).font(.system(size: 44, weight: .heavy)).minimumScaleFactor(0.5).lineLimit(1)
            if let text { Text(text).font(.headline).multilineTextAlignment(.center) }
        }
        .foregroundStyle(l == .stayOut ? Color.white : Color.black)
        .padding()
        .frame(maxWidth: .infinity, minHeight: 110)
        .background(RoundedRectangle(cornerRadius: 16).fill(color(l)))
        .accessibilityElement(children: .combine)
    }

    /// Never green.
    private func color(_ l: CoreVerdict.Level) -> Color {
        switch l {
        case .stayOut: return .red
        case .high: return .orange
        case .lower: return .yellow
        }
    }

    private func note(_ t: String) -> some View {
        Label(t, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headingCard: some View {
        ChaseCard(title: "Which way would you drive?", systemImage: "location.north.line") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                ForEach(Array(stride(from: 0.0, to: 360, by: 45)), id: \.self) { d in
                    Button { heading = d } label: { Text(Compass.abbreviation(for: d)).font(.headline).frame(maxWidth: .infinity, minHeight: 48) }
                        .buttonStyle(.bordered)
                        .tint(heading == d ? Color.accentColor : Color.secondary)
                }
            }
            Text("Only checks the road you're on. While you drive, it uses the way you're going.").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
