import SwiftUI
import UIKit
import StormRadioCore

/// Police, fire and Skywarn scanners for warned counties, your county and the counties around you.
struct ScannerView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var adding = false

    var body: some View {
        List {
            if !model.scanner.channels.isEmpty {
                Section { ScannerMixerCard() }
                Section {
                    RecentTrafficList(activity: model.scanner.activity, limit: 5)
                } header: {
                    Text("Recent traffic")
                }
            } else if model.scanner.isPlaying {
                Section { ScannerNowPlaying() }
            }
            if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                Section("Counties") {
                    let found = CountyDirectory.search(search)
                    if found.isEmpty { Text("No county matches \"\(search)\".").foregroundStyle(.secondary) }
                    ForEach(found) { c in CountyScannerRow(county: c, detail: distanceText(c)) }
                }
            } else {
                warnedSection
                hereSection
                favoritesSection
                accountsSection
                nearbySection
                Section {
                    Button { model.scanner.showBrowser() } label: { Label("Browse Broadcastify", systemImage: "safari") }
                    NavigationLink { ScannerSettingsView() } label: { Label("Scanner settings", systemImage: "gearshape") }
                } footer: {
                    Text("Live audio comes from Broadcastify (free, a short ad plays first). It keeps playing in the background and pauses while Storm Radio talks. Long-press a county for police & fire only, ham radio / Skywarn, or Safari.")
                }
            }
        }
        .searchable(text: $search, prompt: "Find a county (e.g. Cleveland OK)")
        .navigationTitle("Scanners")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add a feed or stream")
            }
        }
        .sheet(isPresented: $adding) { AddScannerFeedView() }
    }

    /// Counties under warnings you're tracking (in range), most important first.
    private var warned: [(County, ActiveAlertInfo)] {
        var out: [(County, ActiveAlertInfo)] = []
        let infos = model.activeAlerts.filter { $0.inRange && $0.alert.event.hasSuffix("Warning") }
        for info in infos {
            for c in CountyDirectory.counties(for: info.alert) where !out.contains(where: { $0.0 == c }) { out.append((c, info)) }
        }
        let ref = model.currentReferencePoint
        return out.sorted { a, b in
            if a.1.priority != b.1.priority { return a.1.priority > b.1.priority }
            guard let r = ref else { return a.0.name < b.0.name }
            return Geo.distanceMiles(r, a.0.point) < Geo.distanceMiles(r, b.0.point)
        }
    }

    @ViewBuilder private var warnedSection: some View {
        let list = warned
        if !list.isEmpty {
            Section("Warned counties") {
                ForEach(Array(list.prefix(15)), id: \.0.fips) { item in
                    CountyScannerRow(county: item.0, detail: distanceText(item.0),
                                     badge: item.1.alert.event.replacingOccurrences(of: " Warning", with: ""),
                                     badgeColor: Theme.color(forEvent: item.1.alert.event))
                }
            }
        }
    }

    @ViewBuilder private var hereSection: some View {
        Section("Your county") {
            if let c = model.yourCounty {
                CountyScannerRow(county: c, detail: model.profile.location.mode == .fixed ? "Fixed point" : "Where you are")
                Button { model.scanner.openState(c.stateFIPS) } label: {
                    Label("Statewide feeds (\(c.state))", systemImage: "map")
                }
            } else {
                Text("Waiting for your location…").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var favoritesSection: some View {
        let favs = model.settings.general.scanner.favorites
        let lineup = model.settings.general.scanner.lineup
        if !favs.isEmpty {
            Section {
                if !lineup.isEmpty {
                    Button {
                        model.scanner.playLineup(lineup.compactMap { url in favs.first { $0.url == url } })
                    } label: { Label("Play my usual lineup (\(lineup.count))", systemImage: "play.circle.fill") }
                }
                ForEach(favs) { f in
                    HStack {
                        Button { model.scanner.play(f) } label: {
                            HStack {
                                Image(systemName: f.isDirectStream || model.scanner.premiumConfigured ? "play.circle.fill" : "star.fill")
                                    .foregroundStyle(f.isDirectStream || model.scanner.premiumConfigured ? Color.green : Color.yellow)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.name).foregroundStyle(.primary)
                                    Text(f.isDirectStream ? "Audio stream" : (URL(string: f.url)?.host ?? f.url)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button { model.toggleLineup(f) } label: {
                            Image(systemName: lineup.contains(f.url) ? "list.star" : "list.bullet").foregroundStyle(lineup.contains(f.url) ? Color.orange : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(lineup.contains(f.url) ? "In my usual lineup" : "Add to my usual lineup")
                    }
                    .contextMenu {
                        Button { model.scanner.play(f, minutes: 30) } label: { Label("Listen for 30 minutes", systemImage: "timer") }
                        Button { model.scanner.play(f, minutes: 60) } label: { Label("Listen for 1 hour", systemImage: "timer") }
                        Button { model.scanner.play(f, minutes: 120) } label: { Label("Listen for 2 hours", systemImage: "timer") }
                        Button { model.scanner.play(f, only: true) } label: { Label("Only this feed", systemImage: "1.circle") }
                    }
                }
                .onDelete { idx in model.settings.general.scanner.favorites.remove(atOffsets: idx) }
                .onMove { from, to in model.settings.general.scanner.favorites.move(fromOffsets: from, toOffset: to) }
            } header: {
                Text("Saved feeds")
            } footer: {
                Text("Tap to add to the mixer (hold for a timer or \"only this\"). The list icon puts a feed in your usual lineup, which starts with one tap.")
            }
        }
    }

    /// Local scanner news accounts (like Omaha Scanner on X) for the state you're in.
    @ViewBuilder private var accountsSection: some View {
        let state = model.yourCounty?.state ?? model.pointInfo?.state
        let accounts = model.settings.general.scanner.accounts.filter { $0.applies(to: state) }
        Section {
            ForEach(accounts) { a in
                if let u = URL(string: a.url) {
                    Link(destination: u) {
                        HStack {
                            Label(a.name, systemImage: "newspaper")
                            Spacer()
                            if !a.states.isEmpty { Text(a.states.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            NavigationLink { ScannerAccountsView() } label: { Label("Add or edit scanner news accounts", systemImage: "plus.circle") }
        } header: {
            Text("Local scanner news\(state.map { " · \($0)" } ?? "")")
        } footer: {
            Text("Accounts that post what's on the scanner (X, Facebook…). They open in their app; X needs you to be signed in.")
        }
    }

    @ViewBuilder private var nearbySection: some View {
        if let ref = model.currentReferencePoint {
            let here = model.yourCounty
            let warnedSet = Set(warned.map { $0.0.fips })
            let near = CountyDirectory.within(miles: model.settings.general.scanner.nearbyMiles, of: ref)
                .filter { $0.county != here && !warnedSet.contains($0.county.fips) }
                .prefix(30)
            Section("Within \(Int(model.settings.general.scanner.nearbyMiles)) miles") {
                if near.isEmpty { Text("No other counties that close.").foregroundStyle(.secondary) }
                ForEach(Array(near), id: \.county.fips) { item in
                    CountyScannerRow(county: item.county, detail: distanceText(item.county))
                }
            }
        }
    }

    private func distanceText(_ c: County) -> String? {
        guard let ref = model.currentReferencePoint else { return nil }
        let d = Geo.distanceMiles(ref, c.point)
        if d < 3 { return "here" }
        return "\(Int(d.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: ref, to: c.point)))"
    }
}

/// One county: tap for its Broadcastify feeds; long-press for police/fire only, ham radio, Safari or the whole state.
struct CountyScannerRow: View {
    @EnvironmentObject var model: AppModel
    let county: County
    var detail: String?
    var badge: String?
    var badgeColor: Color = .red

    var body: some View {
        Button { model.scanner.open(county) } label: {
            HStack(spacing: 10) {
                Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.blue).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(county.displayName).foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        if let b = badge { Pill(text: b, color: badgeColor) }
                        if let d = detail { Text(d).font(.caption).foregroundStyle(.secondary) }
                        if let f = model.scanner.directory.feedSummary(county) {
                            Text(f).font(.caption).foregroundStyle(f == "No feeds listed" ? Color.orange : Color.green)
                        }
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { model.scanner.open(county, genre: .publicSafety) } label: { Label("Police & fire", systemImage: "light.beacon.max") }
            Button { model.scanner.open(county, genre: .amateur) } label: { Label("Ham radio / Skywarn", systemImage: "person.wave.2") }
            Button { model.scanner.open(county) } label: { Label("All feeds", systemImage: "list.bullet") }
            Button { model.scanner.openState(county.stateFIPS) } label: { Label("Statewide feeds", systemImage: "map") }
            Button { UIApplication.shared.open(model.scanner.directory.url(for: county)) } label: { Label("Open in Safari", systemImage: "safari") }
        }
    }
}

/// "Scanner: Oklahoma City Area Police and Fire" with stop / show buttons.
struct ScannerNowPlaying: View {
    @EnvironmentObject var model: AppModel
    /// Show the "EMS first"… buttons when several feeds play (Radio tab).
    var showChips = false

    var body: some View {
        let s = model.scanner
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: s.channels.count > 1 ? "slider.vertical.3" : "antenna.radiowaves.left.and.right")
                    .font(.title2)
                    .foregroundStyle(.green)
                    .symbolEffect(.variableColor.iterative, isActive: s.isPlaying)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.mixerPaused && !s.webPlaying ? "Scanner · paused" : "Scanner").font(.caption).foregroundStyle(.secondary)
                    if !s.channels.isEmpty && !s.mixerPaused && !s.webPlaying {
                        ScannerOnAir(channels: s.channels, activity: s.activity, title: s.streamTitle ?? "Scanner")
                    } else {
                        Text(s.nowPlayingTitle ?? s.streamTitle ?? "Scanner").font(.subheadline.weight(.semibold)).lineLimit(2)
                        if s.channels.isEmpty && model.settings.general.scanner.pauseDuringSpeech {
                            Text("Pauses while Storm Radio talks").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                if !s.channels.isEmpty {
                    Button { s.toggleStream() } label: { Image(systemName: s.mixerPaused ? "play.fill" : "pause.fill") }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(s.mixerPaused ? "Resume the scanner" : "Pause the scanner")
                    NavigationLink { ScannerMixerView() } label: { Image(systemName: "slider.vertical.3") }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Open the scanner mixer")
                } else if s.webPlaying {
                    Button { s.showBrowser() } label: { Image(systemName: "rectangle.on.rectangle") }.buttonStyle(.bordered)
                        .accessibilityLabel("Show the scanner page")
                }
                Button(role: .destructive) { s.stopAll() } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Stop the scanner")
            }
            if showChips && s.channels.count > 1 { PriorityChips() }
        }
    }
}

/// Who's talking right now (the feed and, when it sends it, the talkgroup or unit), or who talked last and when.
/// Redrawn on its own clock: the mixer's meters don't refresh the rest of the screen.
struct ScannerOnAir: View {
    let channels: [MixerChannel]
    @ObservedObject var activity: ScannerActivity
    /// Shown while nobody's talking ("Norman Police", "3 feeds · EMSA first").
    let title: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.4)) { ctx in
            VStack(alignment: .leading, spacing: 2) {
                if let ch = channels.first(where: { $0.talking && !$0.muted }) {
                    Label(ch.name, systemImage: "waveform")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                    Text(ch.detail ?? "Talking now")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                } else {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(lastLine(now: ctx.date)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// "Last: Norman Police · OPD Dispatch · 12 s ago".
    private func lastLine(now: Date) -> String {
        if let e = activity.log.first {
            let single = channels.count == 1 && channels[0].id == e.feedID
            let who = [single ? nil : e.feedName, e.detail].compactMap { $0 }.joined(separator: " · ")
            return who.isEmpty ? "Last heard \(e.agoText(now: now))" : "Last: \(who) · \(e.agoText(now: now))"
        }
        if let d = channels.compactMap({ $0.detail }).first { return d }
        return channels.contains(where: { $0.metered }) ? "Quiet so far" : "Listening"
    }
}

/// Recent transmissions, newest first.
struct RecentTrafficList: View {
    @ObservedObject var activity: ScannerActivity
    var limit = 60

    var body: some View {
        if activity.log.isEmpty {
            Text("Each transmission shows up here with the time, the feed and, when the feed sends it, the talkgroup or unit.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        ForEach(activity.log.prefix(limit)) { e in TrafficRow(entry: e) }
    }
}

struct TrafficRow: View {
    let entry: TalkEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.start.formatted(date: .omitted, time: .standard))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.feedName).font(.subheadline).lineLimit(1)
                if let d = entry.detail { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if entry.end == nil {
                Image(systemName: "waveform").foregroundStyle(.green).accessibilityLabel("On the air")
            } else if let d = entry.durationText, (entry.duration ?? 0) > 0 {
                Text(d).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The in-app browser for Broadcastify. Closing it keeps the audio playing.
struct ScannerBrowserView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.scanner
        NavigationStack {
            VStack(spacing: 0) {
                if let n = s.notice {
                    HStack(alignment: .top, spacing: 8) {
                        if s.pendingCounty != nil { ProgressView() } else { Image(systemName: "info.circle") }
                        Text(n).font(.caption)
                        Spacer()
                        Button { s.notice = nil } label: { Image(systemName: "xmark").font(.caption) }
                    }
                    .padding(10)
                    .background(Color.yellow.opacity(0.18))
                }
                if s.premiumConfigured && !s.pageFeeds.isEmpty {
                    PremiumFeedBar(feeds: s.pageFeeds)
                }
                ScannerWebView(service: s)
            }
            .navigationTitle(s.pageTitle.isEmpty ? "Scanners" : Broadcastify.cleanTitle(s.pageTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { s.browserPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if s.loading { ProgressView() } else if s.webPlaying {
                        Label("Playing", systemImage: "speaker.wave.2.fill").labelStyle(.iconOnly).foregroundStyle(.green)
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { s.goBack() } label: { Image(systemName: "chevron.backward") }.disabled(!s.canGoBack)
                    Button { s.goForward() } label: { Image(systemName: "chevron.forward") }.disabled(!s.canGoForward)
                    Spacer()
                    Button { s.reload() } label: { Image(systemName: "arrow.clockwise") }
                    Spacer()
                    if let feed = s.currentFeed {
                        let saved = model.isSavedScannerFeed(feed.url)
                        Button { model.saveScannerFeed(feed) } label: { Image(systemName: saved ? "star.fill" : "star") }
                            .disabled(saved)
                            .accessibilityLabel(saved ? "Saved" : "Save this feed")
                        Spacer()
                    }
                    if s.webPlaying {
                        Button { s.stopWeb() } label: { Image(systemName: "stop.fill") }.accessibilityLabel("Stop audio")
                        Spacer()
                    }
                    Button { s.openCurrentInSafari() } label: { Image(systemName: "safari") }.accessibilityLabel("Open in Safari")
                }
            }
        }
    }
}

/// "Play without ads": the feeds on the open Broadcastify page, played directly with your Premium login.
struct PremiumFeedBar: View {
    @EnvironmentObject var model: AppModel
    let feeds: [Broadcastify.FeedLink]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Premium · tap to add to the mixer (no ads); hold for timers, \"only this\" or your lineup")
                .font(.caption2).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(feeds.prefix(30)) { f in
                        Button {
                            model.scanner.playPremium(feedID: f.id, title: f.name)
                        } label: {
                            Label(f.name, systemImage: model.scanner.channels.contains { $0.id == Broadcastify.feedURL(f.id).absoluteString } ? "speaker.wave.2.fill" : "plus.circle.fill")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .contextMenu {
                            Button { model.scanner.playPremium(feedID: f.id, title: f.name, minutes: 30) } label: { Label("Listen for 30 minutes", systemImage: "timer") }
                            Button { model.scanner.playPremium(feedID: f.id, title: f.name, minutes: 60) } label: { Label("Listen for 1 hour", systemImage: "timer") }
                            Button { model.scanner.playPremium(feedID: f.id, title: f.name, minutes: 120) } label: { Label("Listen for 2 hours", systemImage: "timer") }
                            Button { model.scanner.playPremium(feedID: f.id, title: f.name, only: true) } label: { Label("Only this feed", systemImage: "1.circle") }
                            Divider()
                            Button { model.saveScannerFeed(ScannerFeed(name: f.name, url: Broadcastify.feedURL(f.id).absoluteString)) } label: {
                                Label("Save feed", systemImage: "star")
                            }
                            Button { model.addToLineup(ScannerFeed(name: f.name, url: Broadcastify.feedURL(f.id).absoluteString)) } label: {
                                Label("Add to my usual lineup", systemImage: "list.star")
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.green.opacity(0.08))
    }
}

/// Add a web page or a direct audio stream (an .mp3/.m3u/.pls/.m3u8 link) to your saved feeds.
struct AddScannerFeedView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. Cleveland County Fire)", text: $name)
                    TextField("Link", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if url.isEmpty {
                        PasteButton(payloadType: String.self) { strings in
                            if let first = strings.first { url = first.trimmingCharacters(in: .whitespacesAndNewlines) }
                        }
                    }
                } footer: {
                    Text("A Broadcastify feed page (tap ☆ in the scanner browser to save one), any web page, or a direct audio stream link (.mp3, .m3u, .pls, .m3u8 — e.g. a Broadcastify Premium stream or a club's Icecast feed). Streams play inside Storm Radio and are turned down while it talks.")
                }
            }
            .navigationTitle("Add a feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let link = url.trimmingCharacters(in: .whitespacesAndNewlines)
                        let title = name.trimmingCharacters(in: .whitespaces)
                        model.saveScannerFeed(ScannerFeed(name: title.isEmpty ? (URL(string: link)?.host ?? "Scanner") : title, url: link))
                        dismiss()
                    }
                    .disabled(URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.scheme?.hasPrefix("http") != true)
                }
            }
        }
    }
}

/// Settings › Scanners.
struct ScannerSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmForget = false
    @State private var username = ""
    @State private var password = ""
    @State private var premiumStatus: String?
    @State private var testing = false

    var body: some View {
        Form {
            Section {
                TextField("Broadcastify username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                SecureField(model.scanner.premiumConfigured ? "Password (saved)" : "Password", text: $password)
                    .textContentType(.password)
                HStack {
                    Button("Save") {
                        model.scanner.setPremium(username: username, password: password)
                        password = ""
                        premiumStatus = model.scanner.premiumConfigured ? "Saved in the Keychain." : "Removed."
                    }
                    .buttonStyle(.borderedProminent)
                    Button(testing ? "Testing…" : "Test") {
                        testing = true
                        Task {
                            premiumStatus = await model.scanner.testPremium()
                            testing = false
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.scanner.premiumConfigured || testing)
                    if model.scanner.premiumConfigured {
                        Spacer()
                        Button("Remove", role: .destructive) {
                            model.scanner.setPremium(username: "", password: "")
                            username = ""
                            premiumStatus = "Removed."
                        }
                    }
                }
                if let st = premiumStatus { Text(st).font(.caption).foregroundStyle(.secondary) }
            } header: {
                Text("Broadcastify Premium")
            } footer: {
                Text("With Premium, feeds play straight from Broadcastify's audio server: no web page, no ads, lock-screen friendly, and Storm Radio just turns them down while it talks. Tap a green ▶ feed in the scanner browser, or a saved feed. Your login stays in this device's Keychain (not in exported settings).")
            }
            .onAppear { username = model.scanner.premiumUsername }

            Section {
                Picker("Several feeds at once", selection: $model.settings.general.scanner.priorityMode) {
                    ForEach(ScannerPriorityMode.allCases, id: \.self) { m in Text(m.label).tag(m) }
                }
                VStack(alignment: .leading) {
                    Text("Lower feeds while a higher one talks: \(Int(model.settings.general.scanner.duckVolume * 100))%")
                    Slider(value: $model.settings.general.scanner.duckVolume, in: 0...0.6, step: 0.05)
                }
                VStack(alignment: .leading) {
                    Text("\"Top loudest\": the others at \(Int(model.settings.general.scanner.backgroundVolume * 100))%")
                    Slider(value: $model.settings.general.scanner.backgroundVolume, in: 0.05...0.8, step: 0.05)
                }
                VStack(alignment: .leading) {
                    Text("Talking detection sensitivity")
                    Slider(value: $model.settings.general.scanner.activityThreshold, in: 0.005...0.08)
                    Text("Left = picks up quieter traffic; right = ignores hiss.").font(.caption2).foregroundStyle(.secondary)
                }
            } header: {
                Text("Mixer")
            } footer: {
                Text("With Premium you can play several feeds at once. Put the most important on top (or tap \"EMS first\"): when it has traffic, the ones below it are turned down.")
            }
            Section {
                Toggle("Pause scanner while Storm Radio talks", isOn: $model.settings.general.scanner.pauseDuringSpeech)
                Toggle("Open Broadcastify in Safari", isOn: $model.settings.general.scanner.openInSafari)
                VStack(alignment: .leading) {
                    Text("Nearby counties: within \(Int(model.settings.general.scanner.nearbyMiles)) miles")
                    Slider(value: $model.settings.general.scanner.nearbyMiles, in: 10...150, step: 5)
                }
            } footer: {
                Text("Inside the app, Broadcastify keeps playing after you close the page or lock the phone, and pauses while Storm Radio speaks. In Safari it keeps playing too, and Storm Radio turns it down while it talks.")
            }
            Section {
                ForEach(model.settings.general.scanner.favorites) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.name)
                        Text(f.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .onDelete { model.settings.general.scanner.favorites.remove(atOffsets: $0) }
                .onMove { model.settings.general.scanner.favorites.move(fromOffsets: $0, toOffset: $1) }
                if model.settings.general.scanner.favorites.isEmpty {
                    Text("Save feeds with ☆ in the scanner browser, or + on the Scanners page.").foregroundStyle(.secondary)
                }
            } header: {
                HStack { Text("Saved feeds"); Spacer(); EditButton().font(.caption) }
            }
            Section {
                let known = model.scanner.directory.states.count
                LabeledContent("States learned", value: "\(known)")
                Button("Forget county pages", role: .destructive) { confirmForget = true }
            } footer: {
                Text("Broadcastify numbers its county pages its own way. Storm Radio learns them from each state's page the first time you open a county there, then goes straight to the county.")
            }
        }
        .navigationTitle("Scanners")
        .confirmationDialog("Forget the county pages Storm Radio learned?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { model.scanner.forgetCountyPages() }
        }
    }
}

/// "Listen to scanners" buttons for the counties in a warning.
struct AlertScannerButtons: View {
    let alert: WeatherAlert

    var body: some View {
        let counties = CountyDirectory.counties(for: alert)
        if !counties.isEmpty {
            GroupBox {
                VStack(spacing: 8) {
                    ForEach(counties.prefix(10)) { c in
                        CountyScannerRow(county: c)
                        if c != counties.prefix(10).last { Divider() }
                    }
                }
            } label: {
                Label("Listen to scanners", systemImage: "antenna.radiowaves.left.and.right")
            }
        }
    }
}

// MARK: - Mixer

/// The feeds playing now, with one-tap priority buttons (several rows of the Scanners page's list).
struct ScannerMixerCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.scanner
        HStack {
            Label(s.mixerPaused ? "Paused · \(s.channels.count) feeds" : "Listening to \(s.channels.count)", systemImage: "slider.vertical.3")
                .font(.headline)
            Spacer()
            Button { s.toggleStream() } label: { Image(systemName: s.mixerPaused ? "play.fill" : "pause.fill") }
                .buttonStyle(.bordered)
                .accessibilityLabel(s.mixerPaused ? "Resume all" : "Pause all")
            Button(role: .destructive) { s.stopStream() } label: { Image(systemName: "stop.fill") }
                .buttonStyle(.bordered)
                .accessibilityLabel("Stop all")
        }
        if s.channels.count > 1 {
            Picker("Priority", selection: $model.settings.general.scanner.priorityMode) {
                ForEach(ScannerPriorityMode.allCases, id: \.self) { m in Text(m.label).tag(m) }
            }
            .pickerStyle(.segmented)
            PriorityChips()
        }
        ForEach(Array(s.channels.enumerated()), id: \.element.id) { i, ch in
            MixerRow(channel: ch, rank: i + 1, showTopButton: i > 0)
        }
        NavigationLink { ScannerMixerView() } label: {
            Label("Drag to reorder, timers & more", systemImage: "arrow.up.arrow.down").font(.subheadline)
        }
    }
}

/// "EMS first", "Fire first"… one tap reorders the whole mixer.
struct PriorityChips: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(FeedCategory.allCases, id: \.self) { c in
                    Button("\(c.label) first") { model.scanner.prioritize(c) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                }
            }
        }
    }
}

struct MixerRow: View {
    @EnvironmentObject var model: AppModel
    let channel: MixerChannel
    let rank: Int
    var showTopButton = true

    var body: some View {
        HStack(spacing: 10) {
            Text("\(rank)").font(.caption.monospacedDigit().bold()).frame(width: 18)
                .foregroundStyle(rank == 1 ? Color.green : Color.secondary)
            // Redrawn on its own clock (talking, talkgroup and meter) so the rest of the app doesn't re-render.
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let on = channel.talking && !channel.muted
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if on { Image(systemName: "waveform").foregroundStyle(.green) }
                        Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(channel.muted ? Color.secondary : (on ? Color.green : Color.primary))
                    }
                    if let d = channel.detail {
                        Text(d).font(.caption).foregroundStyle(on ? Color.green : Color.secondary).lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        ForEach(FeedCategory.allCases.filter { channel.categories.contains($0) }, id: \.self) { c in
                            Text(c.label).font(.caption2).foregroundStyle(.secondary)
                        }
                        if let u = channel.until { Text("until \(u.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.orange) }
                        if let f = channel.failed { Text(f).font(.caption2).foregroundStyle(.red).lineLimit(1) }
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.15))
                            Capsule().fill(on ? Color.green : Color.secondary.opacity(0.5))
                                .frame(width: geo.size.width * CGFloat(min(1, channel.level * 4)))
                        }
                    }
                    .frame(height: 5)
                }
            }
            Spacer()
            if showTopButton {
                Button { model.scanner.makeTop(channel.id) } label: { Image(systemName: "arrow.up.to.line") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Make top priority")
            }
            Button { model.scanner.toggleMute(channel.id) } label: { Image(systemName: channel.muted ? "speaker.slash.fill" : "speaker.wave.2") }
                .buttonStyle(.borderless)
            Menu {
                Button("Listen for 30 minutes") { model.scanner.setTimer(channel.id, minutes: 30) }
                Button("Listen for 1 hour") { model.scanner.setTimer(channel.id, minutes: 60) }
                Button("Listen for 2 hours") { model.scanner.setTimer(channel.id, minutes: 120) }
                Button("Keep until I remove it") { model.scanner.setTimer(channel.id, minutes: nil) }
                Divider()
                Button("Remove", role: .destructive) { model.scanner.removeChannel(channel.id) }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }
}

/// Full mixer: drag to reorder (top = most important), swipe to remove.
struct ScannerMixerView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.scanner
        List {
            if s.channels.isEmpty {
                Section {
                    Text("Nothing playing. Add feeds from the Scanners page (your saved feeds, or the green buttons above a Broadcastify page with Premium), or start your usual lineup.")
                        .foregroundStyle(.secondary)
                    if !lineupFeeds.isEmpty {
                        Button { s.playLineup(lineupFeeds) } label: { Label("Play my usual lineup (\(lineupFeeds.count))", systemImage: "play.circle.fill") }
                    }
                }
            } else {
                Section {
                    Picker("Priority", selection: $model.settings.general.scanner.priorityMode) {
                        ForEach(ScannerPriorityMode.allCases, id: \.self) { m in Text(m.label).tag(m) }
                    }
                    .pickerStyle(.segmented)
                    PriorityChips()
                } footer: {
                    Text(modeHelp)
                }
                Section("Most important first") {
                    ForEach(Array(s.channels.enumerated()), id: \.element.id) { i, ch in
                        MixerRow(channel: ch, rank: i + 1, showTopButton: false)
                    }
                    .onMove { s.moveChannels(from: $0, to: $1) }
                    .onDelete { idx in idx.map { s.channels[$0].id }.forEach(s.removeChannel) }
                }
                Section {
                    RecentTrafficList(activity: s.activity)
                } header: {
                    Text("Recent traffic")
                } footer: {
                    Text("Who talked and when. Talkgroup and unit names come from the feed itself (not every feed sends them) and can trail the audio by a few seconds.")
                }
                Section {
                    Button { s.toggleStream() } label: { Label(s.mixerPaused ? "Resume all" : "Pause all", systemImage: s.mixerPaused ? "play.fill" : "pause.fill") }
                    Button(role: .destructive) { s.stopStream() } label: { Label("Stop all", systemImage: "stop.fill") }
                }
            }
        }
        .environment(\.editMode, .constant(s.channels.isEmpty ? .inactive : .active))
        .navigationTitle("Scanner mixer")
    }

    private var lineupFeeds: [ScannerFeed] {
        let g = model.settings.general.scanner
        return g.lineup.compactMap { url in g.favorites.first { $0.url == url } }
    }

    private var modeHelp: String {
        switch model.settings.general.scanner.priorityMode {
        case .talkOver: return "When a feed has traffic, every feed below it is turned down until it's quiet again (like a scanner's priority channel). If a stream can't be measured, it just plays normally."
        case .fixed: return "The top feed plays at full volume and the rest quieter, all the time."
        case .equal: return "Everything at the same volume."
        }
    }
}


/// Settings for local scanner news accounts.
struct ScannerAccountsView: View {
    @EnvironmentObject var model: AppModel
    @State private var name = ""
    @State private var url = ""
    @State private var states = ""

    var body: some View {
        Form {
            Section("Accounts") {
                ForEach(model.settings.general.scanner.accounts) { a in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name)
                        Text(a.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        if !a.states.isEmpty { Text("Shown in " + a.states.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
                .onDelete { model.settings.general.scanner.accounts.remove(atOffsets: $0) }
            }
            Section {
                TextField("Name (e.g. Omaha Scanner)", text: $name)
                TextField("Link (e.g. https://x.com/omaha_scanner)", text: $url)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("States, e.g. NE, IA (empty = everywhere)", text: $states)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("Add") {
                    let link = url.trimmingCharacters(in: .whitespaces)
                    let list = states.split(whereSeparator: { $0 == "," || $0 == " " }).map { $0.uppercased() }.filter { $0.count == 2 }
                    model.settings.general.scanner.accounts.append(ScannerAccount(name: name.isEmpty ? link : name, url: link, states: list))
                    name = ""; url = ""; states = ""
                }
                .disabled(!url.lowercased().hasPrefix("http"))
            } header: {
                Text("Add an account")
            } footer: {
                Text("Any scanner-news page works: X, Facebook, a website. They're shown on the Scanners page when you're in their states.")
            }
        }
        .navigationTitle("Scanner news accounts")
    }
}
