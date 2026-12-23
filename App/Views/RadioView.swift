import SwiftUI
import StormRadioCore

/// Places the Radio tab's buttons open.
enum RadioRoute: Hashable { case scanners, mixer, radio, links, buttons }

/// Main screen: on/off, profile, what's being read, the scanner, your quick buttons and the alerts in range.
struct RadioView: View {
    @EnvironmentObject var model: AppModel
    @State private var route: [RadioRoute] = []
    @State private var showMore = false

    var body: some View {
        NavigationStack(path: $route) {
            ScrollView {
                VStack(spacing: 16) {
                    if model.updates.updateAvailable, let l = model.updates.latest {
                        NavigationLink { UpdatesView() } label: {
                            Label("Ultimate Chase \(l.version) is available — tap to update", systemImage: "arrow.down.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(Color.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                    powerCard
                    EscapeButton()
                    if let cur = model.speech.current { nowPlaying(cur) }
                    if model.scanner.hasAudio {
                        ScannerNowPlaying(showChips: true)
                            .padding()
                            .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                    }
                    QuickButtonGrid(actions: model.settings.general.display.quickActions, perform: perform, more: { showMore = true })
                    nearbyAlerts
                    sourcesLine
                }
                .padding()
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                let inRange = model.activeAlerts.filter(\.inRange)
                if model.settings.general.display.ticker && !inRange.isEmpty {
                    AlertTicker(items: inRange)
                }
            }
            .navigationTitle("Radio")
            .navigationDestination(for: RadioRoute.self) { r in
                switch r {
                case .scanners: ScannerView()
                case .mixer: ScannerMixerView()
                case .radio: RadioFrequenciesView()
                case .links: LinksView()
                case .buttons: QuickButtonsEditor()
                }
            }
            .sheet(isPresented: $showMore) {
                MoreActionsSheet { a in
                    showMore = false
                    // Let the sheet close before pushing a page.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { perform(a) }
                } customize: {
                    showMore = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { route.append(.buttons) }
                }
                .environmentObject(model)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { model.settingsPresented = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) { profileMenu }
            }
            .refreshable { model.refreshNow() }
            .task { await model.updates.check() }
        }
    }

    // MARK: Pieces

    private var profileMenu: some View {
        Menu {
            ForEach(model.settings.profiles) { p in
                Button {
                    model.switchProfile(to: p.id)
                } label: {
                    if p.id == model.settings.activeProfileID { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                }
            }
        } label: {
            Label(model.profile.name, systemImage: "person.crop.circle")
                .labelStyle(.titleAndIcon)
        }
    }

    private var powerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Button {
                    model.toggleMonitoring()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 30, weight: .bold))
                        .frame(width: 64, height: 64)
                        .background(model.monitoring ? Color.green : Color.gray.opacity(0.35), in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel(model.monitoring ? "Stop monitoring" : "Start monitoring")
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.monitoring ? "Monitoring" : "Off")
                        .font(.title2.bold())
                    Text("Profile: \(model.profile.name)").font(.subheadline)
                    // The last time alerts really arrived, not the last try.
                    if let t = model.sourceStatus["NWS alerts"]?.lastSuccess {
                        Text(model.alertProblem == nil ? "Alerts checked \(t.ago)" : "Last N W S alerts: \(t.ago)")
                            .font(.caption).foregroundStyle(model.alertProblem == nil ? Color.secondary : Color.orange)
                    }
                    if model.monitoring, let p = model.alertProblem {
                        Text(p.text + (model.alertSource == .backup ? " Backup: storm warnings only, no new winter alerts." : ""))
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
            }
            Text(model.locationDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let sun = sunLine {
                Label(sun.text, systemImage: sun.icon).font(.caption).foregroundStyle(.orange)
            }
            if let t = model.localNWR {
                Label("NOAA radio \(t.frequency)\(t.weatherChannel.map { " (\($0))" } ?? "") · \(t.site)\(t.isOutOfService ? " · out of service" : "")",
                      systemImage: "radio")
                    .font(.caption)
                    .foregroundStyle(t.isOutOfService ? Color.red : Color.blue)
            }
            if model.isSnoozed, let until = model.snoozedUntil {
                HStack {
                    Image(systemName: "moon.zzz")
                    Text("Snoozed until \(until.formatted(date: .omitted, time: .shortened)) (priority 9+ still speaks)")
                    Spacer()
                    Button("Resume") { model.snooze(minutes: 0) }
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }
            if model.location.authorization == .denied {
                Text("Location access is off. Turn it on in iOS Settings > Ultimate Chase > Location.")
                    .font(.caption).foregroundStyle(.red)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    /// "Sunset 8:21 PM · in 2 h 5 min" (or the next sunrise after dark).
    private var sunLine: (text: String, icon: String)? {
        guard let p = model.currentReferencePoint else { return nil }
        let now = Date()
        let today = SunTimes.day(now, at: p, timeZone: .current)
        func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
        if let rise = today.sunrise, now < rise { return ("Sunrise \(clock(rise))", "sunrise.fill") }
        if let set = today.sunset, now < set {
            let m = Int(set.timeIntervalSince(now) / 60)
            return ("Sunset \(clock(set)) · in \(m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min")", "sunset.fill")
        }
        if let rise = SunTimes.day(now.addingTimeInterval(86_400), at: p, timeZone: .current).sunrise {
            return ("Sunrise \(clock(rise))", "sunrise.fill")
        }
        return nil
    }

    private func nowPlaying(_ a: Announcement) -> some View {
        HStack(alignment: .top) {
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.color(for: a))
            VStack(alignment: .leading, spacing: 4) {
                Text(a.title).font(.headline)
                Text(a.spokenText).font(.caption).lineLimit(3).foregroundStyle(.secondary)
                if !model.speech.queue.isEmpty {
                    Text("\(model.speech.queue.count) more queued").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack {
                Button { model.speech.skip() } label: { Image(systemName: "forward.end.fill") }
                Button { model.speech.stopAll() } label: { Image(systemName: "stop.fill") }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(Theme.color(for: a).opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    /// What a Radio tab button does.
    private func perform(_ a: QuickAction) {
        switch a {
        case .repeatLast: model.speech.repeatLast()
        case .stopTalking: model.speech.stopAll()
        case .nearbyAlerts: model.readNearby()
        case .snooze: model.snooze(minutes: model.isSnoozed ? 0 : 30)
        case .refresh: model.refreshNow()
        case .stormReports: model.readReports()
        case .latestMD: model.readLatestMD()
        case .nearestMD: model.readLatestMD(nearest: true)
        case .watches: model.readWatches()
        case .day1: model.readOutlook(day: 1)
        case .day2: model.readOutlook(day: 2)
        case .afd: model.readAFD()
        case .hwo: model.readHWO()
        case .scanners: route.append(.scanners)
        case .mixer: route.append(.mixer)
        case .radio: route.append(.radio)
        case .links: route.append(.links)
        case .products: model.open(.dashboard, section: FoundationModule.Section.dashboardProducts)
        case .chasers: model.open(.chase, section: FoundationModule.Section.chaseChasers)
        case .settings: model.settingsPresented = true
        }
    }

    private var nearbyAlerts: some View {
        let inRange = model.activeAlerts.filter { $0.inRange }
        let others = model.activeAlerts.filter { !$0.inRange && ($0.distanceMiles ?? 9999) < 150 }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("In range").font(.headline)
                Spacer()
                Text("\(inRange.count)").foregroundStyle(.secondary)
            }
            if inRange.isEmpty {
                Text(model.monitoring ? "Nothing in range right now." : "Turn monitoring on to start.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(inRange) { info in
                NavigationLink { AlertDetailView(info: info) } label: { AlertRow(info: info) }
                    .buttonStyle(.plain)
            }
            if !others.isEmpty {
                Text("Nearby, outside your distances").font(.subheadline.bold()).padding(.top, 6)
                ForEach(others.prefix(8)) { info in
                    NavigationLink { AlertDetailView(info: info) } label: { AlertRow(info: info) }
                        .buttonStyle(.plain)
                        .opacity(0.7)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sourcesLine: some View {
        let bad = model.sourceStatus.filter { !$0.value.ok && $0.value.lastAttempt != nil }
        return Group {
            if !bad.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(bad.keys.sorted(), id: \.self) { k in
                        Text("⚠️ \(k): \(bad[k]?.lastError ?? "error")").font(.caption2).foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct AlertRow: View {
    var info: ActiveAlertInfo

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3)
                .fill(Theme.color(forEvent: info.alert.event))
                .frame(width: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(info.title).font(.subheadline.weight(.semibold))
                HStack(spacing: 6) {
                    if info.risk > 0 { Pill(text: "Risk \(info.risk)", color: Theme.riskColor(info.risk)) }
                    if info.alert.backupSource != nil { Pill(text: "Backup source", color: .orange) }
                    if let p = info.path, let eta = p.etaMinutes { Pill(text: "In path ~\(Int(eta)) min", color: .red) }
                    if let end = info.alert.endTime { Text("until \(end.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
