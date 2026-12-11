import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A feed published by the background engine (spec 05). Every feed has the same envelope:
///
/// ```json
/// {"format": "ultimate-chase-feed", "version": 1, "feed": "local-reports",
///  "generated": "2026-05-14T22:41:00Z", "items": [ … ]}
/// ```
///
/// `items` are whatever the feed defines (spec 05 documents each feed in `engine/FEED_FORMAT.md`). Unknown fields are
/// ignored, so the engine can add fields without breaking older app builds.
public struct RemoteFeed<Item: Codable & Sendable>: Codable, Sendable {
    public var format: String
    public var version: Int
    public var feed: String
    public var generated: Date
    public var items: [Item]

    public init(feed: String, generated: Date, items: [Item], version: Int = RemoteFeedClient.supportedVersion) {
        self.format = RemoteFeedClient.format
        self.version = version
        self.feed = feed
        self.generated = generated
        self.items = items
    }
}

/// What a fetch gave back: fresh data, or the last good copy (with its age) when the network failed.
public struct RemoteFeedResult<Item: Codable & Sendable>: Sendable {
    public var feed: RemoteFeed<Item>
    /// When this copy was downloaded.
    public var fetchedAt: Date
    public var fromCache: Bool
    /// Why fresh data couldn't be loaded (plain language), when `fromCache` is true.
    public var error: String?
}

/// How feed bytes are fetched. The default reads `<base>/<feed>.json` over HTTPS; spec 05 can add another transport
/// (for example an ntfy topic) without changing callers.
public protocol RemoteFeedTransport: Sendable {
    func fetch(feed name: String) async throws -> Data
}

public enum RemoteFeedError: LocalizedError, Equatable {
    case notConfigured
    case http(Int)
    case wrongFormat(String)
    case newerVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "The background engine's address isn't set (Settings › Background engine)."
        case .http(let code): return "The engine's feed didn't load (HTTP \(code))."
        case .wrongFormat(let why): return "The engine sent something unexpected: \(why)"
        case .newerVersion(let v): return "The engine uses a newer feed format (\(v)). Update the app."
        }
    }
}

/// Plain HTTPS GET of `<baseURL>/<feed>.json`.
public struct HTTPFeedTransport: RemoteFeedTransport {
    public var baseURL: URL
    public var timeout: TimeInterval

    public init(baseURL: URL, timeout: TimeInterval = 20) {
        self.baseURL = baseURL
        self.timeout = timeout
    }

    public func fetch(feed name: String) async throws -> Data {
        var req = URLRequest(url: baseURL.appendingPathComponent("\(name).json"))
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response): (Data, URLResponse?) = try await withCheckedThrowingContinuation { cont in
            URLSession.shared.dataTask(with: req) { data, response, error in
                if let error { cont.resume(throwing: error) }
                else { cont.resume(returning: (data ?? Data(), response)) }
            }.resume()
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw RemoteFeedError.http(http.statusCode)
        }
        return data
    }
}

/// Just the envelope fields, read first so a wrong file gives a clear error.
private struct FeedHead: Decodable {
    var format: String?
    var version: Int?
}

/// Reads engine feeds, keeping the last good copy of each in the `OfflineStore` (module "remote-feeds") so the app
/// still shows something, with its age, when there's no signal.
public struct RemoteFeedClient: Sendable {
    public static let format = "ultimate-chase-feed"
    /// The newest envelope version this build understands.
    public static let supportedVersion = 1
    public static let cacheModule = "remote-feeds"

    public var transport: RemoteFeedTransport?
    public var cache: OfflineStore?

    public init(transport: RemoteFeedTransport?, cache: OfflineStore?) {
        self.transport = transport
        self.cache = cache
    }

    /// A client for the address in `RemoteFeedSettings` (no transport when it's empty or not a valid URL).
    public init(settings: RemoteFeedSettings, cache: OfflineStore?) {
        let trimmed = settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: trimmed).flatMap { $0.scheme == "https" || $0.scheme == "http" ? $0 : nil }
        self.init(transport: url.map { HTTPFeedTransport(baseURL: $0) }, cache: cache)
    }

    /// Checks the envelope and decodes the items.
    public static func decode<Item>(_ data: Data, as: Item.Type) throws -> RemoteFeed<Item> {
        let dec = JSONDecoder.chaseKit
        guard let head = try? dec.decode(FeedHead.self, from: data) else { throw RemoteFeedError.wrongFormat("not JSON") }
        guard head.format == format else { throw RemoteFeedError.wrongFormat("format is \(head.format ?? "missing")") }
        if let v = head.version, v > supportedVersion { throw RemoteFeedError.newerVersion(v) }
        do {
            return try dec.decode(RemoteFeed<Item>.self, from: data)
        } catch {
            throw RemoteFeedError.wrongFormat(String(describing: error))
        }
    }

    /// Fetches a feed. On failure falls back to the cached copy; throws only when there's neither.
    public func fetch<Item>(_ name: String, as type: Item.Type, now: Date = Date()) async throws -> RemoteFeedResult<Item> {
        let cacheName = "\(name).json"
        do {
            guard let transport else { throw RemoteFeedError.notConfigured }
            let data = try await transport.fetch(feed: name)
            let feed = try Self.decode(data, as: type)
            _ = try? cache?.save(data, module: Self.cacheModule, name: cacheName,
                             meta: OfflineMeta(title: "Engine feed: \(name)", source: "background engine", downloadedAt: now))
            return RemoteFeedResult(feed: feed, fetchedAt: now, fromCache: false, error: nil)
        } catch {
            if let cached = cache?.cached(module: Self.cacheModule, name: cacheName),
               let feed = try? Self.decode(cached.data, as: type) {
                return RemoteFeedResult(feed: feed, fetchedAt: cached.savedAt, fromCache: true,
                                        error: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            throw error
        }
    }
}
