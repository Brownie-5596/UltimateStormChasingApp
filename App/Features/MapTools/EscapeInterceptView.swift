import SwiftUI
import StormRadioCore
import ChaseKit
import MapCore
import MapToolsCore

/// Chase › Escape & intercept.
struct EscapeInterceptView: View {
    var body: some View { NavigationStack { EscapeInterceptContent() } }
}

/// The same page without its own navigation, for the map's storm card.
struct EscapeInterceptContent: View {
    enum Tool: String, CaseIterable, Identifiable {
        case escape = "Escape", intercept = "Intercept"
        var id: String { rawValue }
    }

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var center = MapToolsCenter.shared
    @State private var tool = Tool.escape
    @State private var pickedID: String?
    @State private var typing = false
    @State private var working = false
    @State private var escape: EscapeCheck?
    @State private var plan: InterceptPlan?
    @State private var resultStorm: TrackedStorm?
    @State private var checkedAt: Date?
    /// Where the shown routes start.
    @State private var checkedFrom: GeoPoint?
    /// Why there's no answer: no current position.
    @State private var noPosition: String?
    @State private var gallons: Double?
    @State private var gallonsEstimated = false
    @State private var run = 0
    @Environment(\.dismiss) private var dismiss
    private let fromMap: Bool

    init(stormID: String? = nil) {
        _pickedID = State(initialValue: stormID)
        fromMap = stormID != nil
    }

    private var storm: TrackedStorm? { center.storms.first { $0.id == pickedID } ?? center.storms.first }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("Tool", selection: $tool) { ForEach(Tool.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                stormCard
                roadsCard
                if tool == .intercept { fuelCard }
                BigButton(title: tool == .escape ? "Find ways out" : "Find places ahead of it", systemImage: "arrow.triangle.turn.up.right.diamond.fill",
                          tint: tool == .escape ? Color.red : Color.accentColor) { check() }
                    .disabled(storm == nil || working)
                positionLine
                if let noPosition {
                    Text("\(noPosition) No routes are shown, because they'd start from the wrong place. Try again when your position is current. If the storm is close, get to a sturdy building now.")
                        .font(.title3.bold()).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                }
                if working { ProgressView(center.loading ? "Loading roads…" : "Checking roads…").padding() }
                if center.onMap {
                    Button { center.clearMap() } label: { Label("Take the route off the map", systemImage: "xmark.circle").frame(minHeight: 44) }
                }
                if tool == .escape, let escape { escapeResult(escape) }
                if tool == .intercept, let plan { interceptResult(plan) }
            }
            .padding()
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Escape & intercept")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { MapToolsSettingsView() } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Escape and intercept settings")
            }
        }
        .sheet(isPresented: $typing) { TypeStormSheet { center.typed = $0; pickedID = $0.id } }
        // Another storm: its predecessor's routes must not stay on screen.
        .onChange(of: storm?.id) {
            run += 1
            working = false
            escape = nil
            plan = nil
            noPosition = nil
        }
        // Opened from the red button: on the warning, not on whatever was picked last.
        .onChange(of: center.asked, initial: true) { _, id in
            guard let id else { return }
            pickedID = id
            tool = .escape
            center.asked = nil
        }
        .onAppear { model.location.want("maptools") }
        .onDisappear { model.location.unwant("maptools") }
        .task { await center.keepPosition() }
        .task {
            await center.refreshStorms()
            if gallons == nil, let g = await center.estimatedGallons() { gallons = g; gallonsEstimated = true }
            _ = await center.freshPosition()
            // Only now it's known which storms and roads are near you.
            center.updateStorms()
            if let you = model.livePoint { await center.loadRoads(near: you) }
        }
    }

    private func check() {
        guard let storm else { return }
        working = true
        noPosition = nil
        run += 1
        let mine = run, tool = tool, gallons = gallons
        Task {
            await center.refreshStorms()
            guard let you = await center.freshPosition() else {
                guard mine == run else { return }
                // Old routes don't stay up as if they were an answer.
                escape = nil
                plan = nil
                noPosition = center.positionProblem() ?? PositionFix.missing
                working = false
                return
            }
            // The same storm, with its newest position.
            let s = center.storms.first { $0.id == storm.id } ?? storm
            if tool == .escape {
                let r = await center.escape(from: you, storm: s)
                guard mine == run else { return }
                escape = r
            } else {
                let r = await center.intercept(from: you, storm: s, gallons: gallons)
                guard mine == run else { return }
                plan = r
            }
            resultStorm = s
            checkedAt = Date()
            checkedFrom = you
            working = false
        }
    }

    private func show(_ route: MapToolsCore.Route) {
        center.showOnMap(route: route, storm: resultStorm)
        if fromMap { dismiss() }
    }

    // MARK: Inputs

    private var stormCard: some View {
        ChaseCard(title: "Storm", systemImage: "cloud.bolt.rain") {
            if let storm {
                Menu {
                    ForEach(center.storms) { s in Button("\(s.title), \(place(s))") { pickedID = s.id } }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(storm.title).font(.headline)
                            Text(place(storm))
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                TimelineView(.periodic(from: .now, by: 30)) { t in
                    Text(storm.motionText(now: t.date))
                        .foregroundStyle(storm.age(now: t.date) > TrackedStorm.oldAfter || storm.motion == .unknown ? Color.orange : Color.secondary)
                }
            } else {
                Text("No warned or radar storms within 200 miles in the data this app has. That doesn't mean there aren't any.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button { typing = true } label: { Label("Type in a storm", systemImage: "square.and.pencil").frame(minHeight: 44) }
                Spacer()
                if center.typed != nil {
                    Button("Remove typed storm", role: .destructive) { center.typed = nil }.frame(minHeight: 44)
                }
            }
        }
    }

    private func place(_ s: TrackedStorm) -> String {
        guard center.positionProblem() == nil, let you = center.fix?.point else { return "distance not known without your position" }
        let p = s.positions(at: Date()).min { Geo.distanceMiles(you, $0) < Geo.distanceMiles(you, $1) } ?? you
        return "\(Int(Geo.distanceMiles(you, p).rounded())) mi \(Compass.name(for: Geo.bearing(from: you, to: p))) of you"
    }

    /// How current your position is, all the time.
    private var positionLine: some View {
        TimelineView(.periodic(from: .now, by: 5)) { t in
            if let why = center.positionProblem(now: t.date) {
                Label(why, systemImage: "location.slash").foregroundStyle(.orange)
            } else if let f = center.fix {
                Label("Your position: \(RouteWords.ago(f.age(now: t.date))), good to about \(Int((f.accuracyMeters * 3.28084 / 10).rounded(.up) * 10)) feet", systemImage: "location")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var roadsCard: some View {
        let missing = model.livePoint.map { center.missingStates(near: $0) } ?? []
        if !missing.isEmpty || !center.loadProblems.isEmpty {
            ChaseCard(title: "Roads", systemImage: "road.lanes") {
                if !missing.isEmpty {
                    Label("No routing roads for \(missing.map { ChaseRegion.name($0) }.joined(separator: ", ")). Routes can't go there.",
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                ForEach(center.loadProblems.sorted { $0.key < $1.key }, id: \.key) { st, why in
                    Text("\(ChaseRegion.name(st)): \(why)").foregroundStyle(.orange)
                }
                NavigationLink { MapDownloadsView() } label: { Label("Download routing roads", systemImage: "arrow.down.circle").frame(minHeight: 44) }
            }
        }
    }

    private var fuelCard: some View {
        ChaseCard(title: "Fuel", systemImage: "fuelpump") {
            let tank = services.chase.module(MapToolsSettings.self).tankGallons
            HStack {
                ForEach([("E", 0.05), ("¼", 0.25), ("½", 0.5), ("¾", 0.75), ("F", 1.0)], id: \.0) { name, part in
                    Button { gallons = tank * part; gallonsEstimated = false } label: { Text(name).frame(maxWidth: .infinity, minHeight: 44) }
                        .buttonStyle(.bordered)
                        .tint(gallons.map { abs($0 - tank * part) < 0.01 } ?? false ? Color.accentColor : Color.secondary)
                }
            }
            Text(gallons.map { "About \(Int($0.rounded())) gallons" + (gallonsEstimated ? ", guessed from your last logged fill-up. Tap to correct it." : "") }
                 ?? "Tap your gauge so it can check your range.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    // MARK: Results

    private func notes(_ title: String, _ lines: [String], _ image: String, _ color: Color) -> some View {
        Group {
            if !lines.isEmpty {
                ChaseCard(title: title, systemImage: image) {
                    ForEach(lines, id: \.self) { Text($0) }
                }
                .foregroundStyle(color)
            }
        }
    }

    private var age: some View {
        TimelineView(.periodic(from: .now, by: 15)) { t in
            if let checkedAt {
                let old = t.date.timeIntervalSince(checkedAt), lost = center.positionProblem(now: t.date)
                let gone = checkedFrom.flatMap { a in center.fix.map { Geo.distanceMiles(a, $0.point) } } ?? 0
                VStack(alignment: .leading, spacing: 4) {
                    Label("Checked \(RouteWords.ago(old))" + (old > 180 ? ". Check again: you and the storm have moved." : ""), systemImage: "clock")
                        .foregroundStyle(old > 180 ? Color.orange : Color.secondary)
                    if gone > 0.5 {
                        Label("You're \(RouteWords.miles(gone)) from where these routes start. Check again.", systemImage: "location").foregroundStyle(.orange)
                    }
                    if let lost {
                        Label("Not current: \(lost) These routes start where you were.", systemImage: "location.slash").font(.headline).foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func escapeResult(_ c: EscapeCheck) -> some View {
        age
        if let s = c.situation {
            Text(situation(s)).font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading)
        }
        if let s = c.staying { Text(s).font(.title3).frame(maxWidth: .infinity, alignment: .leading) }
        notes("Be careful", c.cautions, "exclamationmark.triangle.fill", .orange)
        switch c.outcome {
        case .options(let list):
            ForEach(list) { o in
                RouteCard(title: "\(Compass.name(for: o.bearing).capitalized): \(RouteWords.minutes(o.route.seconds)), \(RouteWords.miles(o.route.miles))",
                          subtitle: o.side.title, route: o.route,
                          notes: ["Closest to the middle of any storm this app has: \(RouteWords.miles(o.closestMiles))."
                                  + (o.edgeMiles.map { " Closest to the edge of one on radar: \(RouteWords.miles($0))." } ?? "")]) { show(o.route) }
            }
        case .noWayOut:
            Text(EscapeCheck.shelter).font(.title2.bold()).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
            notes("Why there's none", c.why, "questionmark.circle", .primary)
        case .stormTooOld:
            Text("This storm's position is over an hour old. Pick a newer one.").font(.title3.bold())
        case .failed(let why):
            Text(why).font(.title3.bold())
            if let t = resultStorm?.towardDegrees {
                Text("Without roads this can't pick a route. The storm is moving \(Compass.name(for: t)), so the sides of its path are \(Compass.name(for: t + 90)) and \(Compass.name(for: t - 90)).")
            }
        }
        notes("Closed or bad roads left out", c.avoids, "road.lanes", .primary)
        notes("Rivers", c.barriers, "water.waves", .primary)
        notes("Not checked", c.notChecked, "questionmark.circle", .orange)
        Text(EscapeCheck.reminder).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func situation(_ s: EscapeCheck.Situation) -> String {
        switch s {
        case .inside: return "You're in this storm's danger area now."
        case .inPath(let m): return "You're in its path. Its danger area may reach you in about \(max(1, Int(m))) min."
        case .outside(let miles): return "If it keeps going the same way, its danger area passes \(RouteWords.miles(miles)) from you."
        }
    }

    @ViewBuilder
    private func interceptResult(_ p: InterceptPlan) -> some View {
        age
        notes("Be careful", p.cautions, "exclamationmark.triangle.fill", .orange)
        switch p.outcome {
        case .none(let why): Text(why).font(.title3.bold())
        case .candidates(let list):
            ForEach(list) { c in
                RouteCard(title: "\(RouteWords.minutes(c.route.seconds)), \(RouteWords.miles(c.route.miles)): there \(Int(c.waitMinutes)) min before it",
                          subtitle: "\(RouteWords.miles(c.offsetMiles)) right of its path. Arrive \(time(c.arrive)), storm \(time(c.stormThere)).",
                          route: c.route, notes: facts(c), cautions: c.cautions) { show(c.route) }
            }
        }
        notes("Not checked", p.notChecked, "questionmark.circle", .orange)
        Text("Storms turn, speed up and grow new cores. Keep your way out open and watch the sky.")
            .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    private func facts(_ c: InterceptPlan.Candidate) -> [String] {
        var out = ["\(c.waysOut) other \(c.waysOut == 1 ? "way" : "ways") out from there."]
        if let b = c.beforeSunset, let s = c.sunset { out.append(b ? "Before sunset (\(time(s)))." : "After sunset (\(time(s))): you'd be there in the dark.") }
        switch c.fuel {
        case .enough(let left): out.append("Fuel: about \(Int(left)) miles left when you get there.")
        case .low(let left): out.append("Low fuel: only about \(Int(left)) miles left when you get there.")
        case .notEnough: out.append("Not enough fuel to get there.")
        case .notKnown: out.append("Fuel not checked.")
        }
        return out
    }
}

/// One route: headline, roads in order, what to know, and Show on map.
private struct RouteCard: View {
    let title: String
    let subtitle: String
    let route: MapToolsCore.Route
    let notes: [String]
    var cautions: [String]?
    let show: () -> Void

    private var roads: String {
        var names: [String] = []
        for l in route.legs where l.miles >= 0.3 && names.last != l.road { names.append(l.road) }
        return names.joined(separator: " › ")
    }

    var body: some View {
        ChaseCard {
            Text(title).font(.title3.bold())
            Text(subtitle).font(.headline).foregroundStyle(.secondary)
            if !route.starts.isEmpty { Label(route.starts, systemImage: "arrow.up.circle.fill").font(.headline) }
            Text(roads)
            ForEach(route.avoids, id: \.self) { Label("Goes around: \($0)", systemImage: "arrow.triangle.branch") }
            ForEach(notes, id: \.self) { Text($0) }
            ForEach(cautions ?? route.cautions, id: \.self) { c in
                Label(c, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            BigButton(title: "Show on map", systemImage: "map", action: show)
        }
    }
}

/// Type in a storm from what you hear on the radio or see.
private struct TypeStormSheet: View {
    let done: (TrackedStorm) -> Void
    @ObservedObject var center = MapToolsCenter.shared
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var where_ = 225.0
    @State private var miles = 15.0
    @State private var known = true
    @State private var toward = 45.0
    @State private var mph = 35.0
    /// Waiting for a position, and why the last try didn't bring one.
    @State private var looking = false
    @State private var failed: String?
    @State private var placing: Task<Void, Never>?

    private static let points = stride(from: 0.0, to: 360, by: 22.5).map { $0 }

    /// Asks for a current position, and says why when there's none.
    private func look() async -> GeoPoint? {
        guard !looking else { return nil }
        looking = true
        failed = nil
        let you = await center.freshPosition()
        looking = false
        if you == nil { failed = center.positionProblem() ?? PositionFix.missing }
        return you
    }

    private func direction(_ title: String, _ value: Binding<Double>) -> some View {
        Picker(title, selection: value) {
            ForEach(Self.points, id: \.self) { Text(Compass.name(for: $0, style: .sixteen).capitalized).tag($0) }
        }
        .frame(minHeight: 44)
    }

    var body: some View {
        NavigationStack {
            Form {
                if looking {
                    Section { HStack(spacing: 10) { ProgressView(); Text("Looking for your position. The storm is placed from where you are.") } }
                } else if let failed {
                    Section {
                        Text("\(failed) The storm is placed from where you are, so it can't be used yet.").foregroundStyle(.orange)
                        Button { Task { _ = await look() } } label: { Label("Look for my position again", systemImage: "location").frame(minHeight: 44) }
                    }
                }
                Section("Where it is") {
                    direction("Direction from you", $where_)
                    Stepper("\(Int(miles)) miles from you", value: $miles, in: 1...100).frame(minHeight: 44)
                }
                Section {
                    Toggle("I know its motion", isOn: $known).frame(minHeight: 44)
                    if known {
                        direction("Moving toward", $toward)
                        Stepper("\(Int(mph)) mph", value: $mph, in: 5...90, step: 5).frame(minHeight: 44)
                    }
                } header: { Text("Where it's going") } footer: {
                    if known {
                        Text("Pick the way it's going, not where it comes from. This storm comes from the \(Compass.name(for: toward + 180, style: .sixteen)) and goes \(Compass.name(for: toward, style: .sixteen)).")
                    }
                }
            }
            .task { _ = await look() }
            // Closed while still looking: the storm isn't used.
            .onDisappear { placing?.cancel() }
            .navigationTitle("Type in a storm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use it") { placing = Task {
                        guard let you = await look(), !Task.isCancelled else { return }
                        done(TrackedStorm(id: "typed", title: "Storm you typed in", source: .typed,
                                          points: [Geo.destination(from: you, bearingDegrees: where_, miles: miles)], time: Date(),
                                          towardDegrees: known ? toward : nil, speedMPH: known ? mph : nil))
                        dismiss()
                    } }
                    .disabled(looking)
                }
            }
        }
    }
}

/// On the Radio tab while a tornado or severe thunderstorm warning is in range: one tap to the ways out.
struct EscapeButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let near = model.activeAlerts.filter { $0.inRange && ["Tornado Warning", "Severe Thunderstorm Warning"].contains($0.alert.event) }
        // The one you're inside of, then a tornado warning, then the nearest.
        let first = near.min { a, b in
            let x = (a.inside ? 0 : 1, a.alert.event == "Tornado Warning" ? 0 : 1, a.distanceMiles ?? 9999)
            let y = (b.inside ? 0 : 1, b.alert.event == "Tornado Warning" ? 0 : 1, b.distanceMiles ?? 9999)
            return x < y
        }
        if let first {
            BigButton(title: "Ways out of this storm", systemImage: "arrow.triangle.turn.up.right.diamond.fill", tint: .red) {
                MapToolsCenter.shared.asked = TrackedStorm(alert: first.alert)?.id
                model.open(.chase, section: MapToolsInfo.section)
            }
        }
    }
}
