import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import StormRadioCore

/// A Bluesky account to follow (public, no key).
public struct BlueskyAccount: Codable, Hashable, Identifiable, Sendable {
    public var id: String { handle }
    /// "someone.bsky.social" (no @).
    public var handle: String
    /// Shown as the source name; the handle when empty.
    public var name: String
    /// Two-letter states it covers (empty = always on).
    public var states: [String]

    public init(handle: String, name: String = "", states: [String] = []) {
        self.handle = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased()
        self.name = name
        self.states = states
    }

    public var displayName: String { name.isEmpty ? "@\(handle)" : name }
}

/// An RSS feed (a sheriff's page feed, a news site, anything).
public struct RSSSource: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var states: [String]

    public init(id: String = UUID().uuidString, name: String, url: String, states: [String] = []) {
        self.id = id
        self.name = name
        self.url = url
        self.states = states
    }
}

/// Builds request addresses and reads the free sources the app polls itself.
public enum LocalSources {
    // MARK: Bluesky (AppView, no login)

    /// Author feed of one account (works without a login on the public AppView).
    public static func blueskyAuthorFeedURL(handle: String, limit: Int = 25) -> URL? {
        var c = URLComponents(string: "https://public.api.bsky.app/xrpc/app.bsky.feed.getAuthorFeed")
        c?.queryItems = [URLQueryItem(name: "actor", value: handle), URLQueryItem(name: "limit", value: String(limit)),
                         URLQueryItem(name: "filter", value: "posts_no_replies")]
        return c?.url
    }

    /// Search (must use api.bsky.app: the cached public host refuses search, and paging needs a login).
    public static func blueskySearchURL(query: String, since: Date?, limit: Int = 25) -> URL? {
        var c = URLComponents(string: "https://api.bsky.app/xrpc/app.bsky.feed.searchPosts")
        var items = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: String(limit)),
                     URLQueryItem(name: "sort", value: "latest")]
        if let since {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            items.append(URLQueryItem(name: "since", value: f.string(from: since)))
        }
        c?.queryItems = items
        return c?.url
    }

    struct BskyFeed: Decodable {
        struct Item: Decodable { var post: BskyPost }
        var feed: [Item]?
        var posts: [BskyPost]?
    }

    struct BskyPost: Decodable {
        struct Author: Decodable { var handle: String; var displayName: String? }
        struct Record: Decodable { var text: String?; var createdAt: String? }
        struct Embed: Decodable {
            var type: String?
            var media: Media?
            enum CodingKeys: String, CodingKey { case type = "$type", media }
        }
        struct Media: Decodable {
            var type: String?
            enum CodingKeys: String, CodingKey { case type = "$type" }
        }
        var uri: String
        var author: Author
        var record: Record
        var embed: Embed?
        var indexedAt: String?
    }

    /// Posts from `getAuthorFeed` or `searchPosts` as local reports (place found offline from the text when possible).
    public static func parseBluesky(_ data: Data, sourceName: String? = nil, fetchedAt: Date = Date(),
                                    geocoder: LocalGeocoder? = nil, near: GeoPoint? = nil) throws -> [LocalReport] {
        let feed = try JSONDecoder().decode(BskyFeed.self, from: data)
        let posts = (feed.feed?.map(\.post) ?? []) + (feed.posts ?? [])
        return posts.compactMap { p in
            let text = p.record.text ?? ""
            guard !text.isEmpty else { return nil }
            let rkey = p.uri.split(separator: "/").last.map(String.init) ?? ""
            let types = [p.embed?.type, p.embed?.media?.type].compactMap { $0 }
            let photo = types.contains { $0.contains("embed.images") }
            let video = types.contains { $0.contains("embed.video") }
            let posted = WxDate.iso(p.record.createdAt) ?? WxDate.iso(p.indexedAt) ?? fetchedAt
            let name = sourceName ?? p.author.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "@\(p.author.handle)"
            return LocalReport(
                id: "bsky|\(p.uri)", source: name, sourceKind: .bluesky, postedAt: posted, fetchedAt: fetchedAt, text: text,
                url: "https://bsky.app/profile/\(p.author.handle)/post/\(rkey)", hasPhoto: photo, hasVideo: video,
                place: geocoder?.locate(text, near: near))
        }
    }

    // MARK: IEMBot (every product an NWS office issues, as RSS)

    public static func iembotURL(office: String) -> URL? {
        URL(string: "https://weather.im/iembot-rss/wfo/\(NWSOffices.shortID(office).lowercased())chat.xml")
    }

    /// IEMBot product types kept for Feed › Local: storm reports, special weather statements, public information
    /// statements (damage surveys). Warnings stay with the radio.
    public static let iembotKeep = ["(LSR)", "(SPS)", "(PNS)", " reports ", "Local Storm Report", "Special Weather Statement",
                                    "Public Information Statement"]

    // MARK: RSS

    public struct RSSItem: Hashable, Sendable {
        public var title: String
        public var link: String?
        public var description: String
        public var pubDate: Date?
        public var guid: String?
        public var hasImage: Bool
    }

    /// Reads RSS 2.0 (and Atom entries, loosely).
    public static func parseRSS(_ data: Data) -> [RSSItem] {
        let delegate = RSSDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.items
    }

    /// RSS items as local reports. For IEMBot pass `iembot: true` to keep only report-like products.
    public static func reports(fromRSS items: [RSSItem], sourceName: String, kind: LocalSourceKind = .rss, iembot: Bool = false,
                               fetchedAt: Date = Date(), geocoder: LocalGeocoder? = nil, near: GeoPoint? = nil) -> [LocalReport] {
        items.compactMap { item in
            if iembot, !iembotKeep.contains(where: { item.title.contains($0) }) { return nil }
            let body = stripHTML(item.description)
            var text = item.title
            if !body.isEmpty, !body.hasPrefix(item.title) {
                // Product text can be long: keep the first part for the feed (the link opens the whole thing).
                text += "\n" + String(body.prefix(iembot ? 900 : 600))
            }
            let id = "rss|\(item.guid ?? item.link ?? item.title)"
            var r = LocalReport(id: id, source: sourceName, sourceKind: kind, postedAt: item.pubDate ?? fetchedAt, fetchedAt: fetchedAt,
                               text: text.trimmingCharacters(in: .whitespacesAndNewlines), url: item.link, hasPhoto: item.hasImage,
                               place: geocoder?.locate(item.title + " " + body, near: near))
            if item.pubDate == nil { r.timeUnknown = true }
            return r
        }
    }

    /// Plain text from HTML (tags removed, entities decoded, spaces tidied; line breaks kept).
    public static func stripHTML(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<br\\s*/?>|</p>|</pre>", with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " "]
        for (k, v) in entities { t = t.replacingOccurrences(of: k, with: v) }
        t = t.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\n\\s*\\n+", with: "\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func rfc822(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm Z"] {
            f.dateFormat = format
            if let d = f.date(from: s.trimmingCharacters(in: .whitespacesAndNewlines)) { return d }
        }
        return WxDate.iso(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

private final class RSSDelegate: NSObject, XMLParserDelegate {
    var items: [LocalSources.RSSItem] = []
    private var inItem = false
    private var element = ""
    private var fields: [String: String] = [:]
    private var hasImage = false
    private var atomLink: String?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName qName: String?,
                attributes: [String: String] = [:]) {
        let n = name.lowercased()
        if n == "item" || n == "entry" {
            inItem = true
            fields = [:]
            hasImage = false
            atomLink = nil
        }
        element = n
        guard inItem else { return }
        if n == "enclosure" || n == "media:content" || n == "media:thumbnail" {
            if (attributes["type"] ?? "image").hasPrefix("image") { hasImage = true }
        }
        if n == "link", let href = attributes["href"], atomLink == nil { atomLink = href }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        fields[element, default: ""] += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard inItem, let s = String(data: CDATABlock, encoding: .utf8) else { return }
        fields[element, default: ""] += s
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        let n = name.lowercased()
        if n == "item" || n == "entry" {
            inItem = false
            func f(_ k: String) -> String? {
                let v = fields[k]?.trimmingCharacters(in: .whitespacesAndNewlines)
                return v?.isEmpty == false ? v : nil
            }
            let description = f("description") ?? f("content:encoded") ?? f("summary") ?? f("content") ?? ""
            if description.range(of: "<img", options: .caseInsensitive) != nil { hasImage = true }
            items.append(LocalSources.RSSItem(
                title: LocalSources.stripHTML(f("title") ?? ""), link: f("link") ?? atomLink, description: description,
                pubDate: (f("pubdate") ?? f("published") ?? f("updated") ?? f("dc:date")).flatMap(LocalSources.rfc822),
                guid: f("guid") ?? f("id"), hasImage: hasImage))
        }
        element = ""
    }
}
