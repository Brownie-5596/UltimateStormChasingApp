import SwiftUI
import MapKit
import WebKit
import StormRadioCore

/// Who's chasing: live streams with their latest frame, streams about to start, spotters near you, and everyone you follow.
struct ChasersView: View {
    @EnvironmentObject var model: AppModel
    @State private var watching: YouTubeVideo?
    @State private var showSettings = false
    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 12)]

    private var live: [ChaserState] { model.chaserStates.filter { $0.live != nil } }
    private var soon: [ChaserState] { model.chaserStates.filter { $0.live == nil && $0.upcoming != nil } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    statusLine
                    liveSection
                    if !soon.isEmpty { soonSection }
                    if model.settings.general.chasers.showSpotters { spottersSection }
                    followingSection
                }
                .padding()
            }
            .navigationTitle("Chasers")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Chaser settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.chasersLoading {
                        ProgressView()
                    } else {
                        Button { model.frameRefresh += 1 } label: { Label("New frames", systemImage: "camera.viewfinder") }
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
            .refreshable { await model.refreshChasers(frames: true) }
            .task {
                // Only while this tab is open: fresh frames when you open it, then keep the list current.
                model.chasersVisible = true
                defer { model.chasersVisible = false }
                var first = true
                while !Task.isCancelled {
                    let every = Double(max(2, model.settings.general.chasers.refreshMinutes) * 60)
                    if model.chasersUpdated.map({ Date().timeIntervalSince($0) > every - 5 }) ?? true {
                        await model.refreshChasers(frames: first ? true : nil)
                    } else if first {
                        model.frameRefresh += 1
                    }
                    first = false
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                }
            }
            .sheet(item: $watching) { v in ChaserWatchView(video: v) }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    ChaserSettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
                }
            }
            .navigationDestination(for: String.self) { id in ChaserDetailView(chaserID: id) }
        }
    }

    private var statusLine: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let t = model.chasersUpdated {
                Text("Checked \(t.ago) · tap New frames for the latest picture from each live stream")
                    .font(.caption).foregroundStyle(.secondary)
                if model.savingData {
                    Label("Data Saver: frames load when you open this tab or tap New frames", systemImage: "leaf")
                        .font(.caption2).foregroundStyle(.green)
                }
            }
            if model.settings.general.chasers.youtubeAPIKey.isEmpty {
                Text("Live status is a guess from video titles. Add a free YouTube API key in settings for exact live / upcoming status and viewer counts.")
                    .font(.caption2).foregroundStyle(.orange)
            }
            if let e = model.chaserError { Text(e).font(.caption2).foregroundStyle(.orange) }
        }
    }

    @ViewBuilder private var liveSection: some View {
        Text(live.isEmpty ? "Nobody you follow is live" : "Live now (\(live.count))").font(.title3.bold())
        if !live.isEmpty {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(live) { st in
                    if let v = st.live { LiveTile(state: st, video: v) { watching = v } }
                }
            }
        }
    }

    private var soonSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Going live soon").font(.title3.bold())
            ForEach(soon) { st in
                if let v = st.upcoming {
                    NavigationLink(value: st.chaser.id) {
                        HStack(spacing: 10) {
                            Thumb(url: v.thumbnailURL).frame(width: 96)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(st.chaser.name).font(.subheadline.weight(.semibold))
                                Text(v.title).font(.caption).lineLimit(2)
                                if let t = v.scheduledStart {
                                    Text("Starts \(t.formatted(date: .omitted, time: .shortened)) (\(t, style: .relative))").font(.caption2).foregroundStyle(.blue)
                                }
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// SpotterNetwork spotters near you (the ones with a stream link first).
    private var nearbySpotters: [(SpotterPosition, Double)] {
        guard let ref = model.currentReferencePoint else { return [] }
        let r = model.settings.general.chasers.spotterRadiusMiles
        return model.spotters.compactMap { s -> (SpotterPosition, Double)? in
            let d = Geo.distanceMiles(ref, s.point)
            guard d <= r, (s.time.map { Date().timeIntervalSince($0) < 6 * 3600 } ?? false) else { return nil }
            return (s, d)
        }
        .sorted { ($0.0.hasStream ? 0 : 1, $0.1) < ($1.0.hasStream ? 0 : 1, $1.1) }
    }

    private var spottersSection: some View {
        let list = nearbySpotters
        return VStack(alignment: .leading, spacing: 8) {
            Text("Spotters near you (\(list.count))").font(.title3.bold())
            if list.isEmpty {
                Text(model.currentReferencePoint == nil ? "Needs your location." : "Nobody within \(Int(model.settings.general.chasers.spotterRadiusMiles)) miles is sharing on SpotterNetwork right now.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(list.prefix(25), id: \.0.id) { item in
                SpotterRow(spotter: item.0, miles: item.1)
            }
        }
    }

    private var followingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Following").font(.title3.bold())
            if model.chaserStates.isEmpty {
                Text(model.chasersLoading ? "Loading…" : "Pull down to load the chasers you follow.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(model.chaserStates) { st in
                NavigationLink(value: st.chaser.id) { ChaserRow(state: st) }
                    .buttonStyle(.plain)
            }
        }
    }
}

/// A 16:9 picture that keeps its shape while loading.
struct Thumb: View {
    let url: URL

    var body: some View {
        Color.black.opacity(0.85)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img): img.resizable().scaledToFill()
                    case .failure: Image(systemName: "video.slash").foregroundStyle(.secondary)
                    default: ProgressView()
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// A live stream: its latest frame (refreshed on demand), viewers, and where the chaser is.
struct LiveTile: View {
    @EnvironmentObject var model: AppModel
    let state: ChaserState
    let video: YouTubeVideo
    var onWatch: () -> Void

    var body: some View {
        Button(action: onWatch) {
            VStack(alignment: .leading, spacing: 6) {
                Thumb(url: video.liveFrameURL(refresh: model.frameRefresh))
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 4) {
                            Text(video.statusConfirmed ? "LIVE" : "LIVE?")
                                .font(.caption2.bold())
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(.red, in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(.white)
                            if let n = video.viewers {
                                Text("\(n.formatted()) watching")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(6)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.circle.fill").font(.title).foregroundStyle(.white.opacity(0.9)).padding(6)
                    }
                Text(state.chaser.name).font(.headline)
                Text(video.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let d = distanceText(state.position) {
                    Label(d, systemImage: "location.fill").font(.caption2).foregroundStyle(.blue)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func distanceText(_ p: SpotterPosition?) -> String? {
        guard let p, let ref = model.currentReferencePoint else { return nil }
        let d = Geo.distanceMiles(ref, p.point)
        return "\(Int(d.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: ref, to: p.point)))\(p.time.map { " · \($0.ago)" } ?? "")"
    }
}

struct ChaserRow: View {
    @EnvironmentObject var model: AppModel
    let state: ChaserState

    var body: some View {
        let v = state.live ?? state.upcoming ?? state.videos.first ?? state.latestShort
        HStack(spacing: 10) {
            if let v { Thumb(url: v.thumbnailURL).frame(width: 96) } else {
                Image(systemName: "person.crop.circle").font(.largeTitle).foregroundStyle(.secondary).frame(width: 96)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(state.chaser.name).font(.subheadline.weight(.semibold))
                    if state.live != nil { Pill(text: "LIVE", color: .red) } else if state.upcoming != nil { Pill(text: "Soon", color: .blue) }
                    if state.position != nil { Image(systemName: "location.fill").font(.caption2).foregroundStyle(.blue) }
                }
                if let v {
                    Text(v.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Text(v.published.ago).font(.caption2).foregroundStyle(.secondary)
                } else if let e = state.lastError {
                    Text(e).font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct SpotterRow: View {
    @EnvironmentObject var model: AppModel
    let spotter: SpotterPosition
    let miles: Double

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: spotter.heading == nil ? "mappin.circle.fill" : "location.north.circle.fill")
                .rotationEffect(.degrees(spotter.heading ?? 0))
                .font(.title2)
                .foregroundStyle(spotter.hasStream ? Color.red : Color.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(spotter.name).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if let n = spotter.note, !n.isEmpty { Text(n).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            if let u = spotter.webURL {
                Link(destination: u) { Image(systemName: spotter.hasStream ? "play.rectangle.fill" : "safari") }
                    .font(.title3)
            }
        }
        .padding(8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var detail: String {
        var parts: [String] = []
        if let ref = model.currentReferencePoint {
            parts.append("\(Int(miles.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: ref, to: spotter.point)))")
        }
        if let h = spotter.heading { parts.append("heading \(Compass.abbreviation(for: h))") } else { parts.append("stopped") }
        if let t = spotter.time { parts.append(t.ago) }
        return parts.joined(separator: " · ")
    }
}

/// One chaser: live / upcoming stream, links, location and latest videos.
struct ChaserDetailView: View {
    @EnvironmentObject var model: AppModel
    let chaserID: String
    @State private var watching: YouTubeVideo?

    private var state: ChaserState? { model.chaserStates.first { $0.chaser.id == chaserID } }

    var body: some View {
        List {
            if let st = state {
                if let v = st.live ?? st.upcoming {
                    Section(st.live != nil ? "Live now" : "Going live") {
                        Button { watching = v } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Thumb(url: st.live != nil ? v.liveFrameURL(refresh: model.frameRefresh) : v.thumbnailURL)
                                Text(v.title).font(.subheadline)
                                if let t = v.scheduledStart, st.live == nil {
                                    Text("Starts \(t.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.blue)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section("Links") {
                    if let u = st.chaser.liveURL { Link(destination: u) { Label("Live page on YouTube", systemImage: "dot.radiowaves.left.and.right") } }
                    if let u = st.chaser.streamsURL { Link(destination: u) { Label("Past streams", systemImage: "play.rectangle.on.rectangle") } }
                    if let u = st.chaser.postsURL { Link(destination: u) { Label("YouTube posts", systemImage: "text.bubble") } }
                    if let u = st.chaser.xURL { Link(destination: u) { Label("X (Twitter) @\(st.chaser.xHandle)", systemImage: "at") } }
                    if let u = st.chaser.websiteURL { Link(destination: u) { Label("Website / tracker", systemImage: "safari") } }
                }
                Section("Location") {
                    if let p = st.position {
                        Map(initialPosition: .region(MKCoordinateRegion(center: p.point.coordinate, latitudinalMeters: 60_000, longitudinalMeters: 60_000))) {
                            Annotation(st.chaser.name, coordinate: p.point.coordinate) {
                                Image(systemName: "video.circle.fill").font(.title).foregroundStyle(st.live != nil ? Color.red : Color.blue)
                            }
                            UserAnnotation()
                        }
                        .frame(height: 200)
                        .listRowInsets(EdgeInsets())
                        if let ref = model.currentReferencePoint {
                            let d = Geo.distanceMiles(ref, p.point)
                            Text("\(Int(d.rounded())) miles \(Compass.name(for: Geo.bearing(from: ref, to: p.point))) of you\(p.heading.map { ", heading \(Compass.name(for: $0))" } ?? "")")
                        }
                        if let t = p.time { Text("SpotterNetwork position, updated \(t.ago)").font(.caption).foregroundStyle(.secondary) }
                    } else {
                        Text(st.chaser.spotterName == nil
                             ? "Location isn't looked up for this channel."
                             : "Not sharing a position on SpotterNetwork right now (or their SpotterNetwork name differs from \"\(st.chaser.spotterName ?? "")\"; change it in Chaser settings).")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section("Latest videos & streams") {
                    if st.videos.isEmpty, let s = st.latestShort {
                        Link(destination: s.watchURL) { Text("Latest Short: \(s.title)").font(.subheadline) }
                    }
                    ForEach(st.videos) { v in
                        Button { watching = v } label: {
                            HStack(spacing: 10) {
                                Thumb(url: v.thumbnailURL).frame(width: 110)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(v.title).font(.subheadline).lineLimit(3)
                                    HStack(spacing: 6) {
                                        Text(v.published.ago).font(.caption2).foregroundStyle(.secondary)
                                        if v.status == .live { Pill(text: "LIVE", color: .red) }
                                        if v.status == .upcoming { Pill(text: "Upcoming", color: .blue) }
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Text("This chaser isn't in your list anymore.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(state?.chaser.name ?? "Chaser")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $watching) { v in ChaserWatchView(video: v) }
    }
}

/// Watch a stream inside Storm Radio (YouTube's mobile page), or hand it to the YouTube app.
struct ChaserWatchView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let video: YouTubeVideo

    var body: some View {
        NavigationStack {
            SimpleWebView(url: URL(string: "https://m.youtube.com/watch?v=\(video.id)")!)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(video.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Button { UIApplication.shared.open(video.watchURL) } label: { Label("YouTube app", systemImage: "arrow.up.forward.app") }
                    }
                }
        }
        // Keep the audio session up while a stream plays here (the radio would otherwise release it after talking).
        .onAppear { model.speech.holdSession = true }
        .onDisappear { model.speech.holdSession = model.scanner.needsAudioSession }
    }
}

/// A plain web page.
struct SimpleWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.applicationNameForUserAgent = "Version/17.0 Mobile/15E148 Safari/604.1"
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.allowsBackForwardNavigationGestures = true
        w.load(URLRequest(url: url))
        return w
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Settings

struct ChaserSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var adding = false
    @State private var showKeyHelp = false

    var body: some View {
        Form {
            Section {
                SecureField("YouTube API key (optional)", text: $model.settings.general.chasers.youtubeAPIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                DisclosureGroup("How to get a free key", isExpanded: $showKeyHelp) {
                    Text("""
                    1. Open console.cloud.google.com and sign in with any Google account.
                    2. Create a project (any name).
                    3. APIs & Services › Library › "YouTube Data API v3" › Enable.
                    4. APIs & Services › Credentials › Create credentials › API key. Copy it here.
                    Storm Radio uses about 1 of the 10,000 free daily units per refresh.
                    """)
                    .font(.caption)
                }
            } header: {
                Text("YouTube")
            } footer: {
                Text("Without a key Storm Radio reads each channel's public feed and guesses \"live\" from titles like \"🔴 LIVE…\". With a key it knows exactly who's live or scheduled, and how many are watching.")
            }
            Section {
                ModePicker(title: "When someone goes live", mode: $model.settings.general.chasers.liveAlerts)
                IntStepper(title: "Check every", value: $model.settings.general.chasers.refreshMinutes, range: 2...30, unit: " min")
            } footer: {
                Text("Going-live alerts are checked in the background while monitoring is on.")
            }
            Section {
                Toggle("Show spotters near me", isOn: $model.settings.general.chasers.showSpotters)
                VStack(alignment: .leading) {
                    Text("Within \(Int(model.settings.general.chasers.spotterRadiusMiles)) miles")
                    Slider(value: $model.settings.general.chasers.spotterRadiusMiles, in: 25...400, step: 25)
                }
            } header: {
                Text("SpotterNetwork")
            } footer: {
                Text("Chasers who share their position on SpotterNetwork show up on the Chasers tab and the map, with their stream link when they list one.")
            }
            Section {
                ForEach($model.settings.general.chasers.list) { $c in
                    NavigationLink { ChaserEditView(chaser: $c) } label: {
                        HStack {
                            Text(c.name)
                            Spacer()
                            if !c.enabled { Text("Off").foregroundStyle(.secondary) }
                        }
                    }
                }
                .onDelete { model.settings.general.chasers.list.remove(atOffsets: $0) }
                .onMove { model.settings.general.chasers.list.move(fromOffsets: $0, toOffset: $1) }
                Button { adding = true } label: { Label("Add a chaser or channel", systemImage: "plus.circle.fill") }
                Button("Add back the built-in chasers") {
                    for c in ChaserCatalog.defaults where !model.settings.general.chasers.list.contains(where: { $0.id == c.id }) {
                        model.settings.general.chasers.list.append(c)
                    }
                }
            } header: {
                HStack { Text("Chasers"); Spacer(); EditButton().font(.caption) }
            }
        }
        .navigationTitle("Chasers & streams")
        .sheet(isPresented: $adding) { AddChaserView() }
    }
}

struct ChaserEditView: View {
    @Binding var chaser: Chaser
    @State private var otherChannels = ""

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $chaser.name)
                Toggle("Follow", isOn: $chaser.enabled)
            }
            Section {
                TextField("Channel id (UC…)", text: $chaser.youtubeChannelID).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Handle (without @)", text: $chaser.youtubeHandle).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Backup channel ids, comma separated", text: $otherChannels)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit(commit)
            } header: {
                Text("YouTube")
            }
            Section {
                TextField("X (Twitter) handle", text: $chaser.xHandle).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Website or tracker link", text: $chaser.website).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("Name on SpotterNetwork (- = don't look)", text: $chaser.spotterNetworkName)
            } header: {
                Text("Links & location")
            } footer: {
                Text("Their position comes from SpotterNetwork when they share it publicly. Leave the name empty to use the name above.")
            }
        }
        .navigationTitle(chaser.name)
        .onAppear { otherChannels = chaser.otherChannelIDs.joined(separator: ", ") }
        .onDisappear(perform: commit)
    }

    private func commit() {
        chaser.otherChannelIDs = otherChannels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Add a chaser from a YouTube handle or channel link (looks up the channel id).
struct AddChaserView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var channel = ""
    @State private var status: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("YouTube @handle or channel link", text: $channel)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let s = status { Text(s).font(.caption).foregroundStyle(.secondary) }
                } footer: {
                    Text("Examples: @ReedTimmerWx, youtube.com/@FreddyMcKinney, or a youtube.com/channel/UC… link.")
                }
            }
            .navigationTitle("Add a chaser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(working ? "Looking up…" : "Add") { Task { await add() } }
                        .disabled(working || channel.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func add() async {
        working = true
        defer { working = false }
        var id = YouTubeFeed.channelID(fromInput: channel)
        let handle = YouTubeFeed.handle(fromInput: channel) ?? ""
        if id == nil, !handle.isEmpty {
            id = try? await WeatherClient().youtubeChannelID(handle: handle)
        }
        guard let channelID = id else {
            status = "Couldn't find that channel. Check the handle, or paste the channel's link."
            return
        }
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? (handle.isEmpty ? "New chaser" : handle) : name
        model.settings.general.chasers.list.append(Chaser(name: title, youtubeChannelID: channelID, youtubeHandle: handle))
        await model.refreshChasers()
        dismiss()
    }
}
