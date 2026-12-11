import SwiftUI
import UIKit
import WebKit
import AVFoundation
import StormRadioCore

/// Live scanner audio.
///
/// Broadcastify's own pages (feeds list, player and ads) run in one web view that lives as long as the app, so audio
/// keeps playing after you close the browser sheet or lock the phone. Direct stream URLs you add play in AVPlayer.
/// While Storm Radio talks, web audio is paused and streams are turned down (optional).
@MainActor
final class ScannerService: NSObject, ObservableObject {
    @Published var browserPresented = false
    @Published private(set) var pageTitle = ""
    @Published private(set) var pageURL: URL?
    @Published private(set) var loading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var webPlaying = false
    /// Feeds playing in the mixer, most important first.
    @Published private(set) var channels: [MixerChannel] = []
    @Published private(set) var mixerPaused = false
    /// Who's been talking (recent traffic), observed separately by the views that show it.
    let activity = ScannerActivity()
    private var pendingChannels = Set<String>()
    /// Title of the page that started playing.
    @Published private(set) var webPlayingTitle: String?
    /// Message shown at the top of the browser ("Finding Cleveland County…").
    @Published var notice: String?
    @Published private(set) var directory: ScannerDirectory
    @Published private(set) var pendingCounty: County?
    /// Feeds linked from the page that's open (for "play without ads" with Premium).
    @Published private(set) var pageFeeds: [Broadcastify.FeedLink] = []
    /// A Broadcastify Premium login is saved (Keychain).
    @Published private(set) var premiumConfigured = false

    var settings = ScannerSettings() {
        didSet { if !settings.pauseDuringSpeech { speechActivity(false) } }
    }
    /// Called when something starts or stops playing (the speech center keeps the audio session up meanwhile).
    var onPlayingChanged: ((Bool) -> Void)?

    private var pendingGenre: Broadcastify.Genre = .all
    private var webViewStorage: WKWebView?
    private var observations: [NSKeyValueObservation] = []
    private var mixerTimer: Timer?
    private var stateTimer: Timer?
    private var speaking = false
    private var suspendedForSpeech = false
    private var lastReportedPlaying = false

    override init() {
        directory = Self.loadDirectory()
        super.init()
        premiumConfigured = premiumHeader != nil
    }

    // MARK: Broadcastify Premium

    private static let userKey = "broadcastify.username"
    private static let passKey = "broadcastify.password"

    var premiumUsername: String { KeychainStore.get(Self.userKey) ?? "" }

    /// Saves (or with empty values, removes) the Premium login in the Keychain.
    func setPremium(username: String, password: String) {
        let u = username.trimmingCharacters(in: .whitespaces)
        KeychainStore.set(u.isEmpty ? nil : u, for: Self.userKey)
        if !password.isEmpty || u.isEmpty { KeychainStore.set(u.isEmpty ? nil : password, for: Self.passKey) }
        premiumConfigured = premiumHeader != nil
    }

    private var premiumHeader: String? {
        guard let u = KeychainStore.get(Self.userKey), !u.isEmpty, let p = KeychainStore.get(Self.passKey), !p.isEmpty else { return nil }
        return Broadcastify.basicAuthHeader(username: u, password: p)
    }

    /// The feed shown in the browser right now, if it's a feed page.
    var currentFeedID: Int? { pageURL.flatMap(Broadcastify.feedID(from:)) }

    /// Plays a feed's direct audio with your Premium login: no web page, no ads, turned down (not paused) while the radio talks.
    /// It joins whatever else is playing (`minutes`: stop after that long; `only`: replace the others).
    func playPremium(feedID: Int, title: String, minutes: Int? = nil, only: Bool = false) {
        guard let header = premiumHeader else {
            notice = "Add your Broadcastify Premium login in Settings › Scanners to play feeds without the web page."
            return
        }
        addChannel(Broadcastify.premiumStreamURL(feedID: feedID), name: title, headers: ["Authorization": header], minutes: minutes, only: only,
                   id: Broadcastify.feedURL(feedID).absoluteString)
    }

    /// Checks the login against a feed's audio server: "Works", "Wrong username or password"...
    func testPremium(feedID: Int = 318) async -> String {
        guard let header = premiumHeader else { return "Enter your username and password first." }
        var req = URLRequest(url: Broadcastify.premiumStreamURL(feedID: feedID))
        req.setValue(header, forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 20
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: req)
            bytes.task.cancel()
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200..<300: return "Works. Premium feeds will play without the web page."
            case 401, 403: return "The audio server didn't accept that login (HTTP \(code)). Check the username, password and Premium status."
            case 404: return "Login looks fine, but that test feed is offline."
            default: return "The audio server answered HTTP \(code)."
            }
        } catch {
            return "Couldn't reach the audio server: \(error.localizedDescription)"
        }
    }

    var streamPlaying: Bool { !channels.isEmpty && !mixerPaused }

    /// "Norman Police" or "3 feeds · EMSA first".
    var streamTitle: String? {
        guard let top = channels.first else { return nil }
        return channels.count == 1 ? top.name : "\(channels.count) feeds · \(top.name) first"
    }

    var isPlaying: Bool { webPlaying || streamPlaying }

    /// Something is loaded (playing or paused): show the scanner bar.
    var hasAudio: Bool { webPlaying || !channels.isEmpty }

    var nowPlayingTitle: String? {
        if streamPlaying { return streamTitle }
        if webPlaying { return webPlayingTitle ?? (pageTitle.isEmpty ? "Scanner" : Broadcastify.cleanTitle(pageTitle)) }
        return nil
    }

    /// True while the browser is open or audio plays: the audio session must stay active.
    var needsAudioSession: Bool { isPlaying || browserPresented }

    var webView: WKWebView {
        if let w = webViewStorage { return w }
        let w = makeWebView()
        webViewStorage = w
        return w
    }

    // MARK: Opening things

    /// Opens Broadcastify's feed list for a county (finding its page through the state list the first time).
    func open(_ county: County, genre: Broadcastify.Genre = .all) {
        notice = nil
        let lookup = directory.lookup(county)
        if settings.openInSafari {
            UIApplication.shared.open(directory.url(for: county, genre: genre))
            return
        }
        prepareSession()
        if case .county(let e) = lookup {
            pendingCounty = nil
            load(Broadcastify.countyURL(ctid: e.ctid, genre: genre))
        } else {
            pendingCounty = county
            pendingGenre = genre
            notice = "Finding \(county.displayName) on Broadcastify…"
            load(Broadcastify.stateURL(stateFIPS: county.stateFIPS))
        }
        browserPresented = true
    }

    /// Opens a state's feed list (statewide feeds like highway patrol, and every county with feeds).
    func openState(_ stateFIPS: String) {
        notice = nil
        pendingCounty = nil
        let url = Broadcastify.stateURL(stateFIPS: stateFIPS)
        if settings.openInSafari { UIApplication.shared.open(url); return }
        prepareSession()
        load(url)
        browserPresented = true
    }

    /// A saved feed: Premium feeds and streams join the mixer; web pages open in the browser.
    func play(_ feed: ScannerFeed, minutes: Int? = nil, only: Bool = false) {
        guard let url = URL(string: feed.url.trimmingCharacters(in: .whitespaces)) else { notice = "That link isn't valid."; return }
        if premiumConfigured, let id = Broadcastify.feedID(from: url) {
            playPremium(feedID: id, title: feed.name, minutes: minutes, only: only)
        } else if feed.isDirectStream {
            addChannel(url, name: feed.name, minutes: minutes, only: only)
        } else if settings.openInSafari {
            UIApplication.shared.open(url)
        } else {
            notice = nil
            prepareSession()
            load(url)
            browserPresented = true
        }
    }

    func showBrowser() {
        if webViewStorage?.url == nil { load(URL(string: Broadcastify.site + "/listen/")!) }
        prepareSession()
        browserPresented = true
    }

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
        startStateTimer()
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }

    func openCurrentInSafari() {
        guard let u = webViewStorage?.url else { return }
        UIApplication.shared.open(u)
    }

    /// The feed on the current page, ready to save.
    var currentFeed: ScannerFeed? {
        guard let u = webViewStorage?.url, Broadcastify.feedID(from: u) != nil || !Broadcastify.isBroadcastify(u) else { return nil }
        let name = Broadcastify.cleanTitle(pageTitle)
        return ScannerFeed(name: name.isEmpty ? (u.host ?? "Scanner") : name, url: u.absoluteString)
    }

    // MARK: Stopping

    func stopAll() {
        stopStream()
        stopWeb()
    }

    func stopWeb() {
        guard let w = webViewStorage else { return }
        w.pauseAllMediaPlayback(completionHandler: nil)
        suspendedForSpeech = false
        webPlaying = false
        reportPlaying()
    }

    /// Stops every feed in the mixer.
    func stopStream() {
        for ch in channels {
            ch.player.pause()
            ch.observation = nil
            ch.metadataObservation = nil
            activity.ended(ch, now: Date())
        }
        channels = []
        mixerPaused = false
        mixerTimer?.invalidate()
        mixerTimer = nil
        reportPlaying()
    }

    /// Pause / resume the whole mixer.
    func toggleStream() {
        guard !channels.isEmpty else { return }
        mixerPaused.toggle()
        if mixerPaused {
            channels.forEach { $0.player.pause() }
            activity.paused(channels, now: Date())
        } else {
            stopWeb()
            prepareSession()
            channels.forEach { $0.player.play() }
        }
        reportPlaying()
    }

    /// Replaces everything with one stream (used for "only this").
    func playStream(_ url: URL, title: String, headers: [String: String] = [:]) {
        addChannel(url, name: title, headers: headers, only: true)
    }

    // MARK: Mixer

    /// Adds a feed to the mixer (at the bottom of the priority list). Already playing: just updates its timer.
    func addChannel(_ url: URL, name: String, headers: [String: String] = [:], minutes: Int? = nil, only: Bool = false, id: String? = nil) {
        let key = id ?? url.absoluteString
        let until = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        stopWeb()
        notice = nil
        if only { for ch in channels where ch.id != key { remove(ch) } }
        if let existing = channels.first(where: { $0.id == key }) {
            existing.until = until
            objectWillChange.send()
            return
        }
        guard !pendingChannels.contains(key) else { return }
        pendingChannels.insert(key)
        Task {
            defer { pendingChannels.remove(key) }
            var target = url
            let ext = url.pathExtension.lowercased()
            if ext == "pls" || ext == "m3u" {
                if let result = try? await URLSession.shared.data(from: url),
                   let u = StreamPlaylist.firstURL(in: String(decoding: result.0, as: UTF8.self)) {
                    target = u
                }
            }
            // Premium streams need the login header ("AVURLAssetHTTPHeaderFieldsKey" is the long-standing AVFoundation option for it).
            let asset = headers.isEmpty ? AVURLAsset(url: target) : AVURLAsset(url: target, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            let item = AVPlayerItem(asset: asset)
            let player = AVPlayer(playerItem: item)
            let ch = MixerChannel(id: key, name: name, player: player, until: until)
            ch.observation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                let failed = item.status == .failed
                let message = item.error?.localizedDescription
                Task { @MainActor in
                    guard let self, failed else { return }
                    ch.failed = message ?? "couldn't play"
                    self.notice = "Couldn't play \(name): \(message ?? "unknown error")"
                    self.objectWillChange.send()
                }
            }
            listenForTalkgroups(item, ch)
            channels.append(ch)
            prepareSession()
            if mixerPaused {
                // Adding a feed resumes the paused ones too.
                mixerPaused = false
                channels.forEach { $0.player.play() }
            }
            applyVolumes()
            player.play()
            startMixerTimer()
            reportPlaying()
            // Measure its loudness so a busier, more important feed can talk over the others.
            if let track = try? await asset.loadTracks(withMediaType: .audio).first,
               let mix = MeterTap.audioMix(for: track, meter: ch.meter) {
                item.audioMix = mix
            }
        }
    }

    func removeChannel(_ id: String) {
        guard let ch = channels.first(where: { $0.id == id }) else { return }
        remove(ch)
        reportPlaying()
    }

    /// Many feeds send the talkgroup / unit on the air as the stream's "now playing" text.
    private func listenForTalkgroups(_ item: AVPlayerItem, _ ch: MixerChannel) {
        let listener = StreamMetadataListener { [weak self, weak ch] text in
            guard let self, let ch else { return }
            self.streamLabel(text, for: ch)
        }
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(listener, queue: .main)
        item.add(output)
        ch.metadataListener = listener
        // Some streams only show up through the older timedMetadata property; repeats are ignored.
        ch.metadataObservation = item.observe(\.timedMetadata, options: [.new]) { item, _ in
            listener.deliver(item.timedMetadata ?? [])
        }
    }

    private func streamLabel(_ raw: String, for ch: MixerChannel) {
        guard raw != ch.rawLabel else { return }
        ch.rawLabel = raw
        let label = ScannerMetadata.clean(raw, feedName: ch.name)?.text
        ch.detail = label
        activity.label(label, for: ch, now: Date())
    }

    private func remove(_ ch: MixerChannel) {
        ch.player.pause()
        ch.observation = nil
        ch.metadataObservation = nil
        activity.ended(ch, now: Date())
        channels.removeAll { $0.id == ch.id }
        if channels.isEmpty {
            mixerTimer?.invalidate()
            mixerTimer = nil
            mixerPaused = false
        }
    }

    func moveChannels(from: IndexSet, to: Int) {
        channels.move(fromOffsets: from, toOffset: to)
        applyVolumes()
    }

    /// One tap: this feed becomes the most important.
    func makeTop(_ id: String) {
        guard let i = channels.firstIndex(where: { $0.id == id }), i > 0 else { return }
        channels.insert(channels.remove(at: i), at: 0)
        applyVolumes()
    }

    /// One tap: "EMS first", "Police first"...
    func prioritize(_ category: FeedCategory) {
        let order = ScannerMixer.prioritized(channels.map { $0.name }, first: category)
        channels = order.map { channels[$0] }
        applyVolumes()
    }

    func toggleMute(_ id: String) {
        guard let ch = channels.first(where: { $0.id == id }) else { return }
        ch.muted.toggle()
        applyVolumes()
        objectWillChange.send()
    }

    /// Keep a feed for `minutes` more (nil = until removed).
    func setTimer(_ id: String, minutes: Int?) {
        guard let ch = channels.first(where: { $0.id == id }) else { return }
        ch.until = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        objectWillChange.send()
    }

    /// Starts your usual lineup (saved feeds you marked) together, in its order. Feeds that only open as a web page
    /// (no Premium login, not a direct stream) can't join the mixer and are skipped.
    func playLineup(_ feeds: [ScannerFeed]) {
        let playable = feeds.filter { f in
            guard let u = URL(string: f.url.trimmingCharacters(in: .whitespaces)) else { return false }
            return f.isDirectStream || (premiumConfigured && Broadcastify.feedID(from: u) != nil)
        }
        guard !playable.isEmpty else {
            notice = "Your lineup plays together with a Broadcastify Premium login (Settings › Scanners) or direct stream links."
            return
        }
        for f in playable { play(f) }
    }

    private func startMixerTimer() {
        guard mixerTimer == nil else { return }
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickMixer() }
        }
        RunLoop.main.add(t, forMode: .common)
        mixerTimer = t
    }

    /// Reads the meters, ends timed feeds, and sets every feed's volume from the priority rules.
    private func tickMixer() {
        let now = Date()
        var changed = false
        for ch in channels where ch.until.map({ $0 <= now }) ?? false {
            remove(ch)
            changed = true
        }
        let threshold = Float(settings.activityThreshold)
        for ch in channels {
            let raw = ch.meter.level.pointee
            ch.level = max(raw, ch.level * 0.75)
            if raw > threshold && !ch.muted { ch.lastTalk = now }
        }
        if !mixerPaused { activity.tick(channels, now: now) }
        applyVolumes()
        if changed { reportPlaying() }
    }

    private func applyVolumes() {
        let vols = ScannerMixer.volumes(active: channels.map { $0.talking }, muted: channels.map { $0.muted }, mode: settings.priorityMode,
                                        duck: Float(settings.duckVolume), background: Float(settings.backgroundVolume),
                                        speaking: speaking && settings.pauseDuringSpeech, speechDuck: 0.15)
        for (ch, v) in zip(channels, vols) where abs(ch.player.volume - v) > 0.01 {
            ch.player.volume = v
        }
    }

    // MARK: Talking over the scanner

    /// Storm Radio started (true) or finished (false) talking.
    func speechActivity(_ active: Bool) {
        speaking = active
        if active && settings.pauseDuringSpeech {
            if webPlaying, let w = webViewStorage {
                w.setAllMediaPlaybackSuspended(true, completionHandler: nil)
                suspendedForSpeech = true
            }
        } else {
            if suspendedForSpeech, let w = webViewStorage {
                w.setAllMediaPlaybackSuspended(false, completionHandler: nil)
            }
            suspendedForSpeech = false
        }
        applyVolumes()
    }

    // MARK: Audio session

    func prepareSession() {
        let s = AVAudioSession.sharedInstance()
        if s.category != .playback || !s.categoryOptions.contains(.mixWithOthers) {
            try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        try? s.setActive(true)
        lastReportedPlaying = true
        onPlayingChanged?(true)
    }

    private func reportPlaying() {
        let now = needsAudioSession
        guard now != lastReportedPlaying else { return }
        lastReportedPlaying = now
        onPlayingChanged?(now)
    }

    func browserClosed() {
        reportPlaying()
        if !isPlaying { stopStateTimer() }
    }

    // MARK: Web view

    private static let mediaScript = """
    (function () {
      function post(s) { try { window.webkit.messageHandlers.scanner.postMessage(s); } catch (e) {} }
      document.addEventListener('playing', function () { post('playing'); }, true);
      document.addEventListener('pause', function () { post('paused'); }, true);
      document.addEventListener('ended', function () { post('paused'); }, true);
    })();
    """

    private func makeWebView() -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsAirPlayForMediaPlayback = true
        cfg.applicationNameForUserAgent = "Version/17.0 Mobile/15E148 Safari/604.1"
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Self.mediaScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.add(ScriptMessageProxy { [weak self] body in
            Task { @MainActor in self?.mediaEvent(body) }
        }, name: "scanner")
        cfg.userContentController = ucc
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: cfg)
        w.navigationDelegate = self
        w.allowsBackForwardNavigationGestures = true
        observations = [
            w.observe(\.title, options: [.new]) { [weak self] wv, _ in
                let t = wv.title ?? ""
                Task { @MainActor in self?.pageTitle = t }
            },
            w.observe(\.url, options: [.new]) { [weak self] wv, _ in
                let u = wv.url
                Task { @MainActor in self?.pageURL = u }
            },
            w.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                let l = wv.isLoading
                Task { @MainActor in self?.loading = l }
            },
            w.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                let b = wv.canGoBack
                Task { @MainActor in self?.canGoBack = b }
            },
            w.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                let f = wv.canGoForward
                Task { @MainActor in self?.canGoForward = f }
            },
        ]
        return w
    }

    private func mediaEvent(_ body: String) {
        switch body {
        case "playing":
            webPlaying = true
            webPlayingTitle = Broadcastify.cleanTitle(pageTitle)
            // A web player can't be turned down like the mixer's feeds, so the mixer pauses (resume it from the scanner bar).
            if streamPlaying { toggleStream() }
            if speaking && settings.pauseDuringSpeech { speechActivity(true) }
        case "paused":
            if !suspendedForSpeech { refreshPlaybackState() }
        default: break
        }
        reportPlaying()
    }

    private func startStateTimer() {
        guard stateTimer == nil else { return }
        stateTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPlaybackState() }
        }
    }

    private func stopStateTimer() {
        stateTimer?.invalidate()
        stateTimer = nil
    }

    /// Asks WebKit whether anything is playing (catches players that don't send media events).
    func refreshPlaybackState() {
        guard let w = webViewStorage else { return }
        w.requestMediaPlaybackState { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                let playing = state == .playing || state == .suspended
                if playing && !self.webPlaying { self.webPlayingTitle = Broadcastify.cleanTitle(self.pageTitle) }
                self.webPlaying = playing
                self.reportPlaying()
                if !playing && !self.browserPresented && !self.streamPlaying { self.stopStateTimer() }
            }
        }
    }

    /// After a page loads: learn county IDs from state pages, and finish "open this county".
    private func pageFinished() {
        guard let w = webViewStorage, let url = w.url else { return }
        pageFeeds = []
        if Broadcastify.isBroadcastify(url) {
            w.evaluateJavaScript(Broadcastify.feedHarvestScript) { [weak self] result, _ in
                let json = result as? String
                Task { @MainActor in
                    guard let self else { return }
                    var links = Broadcastify.feedLinks(fromJSON: json ?? "[]")
                    // On a feed's own page, offer that feed first.
                    if let id = Broadcastify.feedID(from: url), !links.contains(where: { $0.id == id }) {
                        links.insert(Broadcastify.FeedLink(id: id, name: Broadcastify.cleanTitle(self.pageTitle)), at: 0)
                    }
                    self.pageFeeds = links
                }
            }
        }
        if let st = Broadcastify.stateFIPS(from: url) {
            w.evaluateJavaScript(Broadcastify.harvestScript) { [weak self] result, _ in
                let json = result as? String
                Task { @MainActor in self?.harvested(json ?? "[]", stateFIPS: st) }
            }
        } else if pendingCounty != nil, Broadcastify.countyID(from: url) != nil || !Broadcastify.isBroadcastify(url) {
            pendingCounty = nil
            notice = nil
        }
    }

    private func harvested(_ json: String, stateFIPS: String) {
        let entries = Broadcastify.entries(fromJSON: json)
        if !entries.isEmpty {
            directory.record(stateFIPS: stateFIPS, entries: entries)
            saveDirectory()
        }
        guard let c = pendingCounty, c.stateFIPS == stateFIPS else { return }
        switch directory.lookup(c) {
        case .county(let e):
            pendingCounty = nil
            notice = nil
            load(Broadcastify.countyURL(ctid: e.ctid, genre: pendingGenre))
        case .noFeeds:
            pendingCounty = nil
            let near = directory.countiesWithFeeds(near: c).map(\.shortName)
            notice = "Broadcastify has no feeds for \(c.displayName). Showing statewide feeds"
                + (near.isEmpty ? "." : ". Nearby counties with feeds: \(near.joined(separator: ", ")).")
        case .unknown:
            notice = "Tap \(c.shortName) in the county list below."
        }
    }

    func forgetCountyPages() {
        directory = ScannerDirectory()
        saveDirectory()
    }

    // MARK: Saving what was learned

    private static var directoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("scanner-directory.json")
    }

    private static func loadDirectory() -> ScannerDirectory {
        guard let data = try? Data(contentsOf: directoryURL) else { return ScannerDirectory() }
        return (try? JSONDecoder().decode(ScannerDirectory.self, from: data)) ?? ScannerDirectory()
    }

    private func saveDirectory() {
        let url = Self.directoryURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(directory) { try? data.write(to: url, options: .atomic) }
    }
}

extension ScannerService: WKNavigationDelegate {
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.pageFinished() }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in self.notice = "Couldn't load the page: \(text)" }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        guard ns.code != NSURLErrorCancelled else { return }
        let text = error.localizedDescription
        Task { @MainActor in self.notice = "Couldn't load the page: \(text)" }
    }
}

/// Forwards web page messages without the web view keeping the service alive forever.
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    let handler: (String) -> Void

    init(_ handler: @escaping (String) -> Void) {
        self.handler = handler
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        handler(message.body as? String ?? "")
    }
}

/// The persistent web view, shown in the browser sheet.
struct ScannerWebView: UIViewRepresentable {
    let service: ScannerService

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .systemBackground
        attach(to: container)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if service.webView.superview !== uiView { attach(to: uiView) }
    }

    private func attach(to container: UIView) {
        let w = service.webView
        w.removeFromSuperview()
        ScannerParking.unpark(w)
        w.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(w)
        NSLayoutConstraint.activate([
            w.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            w.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            w.topAnchor.constraint(equalTo: container.topAnchor),
            w.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: ()) {
        // Keep the web view (and its audio) alive in the window while the sheet is closed.
        ScannerParking.park(uiView.subviews.compactMap { $0 as? WKWebView }.first)
    }
}

/// Keeps the web view in the window (tiny and invisible) so WebKit keeps playing audio after the sheet closes.
@MainActor
enum ScannerParking {
    static func park(_ webView: WKWebView?) {
        guard let w = webView else { return }
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.windows.first
        guard let win = window else { return }
        w.removeFromSuperview()
        w.translatesAutoresizingMaskIntoConstraints = true
        w.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
        w.alpha = 0.01
        w.isUserInteractionEnabled = false
        win.insertSubview(w, at: 0)
    }

    static func unpark(_ webView: WKWebView) {
        webView.alpha = 1
        webView.isUserInteractionEnabled = true
    }
}
