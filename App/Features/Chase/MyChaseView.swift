import SwiftUI
import StormRadioCore
import ChaseKit
import ChaseLogCore

/// Chase › My chase: the big MARK button, the open chase, fatigue and quick entry.
struct MyChaseView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var log = ChaseLog.shared
    @State private var startSheet = false
    @State private var endConfirm = false
    @State private var sheet: QuickSheet?
    @State private var editingMark: ChaseMark?

    enum QuickSheet: String, Identifiable {
        case journal, kestrel, fuel, expense
        var id: String { rawValue }
    }

    private var glance: Bool { services.chase.display.glanceMode }
    private var settings: ChaseLogSettings { services.chase.module(ChaseLogSettings.self) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    MarkButton(glance: glance)
                    PositionStatusView()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let m = log.lastMark, Date().timeIntervalSince(m.time) < 120 {
                        LastMarkCard(mark: m, askLabel: settings.askLabelAfterMark) { editingMark = m }
                    }
                    chaseCard
                    if log.openChase != nil { insideNowCard }
                    if log.openChase != nil { fatigueCard }
                    if let c = log.openChase { quickEntry(c) }
                    if log.runningRecovery != nil || log.state.outsideSince != nil { timersCard }
                    recentMarks
                }
                .padding()
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .background(KeyMarkShortcuts())
            // Your position while this screen is open (asks for permission the first time), monitoring or not.
            .onAppear { model.location.want("chase") }
            .onDisappear { model.location.unwant("chase") }
            .navigationTitle("My chase")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { ChaseLogSettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Chase log settings")
                }
            }
            .sheet(isPresented: $startSheet) { StartChaseSheet() }
            .sheet(item: $sheet) { s in
                if let c = log.openChase {
                    switch s {
                    case .journal: JournalEntrySheet(chaseID: c.id)
                    case .kestrel: KestrelEntrySheet(chaseID: c.id)
                    case .fuel: FuelEntrySheet(chaseID: c.id)
                    case .expense: ExpenseEntrySheet(chaseID: c.id)
                    }
                }
            }
            .sheet(item: $editingMark) { m in MarkEditSheet(mark: m) }
            .confirmationDialog("End this chase?", isPresented: $endConfirm, titleVisibility: .visible) {
                Button("End chase") { log.endChase() }
            } message: {
                Text("The log keeps everything. You can still edit the chase afterwards.")
            }
        }
    }

    // MARK: Chase card

    @ViewBuilder private var chaseCard: some View {
        if let c = log.openChase {
            ChaseCard(title: c.title, systemImage: "flag.checkered") {
                Text("Started \(c.start.chaseLogClock)\(c.autoStarted ? " (automatically)" : "")").foregroundStyle(.secondary)
                if !model.monitoring {
                    Label("Monitoring is off: the track still records during this chase, but the radio isn't listening for warnings.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("Turn monitoring on") { model.startMonitoring() }.buttonStyle(.bordered)
                }
                StatGrid {
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        StatTile(value: ChaseStats.durationText(seconds: ctx.date.timeIntervalSince(c.start)), caption: "out")
                    }
                    StatTile(value: c.summary.map { "\(Int($0.miles.rounded())) mi" } ?? "…", caption: "driven")
                    StatTile(value: "\(log.marks(in: c).count)", caption: "marks")
                    StatTile(value: "\(c.summary?.warningsInside.count ?? 0)", caption: "warnings you've been inside")
                    if let sunset = c.summary?.sunset { StatTile(value: sunset.chaseLogClock, caption: "sunset") }
                }
                HStack {
                    NavigationLink { ChaseDetailView(chaseID: c.id) } label: {
                        Label("Chase details", systemImage: "list.bullet.rectangle").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    Button(role: .destructive) { endConfirm = true } label: {
                        Label("End chase", systemImage: "stop.circle").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
        } else {
            ChaseCard(title: "No chase open", systemImage: "flag") {
                Text(settings.autoStart && !settings.homes.isEmpty
                     ? "A chase starts by itself when you leave home with monitoring on. Or start one now."
                     : "Start a chase to log your route, warnings, reports and notes. Marks work any time.")
                    .foregroundStyle(.secondary)
                BigButton(title: "Start a chase", systemImage: "flag.checkered", tint: .green) { startSheet = true }
                if let last = log.chases.first {
                    NavigationLink { ChaseDetailView(chaseID: last.id) } label: {
                        Label("Last chase: \(last.title)", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
        }
    }

    // MARK: Warnings inside now

    @ViewBuilder private var insideNowCard: some View {
        let inside = model.activeAlerts.filter { $0.inside && WarningArchive.isWarning($0.alert.event) }
        if !inside.isEmpty {
            ChaseCard(title: "You're inside", systemImage: "exclamationmark.triangle.fill") {
                ForEach(inside) { info in
                    HStack {
                        Circle().fill(Theme.color(forEvent: info.alert.event)).frame(width: 14, height: 14)
                        Text(info.title).font(.headline)
                        Spacer()
                        if let end = info.alert.endTime { Text("until \(end.chaseLogClock)").foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    // MARK: Fatigue

    private var fatigueCard: some View {
        ChaseCard(title: "Fatigue", systemImage: "bed.double") {
            TimelineView(.periodic(from: .now, by: 60)) { ctx in
                if let f = log.fatigueStatus(now: ctx.date) {
                    StatGrid {
                        StatTile(value: f.awakeHours.map { String(format: "%.1f h", $0) } ?? "—", caption: "awake",
                                 tint: (f.awakeHours ?? 0) >= settings.awakeWarnHours ? .orange : .primary)
                        StatTile(value: String(format: "%.1f h", f.drivingHours), caption: "driving")
                        StatTile(value: ChaseStats.durationText(seconds: f.minutesSinceStop * 60), caption: "since your last stop",
                                 tint: f.minutesSinceStop >= settings.breakEveryHours * 60 ? .orange : .primary)
                        if let h = f.driveHome { StatTile(value: String(format: "%.1f h", h.hours), caption: "drive to \(h.homeName)") }
                    }
                }
            }
            HStack {
                Button { log.headingHomeCheck() } label: {
                    Label("Heading home?", systemImage: "house").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                WakeTimeButton()
            }
            if let text = log.homeCheck { Text(text).font(.callout) }
        }
    }

    // MARK: Quick entry

    private func quickEntry(_ c: ChaseRecord) -> some View {
        ChaseCard(title: "Add to the log", systemImage: "square.and.pencil") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: glance ? 220 : 150), spacing: 8)], spacing: 8) {
                quick("Journal note", "text.bubble") { sheet = .journal }
                quick("Kestrel reading", "thermometer.medium") { sheet = .kestrel }
                quick("Fuel", "fuelpump") { sheet = .fuel }
                quick("Other cost", "dollarsign.circle") { sheet = .expense }
                NavigationLink { DecisionJournalView(chaseID: c.id) } label: {
                    Label("Decision journal", systemImage: "scope").frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                NavigationLink { ReportLinksView() } label: {
                    Label("Report it", systemImage: "megaphone").frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func quick(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: image).frame(maxWidth: .infinity, minHeight: 48) }
            .buttonStyle(.bordered)
    }

    // MARK: Timers

    private var timersCard: some View {
        ChaseCard(title: "Timers", systemImage: "timer") {
            if let r = log.runningRecovery {
                HStack {
                    Label("Recovery", systemImage: "car.2").font(.headline)
                    Spacer()
                    ElapsedText(since: r.start, font: .title2.monospacedDigit().bold())
                }
            }
            if let since = log.state.outsideSince, let plan = log.outsidePlan {
                HStack {
                    Label("Outside (warm up at \(Int(plan.warmUpMinutes.rounded())) min)", systemImage: "snowflake").font(.headline)
                    Spacer()
                    ElapsedText(since: since, font: .title2.monospacedDigit().bold())
                }
            }
            Button { model.open(.chase, section: ChaseLogInfo.Section.winter) } label: { Label("Open Winter & recovery", systemImage: "arrow.right.circle") }
        }
    }

    // MARK: Recent marks

    @ViewBuilder private var recentMarks: some View {
        let recent = Array(log.marks.suffix(8).reversed())
        if !recent.isEmpty {
            ChaseCard(title: "Recent marks", systemImage: "mappin.and.ellipse") {
                ForEach(recent) { m in
                    Button { editingMark = m } label: { MarkRow(mark: m) }.buttonStyle(.plain)
                    if m.id != recent.last?.id { Divider() }
                }
            }
        }
    }
}

/// The big red MARK button.
struct MarkButton: View {
    var glance: Bool
    @ObservedObject private var log = ChaseLog.shared
    @State private var pulse = false

    var body: some View {
        Button {
            log.mark(source: .screen)
            withAnimation(.easeOut(duration: 0.15)) { pulse = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation { pulse = false } }
        } label: {
            VStack(spacing: 4) {
                Text("MARK").font(.system(size: glance ? 64 : 52, weight: .black, design: .rounded))
                Text("time, place and heading").font(.callout).opacity(0.85)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: glance ? 170 : 140)
            .background(RoundedRectangle(cornerRadius: 22).fill(pulse ? Color.orange : Color.red))
            .scaleEffect(pulse ? 0.97 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mark this moment")
    }
}

/// Hidden buttons so a shutter remote / clicker / keyboard marks while this screen is open (the app-wide keyboard
/// reader does the same elsewhere; the two don't double up).
struct KeyMarkShortcuts: View {
    var body: some View {
        ZStack {
            ForEach(Array([KeyEquivalent.return, .space, .downArrow, .rightArrow, .upArrow, .leftArrow].enumerated()), id: \.offset) { _, key in
                Button("") { ChaseLog.shared.markSources.keyPressed() }
                    .keyboardShortcut(key, modifiers: [])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// The mark just made, with one-tap labels.
struct LastMarkCard: View {
    let mark: ChaseMark
    let askLabel: Bool
    let onEdit: () -> Void
    @ObservedObject private var log = ChaseLog.shared

    var body: some View {
        ChaseCard {
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
                VStack(alignment: .leading) {
                    Text("Marked \(mark.time.chaseLogClockSeconds)").font(.headline)
                    Text(mark.lat == nil ? "Waiting for GPS…" : position).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Note", systemImage: "square.and.pencil", action: onEdit).buttonStyle(.bordered)
                Button { log.clearLastMark() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                    .accessibilityLabel("Hide")
            }
            if askLabel {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(MarkLabels.all) { l in
                            Button {
                                var m = mark
                                m.label = m.label == l.name ? nil : l.name
                                log.update(m)
                            } label: {
                                IconLabel(l.name.capitalized, icon: l.systemImage).padding(.horizontal, 6).frame(minHeight: 40)
                            }
                            .buttonStyle(.bordered)
                            .tint(mark.label == l.name ? .accentColor : .secondary)
                        }
                    }
                }
            }
        }
    }

    private var position: String {
        guard var s = mark.positionText else { return "" }
        if let h = mark.heading { s += " · heading \(Int(h.rounded()))°" }
        if let v = mark.speed { s += String(format: " · %.0f mph", v * 2.236936) }
        return s
    }
}

struct MarkRow: View {
    let mark: ChaseMark

    var body: some View {
        HStack(spacing: 10) {
            IconImage(MarkLabels.systemImage(for: mark.label)).frame(width: 28).foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(mark.label?.capitalized ?? "Mark").font(.headline)
                Text("\(mark.time.formatted(date: .abbreviated, time: .standard)) · \(mark.source.title)")
                    .font(.caption).foregroundStyle(.secondary)
                if let n = mark.note, !n.isEmpty { Text(n).font(.callout).lineLimit(2) }
            }
            Spacer()
            if mark.lat == nil { Image(systemName: "location.slash").foregroundStyle(.secondary) }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// Edit a mark's label and note (typed or dictated with the keyboard's microphone).
struct MarkEditSheet: View {
    @State var mark: ChaseMark
    @Environment(\.dismiss) private var dismiss
    @State private var customLabel = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Time", value: mark.time.formatted(date: .abbreviated, time: .standard))
                    if let lat = mark.lat, let lon = mark.lon {
                        LabeledContent("Place", value: String(format: "%.5f, %.5f", lat, lon))
                        if let d = mark.positionDelaySeconds, abs(d) >= 30, let t = mark.positionText {
                            Text(t).font(.caption).foregroundStyle(.orange)
                        }
                    } else {
                        Text("No GPS position for this mark.").foregroundStyle(.secondary)
                    }
                    if let h = mark.heading { LabeledContent("Heading", value: "\(Int(h.rounded()))°") }
                    LabeledContent("From", value: mark.source.title)
                }
                Section("Label") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], spacing: 8) {
                        ForEach(MarkLabels.all) { l in
                            Button {
                                mark.label = mark.label == l.name ? nil : l.name
                            } label: {
                                IconLabel(l.name.capitalized, icon: l.systemImage).frame(maxWidth: .infinity, minHeight: 40)
                            }
                            .buttonStyle(.bordered)
                            .tint(mark.label == l.name ? .accentColor : .secondary)
                        }
                    }
                    TextField("Other label", text: $customLabel)
                        .onSubmit { if !customLabel.isEmpty { mark.label = customLabel.lowercased() } }
                }
                Section {
                    TextField("Note", text: Binding(get: { mark.note ?? "" }, set: { mark.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text("Note")
                } footer: {
                    Text("Tip: tap the keyboard's microphone to dictate. (Recording audio would change how the radio plays sound, so the app doesn't record voice notes.)")
                }
                Section {
                    Button("Delete mark", role: .destructive) {
                        ChaseLog.shared.delete(mark)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Mark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if !customLabel.isEmpty { mark.label = customLabel.lowercased() }
                        ChaseLog.shared.update(mark)
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let l = mark.label, !MarkLabels.all.contains(where: { $0.name == l }) { customLabel = l }
            }
        }
    }
}

/// Start a chase, with an optional wake-up time for the fatigue tracker.
struct StartChaseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ChaseRecord.defaultTitle(start: Date())
    @State private var setWake = true
    @State private var wake = StartChaseSheet.defaultWake()

    static func defaultWake() -> Date {
        Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Title", text: $title) }
                Section {
                    Toggle("I know when I woke up", isOn: $setWake)
                    if setWake { DatePicker("Woke up", selection: $wake, in: ...Date(), displayedComponents: [.date, .hourAndMinute]) }
                } footer: {
                    Text("Used for the fatigue tracker: hours awake and the drive home check.")
                }
                Section {
                    Text("Starting a chase turns the radio's monitoring on if it's off: that's what records the GPS track.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Start a chase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        ChaseLog.shared.startChase(wakeTime: setWake ? wake : nil, title: title.isEmpty ? nil : title)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Set or change the wake-up time of the open chase.
struct WakeTimeButton: View {
    @ObservedObject private var log = ChaseLog.shared
    @State private var show = false
    @State private var wake = StartChaseSheet.defaultWake()

    var body: some View {
        Button { show = true } label: {
            Label(log.openChase?.wakeTime == nil ? "Set wake time" : "Wake time", systemImage: "alarm").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .sheet(isPresented: $show) {
            NavigationStack {
                Form {
                    DatePicker("Woke up", selection: $wake, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                }
                .navigationTitle("Wake time")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { show = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if var c = log.openChase { c.wakeTime = wake; log.update(c, saveNow: true) }
                            show = false
                        }
                    }
                }
            }
            .presentationDetents([.medium])
            .onAppear { if let w = log.openChase?.wakeTime { wake = w } }
        }
    }
}

/// Where to send a storm report (iNWS is gone since Oct 2026; see research).
struct ReportLinksView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        List {
            Section {
                Link(destination: URL(string: "https://public-partnerservices.nws.noaa.gov/ui/sasr/")!) {
                    Label("NWS online storm report form", systemImage: "doc.text")
                }
                Link(destination: URL(string: "https://mping.ou.edu/")!) { Label("mPING", systemImage: "hand.tap") }
                if let office = model.yourCounty?.offices.first {
                    Link(destination: URL(string: "https://www.weather.gov/crh/stormreports?sid=\(office.lowercased())")!) {
                        Label("How to report to NWS \(office) (phone numbers)", systemImage: "phone")
                    }
                }
            } footer: {
                Text("SpotterNetwork reports go through their own site or app. Spec 04's report formatter (Feed › Local) can copy a ready-made text report.")
            }
        }
        .navigationTitle("Report it")
    }
}
