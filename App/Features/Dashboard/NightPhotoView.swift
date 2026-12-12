import SwiftUI
import ChaseKit
import StormRadioCore
import DashboardCore

/// Dashboard › Night & photo: lightning safety countdown, sprite finder, moon and Milky Way, structure light,
/// post-storm sky, and your aurora tools.
struct NightPhotoView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = DashboardStore.shared
    @State private var pick = StormPick()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let r = store.region ?? store.resolveRegion() {
                        Text("For \(r.name)").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        LightningCountdownCard()
                        SpriteFinderCard(you: r.point)
                        MilkyWayCard(you: r.point)
                        StormPickCard(pick: $pick, you: r.point)
                        StructureLightCard(pick: pick, you: r.point)
                        PostStormCard(pick: pick, you: r.point)
                        AuroraCard()
                    } else {
                        ContentUnavailableView {
                            Label("Where are you?", systemImage: "location.slash")
                        } description: {
                            Text("Turn on the radio's power button, allow location, or pick a place on the Weather wall.")
                        } actions: {
                            Button("Find me now") { store.requestLocationIfNeeded() }.buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding()
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Night & photo")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                store.requestLocationIfNeeded()
                while !Task.isCancelled {
                    await store.refresh([.storms])
                    try? await Task.sleep(nanoseconds: 120_000_000_000)
                }
            }
            .onAppear { AppModel.shared.location.want("dashboard.night", precise: false) }
            .onDisappear { AppModel.shared.location.unwant("dashboard.night") }
        }
    }
}

// MARK: - Lightning safety

struct LightningCountdownCard: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = DashboardStore.shared
    @State private var flashAt: Date?
    @State private var lastMiles: Double?

    private var minutes: Int { services.chase.module(DashboardSettings.self).lightningMinutes }

    var body: some View {
        DashCard(title: "Lightning safety", systemImage: "bolt.shield") {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = LightningSafety.remaining(since: store.lastStrike, minutes: minutes, now: ctx.date)
                VStack(alignment: .leading, spacing: 6) {
                    if left > 0 {
                        Text("Stay in the truck").font(.title2.weight(.bold)).foregroundStyle(.red)
                        Text(String(format: "%d:%02d", Int(left) / 60, Int(left) % 60))
                            .font(.system(size: 72, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.red)
                        Text("Restarts with every close strike. You'll hear an all-clear when it runs out.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text(store.lastStrike == nil ? "No close strikes logged" : "Safe to go back out")
                            .font(.title2.weight(.bold)).foregroundStyle(store.lastStrike == nil ? Color.primary : Color.green)
                        Text("Tap the red button after a close strike (thunder within about 10 miles) to start the \(minutes)-minute countdown.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if let flashAt {
                        Text(String(format: "Counting: %.0f s", ctx.date.timeIntervalSince(flashAt)))
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                }
            }
            HStack(spacing: 10) {
                DashButton(title: "Close strike now", systemImage: "bolt.fill", tint: .red) { store.lastStrike = Date() }
                if flashAt == nil {
                    DashButton(title: "Saw a flash", systemImage: "stopwatch", tint: .orange) { flashAt = Date() }
                } else {
                    DashButton(title: "Heard thunder", systemImage: "speaker.wave.3.fill", tint: .orange) { heardThunder() }
                }
            }
            if let m = lastMiles {
                Text(String(format: "Last flash-to-bang: %.1f miles away%@", m, LightningSafety.isClose(miles: m) ? " (close: countdown restarted)" : ""))
                    .font(.callout)
            }
            if store.lastStrike != nil {
                Button("Clear the countdown", role: .destructive) { store.lastStrike = nil }.frame(minHeight: 44)
            }
        }
    }

    private func heardThunder() {
        guard let f = flashAt else { return }
        let miles = LightningSafety.miles(flashToBangSeconds: Date().timeIntervalSince(f))
        lastMiles = miles
        flashAt = nil
        if LightningSafety.isClose(miles: miles) { store.lastStrike = Date() }
    }
}

// MARK: - Sprite finder

struct SpriteFinderCard: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = DashboardStore.shared
    let you: GeoPoint

    var body: some View {
        let s = services.chase.module(DashboardSettings.self)
        let now = Date()
        let cond = SpriteConditions(sunAltitude: Astro.sun(now, at: you).altitude, moon: Astro.moon(now, at: you))
        let targets = SpriteFinder.targets(cells: store.storms?.value.cells ?? [], from: you, minMiles: s.spriteMinMiles,
                                           maxMiles: s.spriteMaxMiles, conditions: cond)
        DashCard(title: "Sprite finder", systemImage: "sparkles",
                 trailing: store.storms.map { AnyView(AgeText(date: $0.fetchedAt, staleAfter: 600)) }) {
            Text(cond.summary).font(.headline)
            if !cond.isDark, let dark = darkTime(now) {
                Text("Dark enough after \(DashFormat.clock(dark, tz: store.timeZone)).").font(.callout)
            }
            if store.storms == nil {
                Text(store.errors["storms"] ?? "Loading storms…").foregroundStyle(.secondary)
            } else if targets.isEmpty {
                Text("No storm systems \(Int(s.spriteMinMiles))–\(Int(s.spriteMaxMiles)) miles away right now.").foregroundStyle(.secondary)
            }
            ForEach(targets.prefix(5)) { t in SpriteTargetRow(target: t, you: you) }
            Text("Sprites come from big, lightning-heavy storm systems 60–250 miles away. Aim above the storm, 20–85 mm lens, high ISO, video or 1–4 second exposures; set the camera clock to GPS time. (NASA Spritacular)")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func darkTime(_ now: Date) -> Date? {
        Astro.crossings(from: now, to: now.addingTimeInterval(14 * 3600), threshold: -12) { Astro.sun($0, at: you).altitude }
            .first { !$0.rising }?.time
    }
}

struct SpriteTargetRow: View {
    @ObservedObject private var store = DashboardStore.shared
    let target: SpriteTarget
    let you: GeoPoint

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                BearingArrow(degrees: target.bearing, size: 26).foregroundStyle(.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Aim \(Compass.name(for: target.bearing, style: .sixteen)) (\(Int(target.bearing.rounded()))°), \(Int(target.miles.rounded())) miles")
                        .font(.headline)
                    Text("Look \(Int(target.aimLow.rounded()))–\(Int(target.aimHigh.rounded()))° up (brightest near \(Int(target.aimMid.rounded()))°); the anvil top is about \(Int(target.anvilTop.rounded()))°.")
                        .font(.callout)
                    Text("\(target.complex.cells.count) storm\(target.complex.cells.count == 1 ? "" : "s"), \(Int(target.complex.flashRate.rounded())) flashes a minute")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack {
                    Text("\(Int(target.score.rounded()))").font(.title2.weight(.bold).monospacedDigit())
                    Text("score").font(.caption2).foregroundStyle(.secondary)
                }
            }
            ForEach(target.notes, id: \.self) { n in Label(n, systemImage: "info.circle").font(.caption).foregroundStyle(.orange) }
            HStack {
                if let sight = store.sightlines[target.id] {
                    Label(sight.text, systemImage: sight == .clear ? "checkmark.circle" : "cloud").font(.callout)
                        .foregroundStyle(sight == .clear ? Color.green : (sight == .blocked ? Color.red : Color.orange))
                }
                Spacer()
                Button {
                    Task { await store.checkSightline(target, from: you) }
                } label: {
                    if store.loading.contains("sight-\(target.id)") { ProgressView() } else { Label("Check clear sky", systemImage: "eye") }
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemBackground)))
    }
}

// MARK: - Moon and Milky Way

struct MilkyWayCard: View {
    @ObservedObject private var store = DashboardStore.shared
    let you: GeoPoint
    @State private var night = Date()
    @State private var plan: MilkyWayNight?

    private var key: String { "\(Int(night.timeIntervalSince1970 / 86_400))|\(Int(you.lat * 10))|\(Int(you.lon * 10))" }

    var body: some View {
        DashCard(title: "Moon and Milky Way", systemImage: "moon.stars") {
            DatePicker("Night of", selection: $night, displayedComponents: .date).font(.headline)
            if let p = plan {
                let tz = store.timeZone
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                    StatBox(label: "Dark (sun 18° down)", value: DashFormat.clock(p.dark, tz: tz))
                    StatBox(label: "Dawn twilight", value: DashFormat.clock(p.dawn, tz: tz))
                    StatBox(label: "Moon", value: "\(p.moonPhaseName), \(Int((p.moonIllumination * 100).rounded()))%")
                    StatBox(label: "Moonrise", value: DashFormat.dayClock(p.moonRise, tz: tz))
                    StatBox(label: "Moonset", value: DashFormat.dayClock(p.moonSet, tz: tz))
                    StatBox(label: "Core highest tonight", value: p.coreMaxAltitude.map { "\(Int($0.rounded()))°" } ?? "Below horizon")
                }
                Text(p.verdict).font(.headline).foregroundStyle(p.windows.isEmpty ? Color.secondary : Color.green)
                ForEach(p.windows, id: \.start) { w in
                    Text("\(DashFormat.clock(w.start, tz: tz)) – \(DashFormat.clock(w.end, tz: tz)): core up, dark, no bright moon")
                        .font(.callout.monospacedDigit())
                }
                if let b = p.best, let az = p.bestAzimuth, let alt = p.bestAltitude {
                    HStack {
                        BearingArrow(degrees: az).foregroundStyle(.purple)
                        Text("Best at \(DashFormat.clock(b, tz: tz)): core \(Compass.name(for: az, style: .sixteen)) (\(Int(az.rounded()))°), \(Int(alt.rounded()))° up.")
                            .font(.callout)
                    }
                }
                Text("From here the core never gets above about \(Int(p.latitudeLimit.rounded()))°: you need a clear, dark southern horizon (core season is about March to October).")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task(id: key) {
            // Plan from local noon of the picked day.
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = store.timeZone
            let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: night) ?? night
            plan = MilkyWay.plan(night: noon, at: you)
        }
    }
}

// MARK: - Which storm (shared by structure light and post-storm sky)

struct StormPick: Equatable {
    var manual = false
    var bearing: Double = 270
    var miles: Double = 20
    var heading: Double = 45
}

/// The storm the light and sky planners use: the top nearby ProbSevere storm, or one you set.
struct PickedStorm {
    var bearing: Double
    var miles: Double
    var heading: Double?
    var strong: Bool
    var label: String
}

@MainActor
func pickedStorm(_ pick: StormPick, you: GeoPoint, store: DashboardStore) -> PickedStorm? {
    if pick.manual {
        return PickedStorm(bearing: pick.bearing, miles: pick.miles, heading: pick.heading, strong: true,
                           label: "Your storm: \(Compass.abbreviation(for: pick.bearing)) \(Int(pick.miles)) mi")
    }
    guard let n = ProbSevere.nearby(store.storms?.value.cells ?? [], to: you, within: 100).first else { return nil }
    return PickedStorm(bearing: n.bearing, miles: n.miles,
                       heading: n.cell.headingDegrees ?? store.bestKinematics?.summary.motion?.rightMover.towardDirection,
                       strong: n.cell.probSevere >= 50 || (n.cell.flashRate ?? 0) >= 10,
                       label: "Top nearby storm: \(Compass.abbreviation(for: n.bearing)) \(Int(n.miles.rounded())) mi, ProbSevere \(Int(n.cell.probSevere))%")
}

struct StormPickCard: View {
    @ObservedObject private var store = DashboardStore.shared
    @Binding var pick: StormPick
    let you: GeoPoint

    private let points = stride(from: 0.0, to: 360, by: 22.5).map { $0 }

    var body: some View {
        DashCard(title: "Which storm", systemImage: "scope") {
            Picker("Storm", selection: $pick.manual) {
                Text("Top nearby storm").tag(false)
                Text("Set it myself").tag(true)
            }
            .pickerStyle(.segmented)
            if pick.manual {
                Picker("Storm is to my", selection: $pick.bearing) {
                    ForEach(points, id: \.self) { d in Text(Compass.name(for: d, style: .sixteen).capitalized).tag(d) }
                }
                .frame(minHeight: 44)
                Stepper("About \(Int(pick.miles)) miles away", value: $pick.miles, in: 2...150, step: 2).frame(minHeight: 44)
                Picker("It's moving toward the", selection: $pick.heading) {
                    ForEach(points, id: \.self) { d in Text(Compass.name(for: d, style: .sixteen).capitalized).tag(d) }
                }
                .frame(minHeight: 44)
            } else if let p = pickedStorm(pick, you: you, store: store) {
                Text(p.label).font(.callout)
            } else {
                Text("No ProbSevere storm within 100 miles. Set one yourself to plan the light.").foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Structure light

struct StructureLightCard: View {
    @ObservedObject private var store = DashboardStore.shared
    let pick: StormPick
    let you: GeoPoint

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let sun = Astro.sun(ctx.date, at: you)
            let storm = pickedStorm(pick, you: you, store: store)
            let plan = StructureLightPlanner.plan(sun: sun, stormBearing: storm?.bearing, stormHeading: storm?.heading)
            DashCard(title: "Structure light", systemImage: "sun.haze") {
                HStack(spacing: 18) {
                    VStack {
                        BearingArrow(degrees: plan.litSide, size: 30).foregroundStyle(.orange)
                        Text("Sun \(Compass.abbreviation(for: sun.azimuth)) \(Int(sun.altitude.rounded()))° up").font(.caption)
                    }
                    VStack {
                        BearingArrow(degrees: plan.lookToward, size: 30).foregroundStyle(.blue)
                        Text("Look \(Compass.abbreviation(for: plan.lookToward))").font(.caption)
                    }
                    if let u = plan.updraftSide {
                        VStack {
                            BearingArrow(degrees: u, size: 30).foregroundStyle(.red)
                            Text("Updraft side \(Compass.abbreviation(for: u))").font(.caption)
                        }
                    }
                    Spacer()
                    if plan.goldenHour { Label("Golden hour", systemImage: "sun.horizon.fill").foregroundStyle(.orange).font(.headline) }
                }
                if let c = plan.current { Text("From where you are now, the storm is \(c).").font(.headline) }
                ForEach(plan.advice, id: \.self) { a in Label(a, systemImage: "camera").font(.callout) }
            }
        }
    }
}

// MARK: - Post-storm sky

struct PostStormCard: View {
    @ObservedObject private var store = DashboardStore.shared
    let pick: StormPick
    let you: GeoPoint

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let sun = Astro.sun(ctx.date, at: you)
            let sunset = SunTimes.nextSunset(after: ctx.date.addingTimeInterval(-20 * 60), at: you, timeZone: store.timeZone)
            let storm = pickedStorm(pick, you: you, store: store)
            DashCard(title: "Post-storm sky", systemImage: "rainbow") {
                if let storm {
                    let hints = PostStormSky.hints(sun: sun, minutesToSunset: sunset.map { $0.timeIntervalSince(ctx.date) / 60 },
                                                   stormBearing: storm.bearing, stormMiles: storm.miles,
                                                   stormHeading: storm.heading, strongStorm: storm.strong)
                    if hints.isEmpty {
                        Text("Nothing special expected with the storm where it is now. Rainbows need the sun low behind you and rain in front; mammatus and sunset color need a departing storm.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(hints) { h in
                        HStack(alignment: .top, spacing: 10) {
                            if let d = h.lookToward { BearingArrow(degrees: d).foregroundStyle(.purple) }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(h.title).font(.headline)
                                    Text(h.likelihoodText).font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 2)
                                        .background(Capsule().fill(h.likelihood >= 0.66 ? Color.green.opacity(0.3) : Color.yellow.opacity(0.3)))
                                }
                                Text(h.detail).font(.callout)
                            }
                        }
                    }
                } else {
                    Text("Pick a storm above to get rainbow, mammatus and sunset-light hints.").foregroundStyle(.secondary)
                }
                if let sunset, sunset > ctx.date {
                    Text("Sunset \(DashFormat.clock(sunset, tz: store.timeZone))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Aurora

struct AuroraCard: View {
    @EnvironmentObject var services: ChaseServices
    @State private var web: WebLink?

    var body: some View {
        DashCard(title: "Aurora", systemImage: "sparkles.rectangle.stack") {
            let links = services.chase.module(DashboardSettings.self).auroraLinks
            ForEach(links) { l in
                if let url = URL(string: l.url) { LinkRow(title: l.title, url: url, open: $web) }
            }
            Text("Add your own aurora tools in Settings › Chasing › Dashboard › Aurora tools.").font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $web) { SafariView(url: $0.url).ignoresSafeArea() }
    }
}
