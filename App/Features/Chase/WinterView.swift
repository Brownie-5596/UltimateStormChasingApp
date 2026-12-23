import SwiftUI
import UserNotifications
import StormRadioCore
import ChaseKit
import ChaseLogCore

/// Chase › Winter & recovery: wind chill timer, recovery timer and log, rope pull counter, tow-eye lookup.
struct WinterView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var log = ChaseLog.shared
    @State private var tempF: Double?
    @State private var windMph: Double?
    @State private var openRecovery: String?
    @State private var addGear = false

    private var glance: Bool { services.chase.display.glanceMode }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    windChillCard
                    recoveryCard
                    gearCard
                    ChaseCard(title: "Tow points", systemImage: "magnifyingglass") {
                        NavigationLink { TowEyeSearchView() } label: {
                            Label("Look up where a vehicle's tow eye goes", systemImage: "car.rear")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                        NavigationLink { GuideReaderView(path: "recovery/recovery-quick-card.md") } label: {
                            Label("Recovery quick card", systemImage: "book")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                    }
                    if !log.recoveries.isEmpty { pastRecoveries }
                }
                .padding()
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            // A live position while this screen is open: the nearest station and a recovery's place depend on it.
            .onAppear { AppModel.shared.location.want("winter") }
            .onDisappear { AppModel.shared.location.unwant("winter") }
            .navigationTitle("Winter & recovery")
            .navigationDestination(item: $openRecovery) { id in RecoveryEditView(recoveryID: id) }
            .sheet(isPresented: $addGear) { NavigationStack { GearEditView(gear: GearItem(kind: .kineticRope, name: ""), isNew: true) } }
        }
    }

    // MARK: Wind chill

    private var windChill: Double? {
        guard let t = tempF, let w = windMph else { return nil }
        return WeatherMath.feelsLikeColdF(tempF: t, windMph: w)
    }

    @ViewBuilder private var windChillCard: some View {
        ChaseCard(title: "Wind chill timer", systemImage: "thermometer.snowflake") {
            if let since = log.state.outsideSince, let plan = log.outsidePlan {
                Text("Outside for").font(.caption).foregroundStyle(.secondary)
                ElapsedText(since: since, font: .system(size: glance ? 72 : 52, weight: .bold, design: .rounded))
                if let wc = log.state.outsideWindChillF {
                    let noWind = log.state.outsideWindMph == nil
                    Text("\(noWind ? "Temperature" : "Wind chill") \(Int(wc.rounded()))° · \(plan.risk.title)").font(glance ? .title2.bold() : .headline)
                        .foregroundStyle(riskColor(plan.risk))
                    Text(plan.risk.frostbiteText)
                    if noWind {
                        Text("No wind was entered: with wind, frostbite comes faster than this.").font(.callout).foregroundStyle(.orange)
                    }
                } else {
                    Text("No temperature entered, so the frostbite risk isn't known.").font(glance ? .title2.bold() : .headline)
                        .foregroundStyle(.orange)
                }
                Text("Warm up by \(since.addingTimeInterval(plan.warmUpMinutes * 60).chaseLogClock)"
                     + (plan.headsUpMinutes.map { " (heads-up at \(since.addingTimeInterval($0 * 60).chaseLogClock))" } ?? ""))
                    .font(.callout).foregroundStyle(.secondary)
                BigButton(title: "I'm back inside", systemImage: "car.fill", tint: .green) { log.stopOutside() }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    NumberField(title: "Temperature", value: $tempF, unit: "°F", digits: 0, big: true)
                    NumberField(title: "Wind", value: $windMph, unit: "mph", digits: 0, big: true)
                    Spacer(minLength: 0)
                    if let wc = windChill {
                        let risk = FrostbiteRisk(windChillF: wc)
                        VStack(alignment: .trailing) {
                            Text("\(Int(wc.rounded()))°").font(.system(size: 48, weight: .bold, design: .rounded))
                                .foregroundStyle(riskColor(risk))
                            Text("wind chill").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let wc = windChill {
                    let risk = FrostbiteRisk(windChillF: wc)
                    Text("\(risk.title): \(risk.frostbiteText)").foregroundStyle(riskColor(risk))
                    if FrostbiteRisk.windMakesItFaster(windMph: windMph ?? 0) {
                        Text("Wind over 31 mph: frostbite can come faster than this.").font(.callout).foregroundStyle(.orange)
                    }
                }
                HStack {
                    Button {
                        Task {
                            // Fill in only a new, recent report: never old numbers as if they were current.
                            guard await log.fetchObservation(), let o = log.observation,
                                  ObservationChooser.isFresh(o, now: Date()) else { return }
                            tempF = o.tempF.map { $0.rounded() }
                            windMph = o.windMph.map { $0.rounded() }
                        }
                    } label: {
                        Label(log.observationLoading ? "Getting…" : "Nearest station", systemImage: "antenna.radiowaves.left.and.right")
                            .frame(minHeight: 36)
                    }
                    .disabled(log.observationLoading)
                    if let k = log.openChase?.kestrel.last, k.tempF != nil {
                        Button("Kestrel at \(k.time.chaseLogClock)", systemImage: "wind") {
                            tempF = k.tempF
                            windMph = k.gustMph ?? k.windMph ?? windMph
                        }
                    }
                }
                .buttonStyle(.bordered)
                if let e = log.observationError {
                    Text(log.observation == nil ? e : "\(e) This is the last report the app has:").font(.callout).foregroundStyle(.orange)
                }
                if let o = log.observation {
                    TimelineView(.periodic(from: .now, by: 60)) { ctx in
                        let age = ObservationChooser.age(o, now: ctx.date)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(StationText.summary(o, from: AppModel.shared.youPoint)).foregroundStyle(.secondary)
                            Text(age.text).foregroundStyle(age.old ? Color.orange : Color.secondary)
                            if o.windMph == nil {
                                Text("That station didn't report wind: enter the wind yourself.").foregroundStyle(.orange)
                            }
                            if let n = log.observationPlaceNote { Text(n).foregroundStyle(.orange) }
                        }
                        .font(.callout)
                    }
                }
                BigButton(title: "Going outside", systemImage: "figure.walk", tint: .blue) {
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
                    log.startOutside(windChillF: windChill ?? tempF, windMph: windMph)
                }
                Text("Reminds you to warm up (spoken and as a notification) before frostbite time, using the N W S wind chill and Environment Canada's frostbite times. Without a temperature it reminds you after \(log.settings.outsideReminderMinutes) minutes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func riskColor(_ r: FrostbiteRisk) -> Color {
        switch r {
        case .low: return .primary
        case .moderate: return .blue
        case .high: return .orange
        case .veryHigh, .severe: return .red
        case .extreme: return .purple
        }
    }

    // MARK: Recovery

    @ViewBuilder private var recoveryCard: some View {
        ChaseCard(title: "Recovery", systemImage: "car.2.fill") {
            if let r = log.runningRecovery {
                Text("Recovery running").font(.caption).foregroundStyle(.secondary)
                ElapsedText(since: r.start, font: .system(size: glance ? 72 : 52, weight: .bold, design: .rounded))
                Text(r.vehicle.title.isEmpty ? "Vehicle not entered yet" : r.vehicle.title).font(.headline)
                let pulls = r.gearUse.map(\.pulls).reduce(0, +)
                if pulls > 0 { Text("\(pulls) pull\(pulls == 1 ? "" : "s") so far") }
                HStack {
                    BigButton(title: "Open", systemImage: "square.and.pencil") { openRecovery = r.id }
                    if let rope = log.gear.first(where: { $0.kind == .kineticRope && !$0.retired }) {
                        BigButton(title: "+1 pull", systemImage: "plus.circle.fill", tint: .orange) { addPull(r, gear: rope) }
                    }
                }
            } else {
                Text("Helping someone stuck? Start the timer: it logs time, place, the vehicle, what worked and every rope pull.")
                    .font(.callout).foregroundStyle(.secondary)
                BigButton(title: "Start a recovery", systemImage: "stopwatch", tint: .orange) {
                    openRecovery = log.startRecovery().id
                }
            }
        }
    }

    private func addPull(_ r: RecoveryRecord, gear: GearItem) {
        log.change(r.id) { x in
            if let i = x.gearUse.firstIndex(where: { $0.gearID == gear.id }) { x.gearUse[i].pulls += 1 } else { x.gearUse.append(GearUse(gearID: gear.id, pulls: 1)) }
            if !x.methods.contains(.kineticRope) && gear.kind == .kineticRope { x.methods.append(.kineticRope) }
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    @ViewBuilder private var gearCard: some View {
        ChaseCard(title: "Recovery gear", systemImage: "lasso") {
            ForEach(log.gear.filter { !$0.retired }) { g in
                let st = log.status(g)
                NavigationLink { GearEditView(gear: g, isNew: false) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.name).font(.headline).foregroundStyle(.primary)
                            Text(g.kind.countsPulls ? "\(st.totalPulls) pulls · \(st.pullsSinceInspection) since inspection" : g.kind.title)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if st.replaceDue {
                            Label("Replace", systemImage: "exclamationmark.octagon.fill").foregroundStyle(.red)
                        } else if st.inspectDue {
                            Label("Inspect", systemImage: "eye.trianglebadge.exclamationmark").foregroundStyle(.orange)
                        }
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }
            }
            Button("Add gear", systemImage: "plus") { addGear = true }.buttonStyle(.bordered)
        }
    }

    @ViewBuilder private var pastRecoveries: some View {
        ChaseCard(title: "Recovery log (\(log.recoveries.count))", systemImage: "list.bullet") {
            ForEach(log.recoveries.prefix(20)) { r in
                NavigationLink { RecoveryEditView(recoveryID: r.id) } label: {
                    RecoveryRow(r: r).frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(.primary)
                Divider()
            }
        }
    }
}

struct RecoveryRow: View {
    let r: RecoveryRecord

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: r.isRunning ? "stopwatch" : (r.outcome == .freed ? "checkmark.circle.fill" : "car.2"))
                .foregroundStyle(r.isRunning ? .orange : (r.outcome == .freed ? .green : .secondary))
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.vehicle.title.isEmpty ? "Recovery" : r.vehicle.title).font(.headline)
                Text([r.start.formatted(date: .abbreviated, time: .shortened),
                      ChaseStats.durationText(seconds: r.durationSeconds()),
                      r.outcome.title,
                      r.place.isEmpty ? nil : r.place].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Recovery editor

struct RecoveryEditView: View {
    let recoveryID: String
    @ObservedObject private var log = ChaseLog.shared
    /// Always the saved copy, so a position or a pull added meanwhile is never overwritten.
    private var r: RecoveryRecord? { log.recoveries.first { $0.id == recoveryID } }
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let r {
                form(r)
            } else {
                ProgressView()
            }
        }
    }

    private func set(_ change: (inout RecoveryRecord) -> Void) {
        log.change(recoveryID, change)
    }

    private func bind<T>(_ kp: WritableKeyPath<RecoveryRecord, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { r?[keyPath: kp] ?? fallback }, set: { v in set { $0[keyPath: kp] = v } })
    }

    @ViewBuilder private func form(_ x: RecoveryRecord) -> some View {
        Form {
            Section {
                if x.isRunning {
                    ElapsedText(since: x.start)
                    Button("Done: stop the timer", systemImage: "stop.circle.fill") {
                        set {
                            $0.end = Date()
                            if $0.outcome == .ongoing { $0.outcome = .freed }
                        }
                        if let done = r { log.gearReminder(after: done) }
                    }
                    .font(.headline)
                } else {
                    LabeledContent("Took", value: ChaseStats.durationText(seconds: x.durationSeconds()))
                    Button("Restart the timer", systemImage: "play.circle") { set { $0.end = nil } }
                }
                DatePicker("Started", selection: bind(\.start, Date()))
                Picker("Outcome", selection: bind(\.outcome, .ongoing)) {
                    ForEach(RecoveryRecord.Outcome.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section("Vehicle") {
                Picker("Type", selection: bind(\.vehicle.kind, .car)) {
                    ForEach(VehicleInfo.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                TextField("Make", text: bind(\.vehicle.make, ""))
                TextField("Model", text: bind(\.vehicle.model, ""))
                TextField("Year", text: bind(\.vehicle.year, "")).keyboardType(.numberPad)
                TextField("Color", text: bind(\.vehicle.color, ""))
                TowEyeVerdictLine(make: x.vehicle.make, model: x.vehicle.model, year: x.vehicle.year)
                if !x.vehicle.make.isEmpty {
                    NavigationLink("Where's the tow eye?") {
                        TowEyeSearchView(initial: "\(x.vehicle.make) \(x.vehicle.model)".trimmingCharacters(in: .whitespaces))
                    }
                }
            }
            Section("Where") {
                TextField("Place (road, mile marker, county)", text: bind(\.place, ""))
                if let lat = x.lat, let lon = x.lon {
                    Text(String(format: "%.5f, %.5f", lat, lon)).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Stepper(value: Binding(get: { x.people ?? 0 }, set: { v in set { $0.people = v == 0 ? nil : v } }), in: 0...20) {
                    LabeledContent("People helped", value: x.people.map(String.init) ?? "–")
                }
            }
            Section("What you used") {
                ForEach(RecoveryMethod.allCases, id: \.self) { m in
                    Toggle(isOn: Binding(get: { x.methods.contains(m) }, set: { on in
                        set { if on { $0.methods.append(m) } else { $0.methods.removeAll { $0 == m } } }
                    })) {
                        Label(m.title, systemImage: m.systemImage)
                    }
                }
            }
            let pullGear = log.gear.filter { $0.kind.countsPulls && !$0.retired }
            if !pullGear.isEmpty {
                Section {
                    ForEach(pullGear) { g in
                        Stepper(value: Binding(get: { x.pulls(on: g.id) }, set: { v in
                            set {
                                if let i = $0.gearUse.firstIndex(where: { $0.gearID == g.id }) { $0.gearUse[i].pulls = v }
                                else { $0.gearUse.append(GearUse(gearID: g.id, pulls: v)) }
                                $0.gearUse.removeAll { $0.pulls <= 0 }
                            }
                        }), in: 0...50) {
                            LabeledContent(g.name, value: "\(x.pulls(on: g.id))")
                        }
                    }
                } header: {
                    Text("Pulls")
                } footer: {
                    Text("Every pull counts toward the gear's inspection and replacement reminders.")
                }
            }
            Section("Photos") {
                if !x.photos.isEmpty {
                    PhotoStrip(photos: x.photos) { p in log.removePhoto(p, fromRecovery: recoveryID) }
                }
                HStack {
                    PhotoAddButton(title: "Before") { d in log.addPhoto(d, toRecovery: recoveryID, kind: .before) }
                    PhotoAddButton(title: "After") { d in log.addPhoto(d, toRecovery: recoveryID, kind: .after) }
                }
            }
            Section("Notes") {
                TextField("What happened, what worked", text: bind(\.notes, ""), axis: .vertical).lineLimit(3...12)
            }
            Section {
                Button("Delete this recovery", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(x.vehicle.title.isEmpty ? "Recovery" : x.vehicle.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this recovery?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                log.delete(x)
                dismiss()
            }
        }
    }
}

// MARK: - Gear

struct GearEditView: View {
    @State var gear: GearItem
    let isNew: Bool
    @ObservedObject private var log = ChaseLog.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $gear.name)
                Picker("Kind", selection: $gear.kind) {
                    ForEach(GearItem.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                NumberField(title: "Rating", value: $gear.ratingLbs, unit: "lb", digits: 0)
                DatePicker("In service since", selection: Binding(get: { gear.inServiceSince ?? Date() }, set: { gear.inServiceSince = $0 }),
                           displayedComponents: .date)
            }
            if !isNew {
                let st = log.status(gear)
                Section("Status") {
                    if gear.kind.countsPulls {
                        LabeledContent("Pulls in total", value: "\(st.totalPulls)")
                        LabeledContent("Since last inspection", value: "\(st.pullsSinceInspection)")
                    }
                    LabeledContent("Last inspected", value: gear.lastInspected?.formatted(date: .abbreviated, time: .omitted) ?? "never")
                    ForEach(st.reasons, id: \.self) { Text($0).foregroundStyle(st.replaceDue ? .red : .orange) }
                    Button("Inspected it now, it's fine", systemImage: "checkmark.seal") {
                        gear.lastInspected = Date()
                        log.save(gear)
                    }
                }
            }
            Section {
                if gear.kind.countsPulls {
                    Stepper("Pulls before the app: \(gear.startingPulls)", value: $gear.startingPulls, in: 0...500)
                    Stepper("Inspect every \(gear.inspectEveryPulls) pull\(gear.inspectEveryPulls == 1 ? "" : "s")", value: $gear.inspectEveryPulls, in: 1...50)
                    Stepper(gear.replaceAfterPulls == 0 ? "No pull limit" : "Replace after \(gear.replaceAfterPulls) pulls",
                            value: $gear.replaceAfterPulls, in: 0...500)
                }
                Stepper(gear.inspectEveryDays == 0 ? "No inspection by date" : "Inspect every \(gear.inspectEveryDays) days",
                        value: $gear.inspectEveryDays, in: 0...365, step: 15)
                Stepper(gear.replaceAfterYears == 0 ? "No age limit" : "Replace after \(Fmt.number(gear.replaceAfterYears, digits: 0)) years",
                        value: $gear.replaceAfterYears, in: 0...15, step: 1)
                Toggle("Retired", isOn: $gear.retired)
            } header: {
                Text("Reminders")
            } footer: {
                Text("Check the maker's guidance for your rope. Inspect kinetic ropes after every pull: cuts, glazing, stiff or flattened spots.")
            }
            Section("Notes") {
                TextField("Notes", text: $gear.notes, axis: .vertical)
            }
            if !isNew {
                Section { Button("Delete", role: .destructive) { log.delete(gear); dismiss() } }
            }
        }
        .navigationTitle(isNew ? "New gear" : gear.name)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { log.save(gear); dismiss() }.disabled(gear.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onDisappear { if !isNew, log.gear.contains(where: { $0.id == gear.id }) { log.save(gear) } }
    }
}

// MARK: - Tow eye lookup

/// The tow-eye table, read once from the guides bundled with the app.
enum TowEyeTable {
    static let entries: [TowEyeEntry] = {
        guard let url = GuidesView.guidesRoot?.appendingPathComponent("recovery/tow-eye-lookup.csv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return TowEyeLookup.parse(text)
    }()
}

extension TowEyeVerdict {
    var color: Color {
        switch tone {
        case .go: return .green
        case .stop: return .red
        case .caution: return .orange
        }
    }

    var systemImage: String {
        switch self {
        case .pullOK: return "checkmark.circle.fill"
        case .frameHooks: return "checkmark.shield.fill"
        case .towOnly: return "xmark.octagon.fill"
        case .noPoint: return "phone.circle.fill"
        case .notStated: return "questionmark.circle.fill"
        }
    }
}

struct TowEyeSearchView: View {
    var initial = ""
    @State private var query = ""
    @State private var entries: [TowEyeEntry] = []

    var body: some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView("Tow-eye table missing", systemImage: "tablecells",
                                       description: Text("The table ships with the app's guides."))
            }
            let results = query.trimmingCharacters(in: .whitespaces).isEmpty ? [] : TowEyeLookup.search(query, in: entries)
            if !query.isEmpty && results.isEmpty && !entries.isEmpty {
                Text("Nothing for “\(query)”. Try just the make, or check the owner's manual (look up \"towing\" in the index).")
                    .foregroundStyle(.secondary)
            }
            ForEach(results) { e in
                VStack(alignment: .leading, spacing: 6) {
                    Text(e.title).font(.headline)
                    Label(e.verdict.title, systemImage: e.verdict.systemImage)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(e.verdict.color)
                    Text(e.verdict.advice).font(.callout.weight(.semibold))
                    if !e.manualSays.isEmpty {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("What the manual says").font(.caption).foregroundStyle(.secondary)
                            Text(e.manualSays)
                            manualLink(e)
                        }
                    }
                    Label(e.kineticRope, systemImage: "lasso")
                        .font(.callout)
                    if e.noAttachPoint && e.verdict != .noPoint {
                        Label("No front tow eye. Don't pull from the bumper.", systemImage: "exclamationmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                    row("Front tow eye", e.frontTowEye)
                    row("Stored", e.stored)
                    row("Cover on the bumper", e.frontCover)
                    if e.leftHandThread {
                        Label("Left-hand thread: turn counterclockwise to tighten.", systemImage: "arrow.counterclockwise")
                            .foregroundStyle(.orange)
                    } else {
                        row("Thread", e.thread)
                    }
                    row("Notes", e.notes)
                    Text(e.confidenceText).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            if query.isEmpty && !entries.isEmpty {
                Section("Makes in the table") {
                    ForEach(TowEyeLookup.makes(entries), id: \.self) { m in
                        Button(m) { query = m }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Make and model, like Ford F-150")
        .navigationTitle("Tow-eye lookup")
        .onAppear {
            if entries.isEmpty { entries = TowEyeTable.entries }
            if query.isEmpty { query = initial }
        }
    }

    @ViewBuilder private func manualLink(_ e: TowEyeEntry) -> some View {
        let page = e.manualPage.isEmpty ? "" : " (\(e.manualPage))"
        if let url = e.sourceURL {
            Link(destination: url) {
                Label((e.confidence.lowercased() == "manual" ? "Open the owner's manual" : "Open the source") + page,
                      systemImage: "book")
            }
            .font(.callout)
        } else if !page.isEmpty {
            Text("Owner's manual" + page).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func row(_ title: String, _ value: String) -> some View {
        if !value.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value)
            }
        }
    }
}

/// The recovery log's verdict line for the vehicle typed in (spec 21): one line, or one per year range when they differ.
struct TowEyeVerdictLine: View {
    var make: String
    var model: String
    var year: String

    var body: some View {
        let found = TowEyeLookup.rows(make: make, model: model, year: year, in: TowEyeTable.entries)
        let verdicts = Set(found.map(\.verdict))
        if verdicts.count == 1, let e = found.first {
            line(e.verdict, found.count == 1 ? e.verdictLine : e.verdict.title)
        } else if !found.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Depends on the model year or version:").font(.caption).foregroundStyle(.secondary)
                ForEach(found.prefix(4)) { e in
                    line(e.verdict, "\(e.model) (\(e.years)): \(e.verdict.title)")
                }
            }
        }
    }

    private func line(_ v: TowEyeVerdict, _ text: String) -> some View {
        Label(text, systemImage: v.systemImage)
            .font(.headline)
            .foregroundStyle(v.color)
    }
}
