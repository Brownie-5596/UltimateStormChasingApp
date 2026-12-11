import Foundation

/// A storm chaser / weather streamer you follow.
public struct Chaser: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// YouTube channel id ("UC…"): used for their latest videos and live streams.
    public var youtubeChannelID: String
    /// More channels of theirs (backup / second channel).
    public var otherChannelIDs: [String]
    /// YouTube handle without the @ (for links).
    public var youtubeHandle: String
    /// X (Twitter) handle without the @.
    public var xHandle: String
    /// Website or location-tracker page.
    public var website: String
    /// Their name on SpotterNetwork, for their location. Empty = same as `name`; "-" = don't look.
    public var spotterNetworkName: String
    public var enabled: Bool

    public init(id: String = UUID().uuidString, name: String, youtubeChannelID: String = "", otherChannelIDs: [String] = [],
                youtubeHandle: String = "", xHandle: String = "", website: String = "", spotterNetworkName: String = "", enabled: Bool = true) {
        self.id = id
        self.name = name
        self.youtubeChannelID = youtubeChannelID
        self.otherChannelIDs = otherChannelIDs
        self.youtubeHandle = youtubeHandle
        self.xHandle = xHandle
        self.website = website
        self.spotterNetworkName = spotterNetworkName
        self.enabled = enabled
    }

    public var channelIDs: [String] {
        ([youtubeChannelID] + otherChannelIDs).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("UC") }
    }

    public var channelURL: URL? {
        let h = youtubeHandle.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        if !h.isEmpty { return URL(string: "https://www.youtube.com/@\(h)") }
        guard !youtubeChannelID.isEmpty else { return nil }
        return URL(string: "https://www.youtube.com/channel/\(youtubeChannelID)")
    }

    public var liveURL: URL? { channelURL?.appendingPathComponent("live") }
    public var streamsURL: URL? { channelURL?.appendingPathComponent("streams") }
    public var postsURL: URL? { channelURL?.appendingPathComponent("posts") }

    public var xURL: URL? {
        let h = xHandle.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        return h.isEmpty ? nil : URL(string: "https://x.com/\(h)")
    }

    public var websiteURL: URL? {
        let w = website.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return nil }
        return URL(string: w.lowercased().hasPrefix("http") ? w : "https://" + w)
    }

    public var spotterName: String? {
        let n = spotterNetworkName.trimmingCharacters(in: .whitespaces)
        if n == "-" { return nil }
        return n.isEmpty ? name : n
    }
}

/// Chasers settings, shared by all profiles.
public struct ChaserSettings: Codable, Hashable, Sendable {
    public var list: [Chaser]
    /// Optional free YouTube Data API key: exact live / upcoming status and viewer counts.
    public var youtubeAPIKey: String
    /// Say when a chaser you follow goes live.
    public var liveAlerts: AnnounceMode
    /// Show SpotterNetwork spotters near you on the Chasers tab and the map.
    public var showSpotters: Bool
    public var spotterRadiusMiles: Double
    public var refreshMinutes: Int
    /// Built-in chasers this settings file already knew about (newer built-ins are added once).
    public var knownDefaults: [String]

    public init(list: [Chaser] = ChaserCatalog.defaults, youtubeAPIKey: String = "", liveAlerts: AnnounceMode = .off,
                showSpotters: Bool = true, spotterRadiusMiles: Double = 150, refreshMinutes: Int = 4,
                knownDefaults: [String] = ChaserCatalog.defaults.map(\.id)) {
        self.list = list
        self.youtubeAPIKey = youtubeAPIKey
        self.liveAlerts = liveAlerts
        self.showSpotters = showSpotters
        self.spotterRadiusMiles = spotterRadiusMiles
        self.refreshMinutes = refreshMinutes
        self.knownDefaults = knownDefaults
    }

    /// Adds built-in chasers added in newer versions (once; removing one later keeps it removed).
    public mutating func mergeNewDefaults() {
        let known = Set(knownDefaults)
        for c in ChaserCatalog.defaults where !known.contains(c.id) && !list.contains(where: { $0.id == c.id }) {
            list.append(c)
        }
        knownDefaults = ChaserCatalog.defaults.map(\.id)
    }
}

/// Well-known chasers and storm streamers (channels checked on YouTube).
public enum ChaserCatalog {
    public static let defaults: [Chaser] = [
        Chaser(id: "reed-timmer", name: "Reed Timmer", youtubeChannelID: "UCV6hWxB0-u_IX7e-h4fEBAw", youtubeHandle: "ReedTimmerWx", xHandle: "ReedTimmerAccu"),
        Chaser(id: "brandon-copic", name: "Brandon Copic", youtubeChannelID: "UCPqLI_AohMn1jnFg8ocMyHA",
               otherChannelIDs: ["UCCYX1Dcxto436_bOkDiLdLg"], youtubeHandle: "BrandonCopicWx"),
        Chaser(id: "connor-croff", name: "Connor Croff", youtubeChannelID: "UCb0U1g5r4kH_NDMGiGRhysA", youtubeHandle: "ConnorCroff"),
        Chaser(id: "corey-gerken", name: "Corey Gerken", youtubeChannelID: "UCx5ex9rJumpj-oKgVJrP4hA", youtubeHandle: "coreygerkenwx"),
        Chaser(id: "vince-waelti", name: "Vince Waelti", youtubeChannelID: "UCqSk-ojoH2rgAuYadPLJgJA", youtubeHandle: "StormChaserVince"),
        Chaser(id: "tornado-paigeyy", name: "Tornado Paigeyy", youtubeChannelID: "UCCzfjxXs0o9h1cOgnnmc2Zw", youtubeHandle: "tornadopaigeyy"),
        Chaser(id: "freddy-mckinney", name: "Freddy McKinney", youtubeChannelID: "UCZSDkxJS7PRw9V0_Sm6U7jg", youtubeHandle: "FreddyMcKinney"),
        Chaser(id: "john-mckinney", name: "John McKinney", youtubeChannelID: "UCWMRFAo3Cvd7W8yQpQwsOQA", youtubeHandle: "johnmckinneywx"),
        Chaser(id: "max-velocity", name: "Max Velocity", youtubeChannelID: "UCvBVK2ymNzPLRJrgip2GeQQ", youtubeHandle: "MaxVelocityWX", spotterNetworkName: "-"),
        Chaser(id: "ryan-hall", name: "Ryan Hall, Y'all", youtubeChannelID: "UCJHAT3Uvv-g3I8H3GhHWV7w", youtubeHandle: "RyanHallYall", spotterNetworkName: "-"),
        Chaser(id: "stormrunner-media", name: "StormRunner Media (Garrett Thompson)", youtubeChannelID: "UCBmOfiL9LC3dT4Ps2veVCoQ",
               youtubeHandle: "stormrunnermedia", spotterNetworkName: "Garrett Thompson"),
        Chaser(id: "live-storms-media", name: "Live Storms Media", youtubeChannelID: "UC1nJElGcVcTpeZJVyxEbzJw", youtubeHandle: "LiveStormsMedia",
               spotterNetworkName: "-"),
        Chaser(id: "tornado-titans", name: "Tornado Titans", youtubeChannelID: "UCri9Wr8e5rjVNeIwIQVhWcA", youtubeHandle: "TornadoTitans",
               spotterNetworkName: "-"),
        Chaser(id: "severe-studios", name: "Severe Studios", youtubeChannelID: "UCBtR7ynKM9odz-PW_7uyzDw", youtubeHandle: "SevereStudios",
               spotterNetworkName: "-"),
        Chaser(id: "aaron-jayjack", name: "Aaron Jayjack", youtubeChannelID: "UC8QZ-OIqfWKek1CpMvs2O3g", youtubeHandle: "AaronJayjack"),
        Chaser(id: "bryce-shelton", name: "Bryce Shelton", youtubeChannelID: "UCx5mbcG1iid4mjGz2eskLKw", youtubeHandle: "BryceShelton"),
    ]

    /// The built-ins of the first version with chasers (used to add newer ones to older settings files).
    public static let firstReleaseIDs = ["reed-timmer", "brandon-copic", "connor-croff", "corey-gerken", "vince-waelti", "tornado-paigeyy",
                                         "freddy-mckinney", "john-mckinney", "max-velocity", "ryan-hall"]
}

// MARK: - YouTube

public enum LiveStatus: String, Codable, Sendable {
    case live, upcoming, ended, none, unknown
}

public struct YouTubeVideo: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var channelID: String
    public var title: String
    public var published: Date
    public var isShort: Bool = false
    public var status: LiveStatus = .unknown
    /// True when the status came from the YouTube API rather than a guess from the title.
    public var statusConfirmed: Bool = false
    public var scheduledStart: Date?
    public var actualStart: Date?
    public var viewers: Int?
    /// View count from the channel feed (0 for a stream that hasn't started yet).
    public var views: Int?

    public var watchURL: URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }
    public var thumbnailURL: URL { URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")! }
    /// For live streams YouTube refreshes this image every few minutes: the "latest frame".
    public func liveFrameURL(refresh: Int) -> URL { URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault_live.jpg?r=\(refresh)")! }

    /// Title reads like a live stream ("🔴 LIVE Storm Chasers…"), not an archive ("Live As It Happened").
    public var titleSaysLive: Bool {
        let t = title
        let lower = t.lowercased()
        if ["as it happened", "archive", "replay", "recap", "highlights", "full stream"].contains(where: { lower.contains($0) }) { return false }
        return t.contains("LIVE") || t.contains("🔴") || lower.hasPrefix("live:") || lower.hasPrefix("live -") || lower.contains("livestream")
    }
}

public enum YouTubeFeed {
    public static func rssURL(channelID: String) -> URL {
        URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(channelID)")!
    }

    /// Parses a channel's Atom feed (newest 15 uploads, including live streams).
    public static func parseRSS(_ data: Data) -> [YouTubeVideo] {
        let xml = String(decoding: data, as: UTF8.self)
        var out: [YouTubeVideo] = []
        for chunk in xml.components(separatedBy: "<entry>").dropFirst() {
            guard let id = tag("yt:videoId", in: chunk), let published = tag("published", in: chunk).flatMap(WxDate.iso) else { continue }
            let channel = tag("yt:channelId", in: chunk) ?? ""
            let title = unescape(tag("title", in: chunk) ?? "")
            let isShort = chunk.contains("/shorts/")
            var v = YouTubeVideo(id: id, channelID: channel, title: title, published: published, isShort: isShort)
            if let r = chunk.range(of: "<media:statistics views=\""), let end = chunk[r.upperBound...].firstIndex(of: "\"") {
                v.views = Int(chunk[r.upperBound..<end])
            }
            out.append(v)
        }
        return out.sorted { $0.published > $1.published }
    }

    static func tag(_ name: String, in s: String) -> String? {
        guard let a = s.range(of: "<\(name)>"), let b = s.range(of: "</\(name)>", range: a.upperBound..<s.endIndex) else { return nil }
        return String(s[a.upperBound..<b.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// YouTube Data API: status of up to 50 videos for 1 quota unit.
    public static func apiURL(ids: [String], key: String) -> URL {
        var c = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos")!
        c.queryItems = [
            URLQueryItem(name: "part", value: "snippet,liveStreamingDetails"),
            URLQueryItem(name: "id", value: ids.prefix(50).joined(separator: ",")),
            URLQueryItem(name: "fields", value: "items(id,snippet(liveBroadcastContent),liveStreamingDetails(actualStartTime,actualEndTime,scheduledStartTime,concurrentViewers))"),
            URLQueryItem(name: "key", value: key),
        ]
        return c.url!
    }

    /// Copies live status from a videos.list response onto the videos.
    public static func applyAPI(_ data: Data, to videos: inout [YouTubeVideo]) {
        struct R: Decodable {
            struct Item: Decodable {
                struct S: Decodable { var liveBroadcastContent: String? }
                struct L: Decodable { var actualStartTime: String?; var actualEndTime: String?; var scheduledStartTime: String?; var concurrentViewers: String? }
                var id: String
                var snippet: S?
                var liveStreamingDetails: L?
            }
            var items: [Item]?
        }
        guard let r = try? JSONDecoder().decode(R.self, from: data) else { return }
        var byID: [String: R.Item] = [:]
        for it in r.items ?? [] { byID[it.id] = it }
        for i in videos.indices {
            guard let it = byID[videos[i].id] else { continue }
            let l = it.liveStreamingDetails
            switch it.snippet?.liveBroadcastContent {
            case "live": videos[i].status = .live
            case "upcoming": videos[i].status = .upcoming
            default: videos[i].status = l?.actualEndTime != nil ? .ended : .none
            }
            videos[i].statusConfirmed = true
            videos[i].scheduledStart = WxDate.iso(l?.scheduledStartTime)
            videos[i].actualStart = WxDate.iso(l?.actualStartTime)
            videos[i].viewers = l?.concurrentViewers.flatMap { Int($0) }
        }
    }

    /// Without an API key, from the channel feed: a "LIVE" stream nobody has watched yet is a scheduled one (a chaser can
    /// have several scheduled), one from the last 8 hours with views is probably on now, older ones are over.
    public static func guess(_ v: YouTubeVideo, now: Date) -> LiveStatus {
        guard v.titleSaysLive else { return .none }
        let age = now.timeIntervalSince(v.published)
        if v.views == 0 && age < 7 * 86_400 { return .upcoming }
        return age < 8 * 3600 ? .live : .ended
    }
}

extension YouTubeFeed {
    /// Channel id from what you typed: "UC…", a channel link, or nil for a handle (look that up with `channelPageURL`).
    public static func channelID(fromInput s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("UC"), t.count == 24 { return t }
        if let r = t.range(of: "/channel/") {
            let id = String(t[r.upperBound...].prefix(24))
            return id.hasPrefix("UC") && id.count == 24 ? id : nil
        }
        return nil
    }

    /// "@ReedTimmerWx", "youtube.com/@ReedTimmerWx/streams" -> "ReedTimmerWx"
    public static func handle(fromInput s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let r = t.range(of: "@") {
            let h = t[r.upperBound...].prefix { $0.isLetter || $0.isNumber || "._-".contains($0) }
            return h.isEmpty ? nil : String(h)
        }
        return t.contains("/") || t.contains(" ") || t.isEmpty ? nil : t
    }

    public static func channelPageURL(handle: String) -> URL? { URL(string: "https://www.youtube.com/@\(handle)") }

    /// The channel id on a channel's public page (`<link rel="canonical" href=".../channel/UC…">`).
    public static func channelID(fromPage html: String) -> String? {
        for marker in ["<link rel=\"canonical\" href=\"https://www.youtube.com/channel/", "\"externalId\":\"", "itemprop=\"identifier\" content=\""] {
            if let r = html.range(of: marker) {
                let id = String(html[r.upperBound...].prefix(24))
                if id.hasPrefix("UC"), id.count == 24 { return id }
            }
        }
        return nil
    }
}

// MARK: - SpotterNetwork positions

/// A spotter's position from SpotterNetwork's public map feed (contact details are not kept).
public struct SpotterPosition: Hashable, Sendable, Identifiable {
    public var name: String
    public var point: GeoPoint
    public var time: Date?
    /// Direction of travel in degrees (nil when stationary).
    public var heading: Double?
    /// Their web link (often a YouTube or Twitch stream).
    public var web: String?
    public var note: String?

    public var id: String { "\(name)|\(point.lat)|\(point.lon)" }

    public var webURL: URL? {
        guard var w = web?.trimmingCharacters(in: .whitespaces), !w.isEmpty, w.contains(".") else { return nil }
        if !w.lowercased().hasPrefix("http") { w = "https://" + w }
        return URL(string: w.components(separatedBy: " ").first ?? w)
    }

    /// The web link is a live-stream channel.
    public var hasStream: Bool {
        guard let h = webURL?.host?.lowercased() else { return false }
        return h.contains("youtube.com") || h.contains("youtu.be") || h.contains("twitch.tv") || h.contains("kick.com")
    }
}

public enum SpotterNetworkFeed {
    public static let positionsURL = URL(string: "https://www.spotternetwork.org/feeds/gr.txt")!

    /// Parses the GRLevelX placefile of spotter positions.
    public static func parsePositions(_ text: String) -> [SpotterPosition] {
        var out: [SpotterPosition] = []
        var point: GeoPoint?
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Object:") {
                let c = line.dropFirst(7).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                point = c.count == 2 ? GeoPoint(lat: c[0], lon: c[1]) : nil
            } else if line.hasPrefix("Icon:"), let p = point, let q1 = line.firstIndex(of: "\""), let q2 = line.lastIndex(of: "\""), q1 < q2 {
                let body = String(line[line.index(after: q1)..<q2])
                let parts = body.components(separatedBy: "\\n")
                guard let name = parts.first?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { continue }
                var pos = SpotterPosition(name: name, point: p)
                for part in parts.dropFirst() {
                    let t = part.trimmingCharacters(in: .whitespaces)
                    if t.hasSuffix("UTC") { pos.time = f.date(from: t.replacingOccurrences(of: " UTC", with: "")) }
                    else if t.hasPrefix("Heading:"), let a = t.range(of: "("), let b = t.range(of: ")") {
                        pos.heading = Double(t[a.upperBound..<b.lowerBound])
                    } else if t.hasPrefix("Web:") { pos.web = String(t.dropFirst(4)).trimmingCharacters(in: .whitespaces) }
                    else if t.hasPrefix("Note:") { pos.note = String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
                    // Phone, Email and IM lines are deliberately ignored.
                }
                out.append(pos)
                point = nil
            }
        }
        return out
    }

    static func normalized(_ s: String) -> String {
        var t = s.lowercased()
        if let r = t.range(of: "(") { t = String(t[..<r.lowerBound]) }
        return t.filter { $0.isLetter || $0 == " " }.split(separator: " ").joined(separator: " ")
    }

    /// The newest position for a chaser (by their SpotterNetwork name).
    public static func position(for chaser: Chaser, in positions: [SpotterPosition]) -> SpotterPosition? {
        guard let name = chaser.spotterName else { return nil }
        let want = normalized(name)
        guard !want.isEmpty else { return nil }
        return positions.filter { normalized($0.name) == want }.max { ($0.time ?? .distantPast) < ($1.time ?? .distantPast) }
    }
}

// MARK: - Monitor

/// Everything known about one chaser right now.
public struct ChaserState: Identifiable, Sendable {
    public var chaser: Chaser
    /// Latest uploads and streams, newest first (Shorts left out).
    public var videos: [YouTubeVideo] = []
    /// Their newest Short (some channels post mostly Shorts between streams).
    public var latestShort: YouTubeVideo?
    public var position: SpotterPosition?
    public var lastError: String?

    public var id: String { chaser.id }
    /// The stream they're on now. With several (or a scheduled one listed first), the one people are actually watching.
    public var live: YouTubeVideo? {
        videos.filter { $0.status == .live }.max { a, b in
            (a.viewers ?? -1, a.views ?? -1, a.published) < (b.viewers ?? -1, b.views ?? -1, b.published)
        }
    }
    /// Their next scheduled stream (ones that were due more than 2 hours ago and never started are ignored).
    public var upcoming: YouTubeVideo? {
        let cutoff = Date().addingTimeInterval(-2 * 3600)
        return videos.filter { $0.status == .upcoming && ($0.scheduledStart.map { $0 > cutoff } ?? true) }
            .min { ($0.scheduledStart ?? .distantFuture) < ($1.scheduledStart ?? .distantFuture) }
    }
}

/// Keeps track of the chasers you follow: who's live, who's about to be, their latest videos and where they are.
public actor ChaserMonitor {
    let client: WeatherClient
    public private(set) var settings: ChaserSettings
    public private(set) var states: [String: ChaserState] = [:]
    /// SpotterNetwork positions (everyone sharing publicly).
    public private(set) var spotters: [SpotterPosition] = []
    public private(set) var lastRefresh: Date?
    public private(set) var lastError: String?
    var announced: Set<String> = []
    var initialized = false

    public init(settings: ChaserSettings, client: WeatherClient = WeatherClient()) {
        self.settings = settings
        self.client = client
    }

    public func apply(_ s: ChaserSettings) {
        settings = s
        let ids = Set(s.list.map(\.id))
        states = states.filter { ids.contains($0.key) }
        for c in s.list { states[c.id]?.chaser = c }
    }

    /// Live first (most viewers), then upcoming (soonest), then the rest by their newest video.
    public var ordered: [ChaserState] {
        let enabled = settings.list.filter(\.enabled).map { states[$0.id] ?? ChaserState(chaser: $0) }
        return enabled.sorted { a, b in
            func rank(_ s: ChaserState) -> Int { s.live != nil ? 0 : (s.upcoming != nil ? 1 : 2) }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if let la = a.live, let lb = b.live { return (la.viewers ?? 0) > (lb.viewers ?? 0) }
            return (a.videos.first?.published ?? .distantPast) > (b.videos.first?.published ?? .distantPast)
        }
    }

    /// Downloads SpotterNetwork positions only (the map's chaser layer).
    public func refreshPositions() async {
        guard let p = try? await client.spotterPositions() else { return }
        spotters = p
        for c in settings.list {
            var st = states[c.id] ?? ChaserState(chaser: c)
            st.position = SpotterNetworkFeed.position(for: c, in: p)
            states[c.id] = st
        }
    }

    /// Downloads everyone's latest videos (and their status with an API key) and, with `positions`, SpotterNetwork positions.
    /// Returns "went live" announcements when `liveAlerts` is on.
    public func refresh(now: Date = Date(), from reference: GeoPoint? = nil, compass: CompassStyle = .eight,
                        positions: Bool = true) async -> [Announcement] {
        let chasers = settings.list.filter(\.enabled)
        let client = self.client
        var fetched: [String: (videos: [YouTubeVideo], error: String?)] = [:]
        await withTaskGroup(of: (String, [YouTubeVideo], String?).self) { group in
            for c in chasers {
                group.addTask {
                    var videos: [YouTubeVideo] = []
                    var err: String?
                    for ch in c.channelIDs {
                        do { videos += try await client.youtubeFeed(channelID: ch) } catch { err = error.localizedDescription }
                    }
                    return (c.id, videos, videos.isEmpty ? err : nil)
                }
            }
            for await (id, v, e) in group { fetched[id] = (v, e) }
        }
        var all: [String: [YouTubeVideo]] = [:]
        var shorts: [String: YouTubeVideo] = [:]
        for c in chasers {
            shorts[c.id] = (fetched[c.id]?.videos ?? []).filter(\.isShort).max { $0.published < $1.published }
            let list = (fetched[c.id]?.videos ?? []).filter { !$0.isShort }.sorted { $0.published > $1.published }
            var seen = Set<String>()
            all[c.id] = Array(list.filter { seen.insert($0.id).inserted }.prefix(10))
        }
        // Live status: exact with an API key (newest 8 per chaser), otherwise a guess from the title.
        let key = settings.youtubeAPIKey.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            // Newest 8 per chaser: someone with several scheduled streams still has the live one checked.
            let ids = chasers.flatMap { (all[$0.id] ?? []).prefix(8).map(\.id) }
            var details: [YouTubeVideo] = chasers.flatMap { all[$0.id] ?? [] }
            var ok = true
            for start in stride(from: 0, to: ids.count, by: 50) {
                let batch = Array(ids[start..<min(ids.count, start + 50)])
                do { YouTubeFeed.applyAPI(try await client.youtubeVideoStatus(ids: batch, key: key), to: &details) }
                catch { ok = false; lastError = "YouTube API: \(error.localizedDescription)" }
            }
            if ok { lastError = nil }
            var byID: [String: YouTubeVideo] = [:]
            for d in details { byID[d.id] = d }
            for c in chasers { all[c.id] = (all[c.id] ?? []).map { byID[$0.id] ?? $0 } }
        }
        for c in chasers {
            all[c.id] = (all[c.id] ?? []).map { v in
                var v = v
                if !v.statusConfirmed { v.status = YouTubeFeed.guess(v, now: now) }
                return v
            }
        }
        if positions, settings.showSpotters || chasers.contains(where: { $0.spotterName != nil }) {
            if let p = try? await client.spotterPositions() { spotters = p }
        }
        var out: [Announcement] = []
        for c in chasers {
            var st = states[c.id] ?? ChaserState(chaser: c)
            st.chaser = c
            st.videos = all[c.id] ?? st.videos
            st.latestShort = shorts[c.id] ?? st.latestShort
            st.lastError = fetched[c.id]?.error
            st.position = SpotterNetworkFeed.position(for: c, in: spotters)
            states[c.id] = st
            if let live = st.live {
                if initialized, !announced.contains(live.id), settings.liveAlerts != .off {
                    out.append(liveAnnouncement(st, live, now: now, from: reference, compass: compass))
                }
                announced.insert(live.id)
            }
        }
        initialized = true
        lastRefresh = now
        return out
    }

    func liveAnnouncement(_ st: ChaserState, _ v: YouTubeVideo, now: Date, from ref: GeoPoint?, compass: CompassStyle) -> Announcement {
        var text = "\(st.chaser.name) is live: \(Spoken.normalizeForSpeech(v.title.replacingOccurrences(of: "🔴", with: "")))."
        if let p = st.position, let r = ref {
            let d = Geo.distanceMiles(r, p.point)
            text += " \(Spoken.distance(d)) to your \(Compass.name(for: Geo.bearing(from: r, to: p.point), style: compass))."
        }
        return Announcement(date: now, category: .system, title: "\(st.chaser.name) is live", spokenText: text, detailText: v.title,
                            mode: settings.liveAlerts, tone: .chimeUp, priority: 3, notify: true, link: v.watchURL, kind: "chaser")
    }
}
