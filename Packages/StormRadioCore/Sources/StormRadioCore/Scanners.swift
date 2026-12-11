import Foundation

/// Links to live scanner audio on Broadcastify (the listening side of RadioReference).
///
/// Broadcastify's county pages use their own county IDs ("ctid"), not FIPS codes. State pages use the state FIPS
/// code ("stid", Oklahoma = 40) and link every county that has feeds. The app reads those links once per state
/// (`harvestScript`) and remembers them in a `ScannerDirectory`, so later taps go straight to the county.
public enum Broadcastify {
    public static let site = "https://www.broadcastify.com"

    /// Feed categories Broadcastify can filter a county page by.
    public enum Genre: String, CaseIterable, Codable, Sendable {
        case all = ""
        case publicSafety = "publicsafety"
        case amateur
        case aviation
        case rail
        case marine
        case other

        public var label: String {
            switch self {
            case .all: return "All feeds"
            case .publicSafety: return "Police & fire"
            case .amateur: return "Ham radio / Skywarn"
            case .aviation: return "Aviation"
            case .rail: return "Rail"
            case .marine: return "Marine"
            case .other: return "Other"
            }
        }
    }

    /// County feed list, e.g. https://www.broadcastify.com/listen/ctid/2141
    public static func countyURL(ctid: Int, genre: Genre = .all) -> URL {
        URL(string: "\(site)/listen/ctid/\(ctid)\(genre == .all ? "" : "/" + genre.rawValue)")!
    }

    /// State feed list with links to every county that has feeds, e.g. https://www.broadcastify.com/listen/stid/40
    public static func stateURL(stateFIPS: String, genre: Genre = .all) -> URL {
        let id = Int(stateFIPS) ?? 0
        return URL(string: "\(site)/listen/stid/\(id)\(genre == .all ? "" : "/" + genre.rawValue)")!
    }

    public static func feedURL(_ feedID: Int) -> URL { URL(string: "\(site)/listen/feed/\(feedID)")! }

    /// Two-digit state FIPS code from a state page URL ("/listen/stid/6" -> "06").
    public static func stateFIPS(from url: URL) -> String? {
        guard let n = number(after: "/listen/stid/", in: url) else { return nil }
        return n < 10 ? "0\(n)" : String(n)
    }

    public static func countyID(from url: URL) -> Int? { number(after: "/listen/ctid/", in: url) }
    public static func feedID(from url: URL) -> Int? { number(after: "/listen/feed/", in: url) }

    public static func isBroadcastify(_ url: URL) -> Bool { url.host?.lowercased().hasSuffix("broadcastify.com") ?? false }

    static func number(after marker: String, in url: URL) -> Int? {
        guard isBroadcastify(url), let r = url.path.range(of: marker) else { return nil }
        return Int(url.path[r.upperBound...].prefix(while: \.isNumber))
    }

    /// Feed name from a page title ("Oklahoma City Area Police and Fire Live Audio Feed" -> "Oklahoma City Area Police and Fire").
    public static func cleanTitle(_ title: String) -> String {
        var t = title
        for junk in [" | Broadcastify", " - Broadcastify", " Live Audio Feed", " - Live Audio Feeds", " Audio Feeds"] {
            if let r = t.range(of: junk) { t = String(t[..<r.lowerBound]) }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// JavaScript run on a Broadcastify state page. Returns a JSON array of {name, id, count} for each county link.
    public static let harvestScript = """
    (function () {
      var out = [], seen = {};
      var links = document.querySelectorAll('a[href*="/listen/ctid/"]');
      for (var i = 0; i < links.length; i++) {
        var a = links[i];
        var m = (a.getAttribute('href') || '').match(/\\/listen\\/ctid\\/(\\d+)/);
        if (!m) continue;
        var text = (a.textContent || '').replace(/\\s+/g, ' ').trim();
        var cm = text.match(/^(.*?)\\s*(\\d+)$/);
        var name = cm ? cm[1] : text;
        var count = cm ? parseInt(cm[2], 10) : null;
        if (!name) continue;
        var id = parseInt(m[1], 10);
        if (seen[id]) { if (count !== null && seen[id].count === null) seen[id].count = count; continue; }
        seen[id] = { name: name, id: id, count: count };
        out.push(seen[id]);
      }
      return JSON.stringify(out);
    })();
    """

    /// A feed linked from a Broadcastify page.
    public struct FeedLink: Codable, Hashable, Identifiable, Sendable {
        public var id: Int
        public var name: String
        public init(id: Int, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// JavaScript run on any Broadcastify page: the feeds it links to, as JSON [{id, name}].
    public static let feedHarvestScript = """
    (function () {
      var out = [], seen = {};
      var links = document.querySelectorAll('a[href*="/listen/feed/"]');
      for (var i = 0; i < links.length; i++) {
        var a = links[i];
        var m = (a.getAttribute('href') || '').match(/\\/listen\\/feed\\/(\\d+)/);
        if (!m) continue;
        var id = parseInt(m[1], 10);
        var name = (a.textContent || '').replace(/\\s+/g, ' ').trim();
        if (!name || seen[id]) continue;
        seen[id] = true;
        out.push({ id: id, name: name });
      }
      return JSON.stringify(out);
    })();
    """

    public static func feedLinks(fromJSON json: String) -> [FeedLink] {
        struct Raw: Decodable { var id: Int; var name: String }
        guard let data = json.data(using: .utf8), let raw = try? JSONDecoder().decode([Raw].self, from: data) else { return [] }
        var seen = Set<Int>()
        return raw.compactMap { r in
            let name = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard r.id > 0, !name.isEmpty, seen.insert(r.id).inserted else { return nil }
            return FeedLink(id: r.id, name: name)
        }
    }

    /// Premium subscribers' direct audio (no web page, no ads); the audio server asks for your Broadcastify login.
    public static func premiumStreamURL(feedID: Int) -> URL { URL(string: "https://audio.broadcastify.com/\(feedID).mp3")! }

    /// HTTP Basic credentials for the Premium audio server.
    public static func basicAuthHeader(username: String, password: String) -> String {
        "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
    }

    /// Parses what `harvestScript` returned.
    public static func entries(fromJSON json: String) -> [ScannerDirectory.Entry] {
        struct Raw: Decodable { var name: String; var id: Int; var count: Int? }
        guard let data = json.data(using: .utf8), let raw = try? JSONDecoder().decode([Raw].self, from: data) else { return [] }
        return raw.compactMap { r in
            let name = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, r.id > 0 else { return nil }
            return ScannerDirectory.Entry(name: name, ctid: r.id, feeds: r.count)
        }
    }
}

/// Which Broadcastify county pages exist, learned from state pages. Saved on the device between launches.
public struct ScannerDirectory: Codable, Hashable, Sendable {
    public struct Entry: Codable, Hashable, Sendable {
        public var name: String
        public var ctid: Int
        /// Number of feeds shown next to the county on the state page (when it shows one).
        public var feeds: Int?
        /// `CountyDirectory.matchKey` of the name, worked out once.
        public var key: String?

        public init(name: String, ctid: Int, feeds: Int?) {
            self.name = name
            self.ctid = ctid
            self.feeds = feeds
            self.key = CountyDirectory.matchKey(name)
        }
    }

    public struct StateList: Codable, Hashable, Sendable {
        public var fetched: Date
        public var entries: [Entry]
    }

    /// State FIPS ("40") -> counties with feeds.
    public var states: [String: StateList] = [:]

    public init() {}

    /// State lists older than this are read again the next time you open that state.
    public static let maxAge: TimeInterval = 14 * 24 * 3600

    public mutating func record(stateFIPS: String, entries: [Entry], now: Date = Date()) {
        guard !entries.isEmpty else { return }
        states[stateFIPS] = StateList(fetched: now, entries: entries)
    }

    /// True when this state's county list was read recently.
    public func knows(stateFIPS: String, now: Date = Date()) -> Bool {
        guard let s = states[stateFIPS] else { return false }
        return now.timeIntervalSince(s.fetched) < Self.maxAge
    }

    public enum Lookup: Equatable, Sendable {
        /// Broadcastify lists this county.
        case county(Entry)
        /// The state's list was read and this county isn't on it (no feeds there).
        case noFeeds
        /// The state's list hasn't been read yet.
        case unknown
    }

    public func lookup(_ county: County, now: Date = Date()) -> Lookup {
        guard let list = states[county.stateFIPS] else { return .unknown }
        let key = county.matchKey
        if let e = list.entries.first(where: { ($0.key ?? CountyDirectory.matchKey($0.name)) == key }) { return .county(e) }
        return knows(stateFIPS: county.stateFIPS, now: now) ? .noFeeds : .unknown
    }

    /// Where to go for a county: its own page when known, otherwise the state page (where the app finds it).
    public func url(for county: County, genre: Broadcastify.Genre = .all, now: Date = Date()) -> URL {
        if case .county(let e) = lookup(county, now: now) { return Broadcastify.countyURL(ctid: e.ctid, genre: genre) }
        return Broadcastify.stateURL(stateFIPS: county.stateFIPS, genre: genre == .all ? .all : genre)
    }

    /// "4 feeds", "No feeds listed", or nil when not known yet.
    public func feedSummary(_ county: County, now: Date = Date()) -> String? {
        switch lookup(county, now: now) {
        case .county(let e):
            guard let n = e.feeds else { return "On Broadcastify" }
            return n == 1 ? "1 feed" : "\(n) feeds"
        case .noFeeds: return "No feeds listed"
        case .unknown: return nil
        }
    }

    /// Nearby counties that Broadcastify lists, for when the county you asked about has none.
    public func countiesWithFeeds(near county: County, limit: Int = 4, now: Date = Date()) -> [County] {
        CountyDirectory.within(miles: 80, of: county.point)
            .map(\.county)
            .filter { $0 != county }
            .filter { if case .county = lookup($0, now: now) { return true } else { return false } }
            .prefix(limit)
            .map { $0 }
    }
}

/// A scanner feed you saved: a web page (Broadcastify feed page, OpenMHz…) or a direct audio stream URL.
public struct ScannerFeed: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    /// County it belongs to (FIPS), if known.
    public var countyFIPS: String?

    public init(id: String = UUID().uuidString, name: String, url: String, countyFIPS: String? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.countyFIPS = countyFIPS
    }

    /// Direct audio (played by the app's own player) rather than a web page.
    public var isDirectStream: Bool {
        guard let u = URL(string: url) else { return false }
        let ext = u.pathExtension.lowercased()
        if ["mp3", "aac", "m3u", "m3u8", "pls", "ogg", "opus", "m4a"].contains(ext) { return true }
        let host = u.host?.lowercased() ?? ""
        return host.hasPrefix("audio.") || host.contains("stream") || host.contains("icecast") || host.contains("cdnstream")
    }
}

/// Playlist files (.pls / .m3u) point at the real stream; this finds the first stream URL in one.
public enum StreamPlaylist {
    public static func firstURL(in text: String) -> URL? {
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("file"), let eq = line.firstIndex(of: "=") {
                line = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            }
            if line.hasPrefix("#") || line.isEmpty { continue }
            if let u = URL(string: line), let s = u.scheme?.lowercased(), s == "http" || s == "https" { return u }
        }
        return nil
    }
}


// MARK: - Mixer (several feeds at once, with priority)

/// What kind of agency a feed is, from its name ("Norman Police and Fire" -> police, fire).
public enum FeedCategory: String, CaseIterable, Codable, Sendable {
    case ems, fire, police, skywarn, weather

    public var label: String {
        switch self {
        case .ems: return "EMS"
        case .fire: return "Fire"
        case .police: return "Police"
        case .skywarn: return "Skywarn / ham"
        case .weather: return "Weather"
        }
    }

    static let keywords: [FeedCategory: [String]] = [
        .ems: ["ems", "emsa", "ambulance", "medical", "medic", "paramedic", "hospital", "life flight", "fire/ems", "ems/fire"],
        .fire: ["fire", "fd", "vfd", "fire/ems", "ems/fire", "firefighter"],
        .police: ["police", "pd", "sheriff", "so", "law", "trooper", "troop", "highway patrol", "state patrol", "patrol", "dps",
                  "marshal", "constable", "security", "ohp"],
        .skywarn: ["skywarn", "ares", "races", "amateur", "ham", "repeater", "spotter", "arc", "warn"],
        .weather: ["noaa", "weather", "nws", "wx"],
    ]

    /// Every category a feed name mentions.
    public static func of(_ name: String) -> Set<FeedCategory> {
        let words = " " + name.lowercased().map { $0.isLetter || $0.isNumber || $0 == "/" ? $0 : " " }.reduce(into: "") { $0.append($1) } + " "
        var out = Set<FeedCategory>()
        for (cat, keys) in keywords where keys.contains(where: { words.contains(" \($0) ") }) { out.insert(cat) }
        return out
    }
}

public enum ScannerPriorityMode: String, CaseIterable, Codable, Sendable {
    /// A feed with traffic turns everything below it down (like a scanner's priority channel).
    case talkOver
    /// The top feed at full volume, the others quieter all the time.
    case fixed
    /// All the same volume.
    case equal

    public var label: String {
        switch self {
        case .talkOver: return "Talk over"
        case .fixed: return "Top loudest"
        case .equal: return "All equal"
        }
    }
}

public enum ScannerMixer {
    /// Volume for each feed, listed in priority order (first = most important).
    /// `active`: the feed has had traffic in the last moment. Muted feeds never talk over others.
    public static func volumes(active: [Bool], muted: [Bool], mode: ScannerPriorityMode, duck: Float, background: Float,
                               speaking: Bool, speechDuck: Float) -> [Float] {
        let n = active.count
        let firstActive = (0..<n).first { active[$0] && !(muted.indices.contains($0) && muted[$0]) }
        return (0..<n).map { i in
            if muted.indices.contains(i) && muted[i] { return 0 }
            var v: Float = 1
            switch mode {
            case .talkOver: if let t = firstActive, i > t { v = duck }
            case .fixed: if i > 0 { v = background }
            case .equal: break
            }
            return speaking ? v * speechDuck : v
        }
    }

    /// New order with feeds of `first` moved to the top (everything else keeps its order). One tap: "EMS first".
    public static func prioritized(_ names: [String], first: FeedCategory) -> [Int] {
        let idx = Array(names.indices)
        let top = idx.filter { FeedCategory.of(names[$0]).contains(first) }
        return top + idx.filter { !top.contains($0) }
    }
}

/// A local scanner news account (X, Facebook…) shown when you're in its states, e.g. "Omaha Scanner".
public struct ScannerAccount: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    /// Two-letter states it covers (empty = always shown).
    public var states: [String]

    public init(id: String = UUID().uuidString, name: String, url: String, states: [String] = []) {
        self.id = id
        self.name = name
        self.url = url
        self.states = states
    }

    public func applies(to state: String?) -> Bool {
        states.isEmpty || state.map { st in states.contains { $0.uppercased() == st.uppercased() } } ?? true
    }

    public static let defaults = [
        ScannerAccount(id: "omaha-scanner", name: "Omaha Scanner (X)", url: "https://x.com/omaha_scanner", states: ["NE", "IA"]),
    ]
}
