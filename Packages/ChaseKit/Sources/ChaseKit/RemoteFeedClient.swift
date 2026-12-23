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
    /// Not straight from the engine: a saved copy, or the saved copy plus what the backup channel had (`backup`).
    public var fromCache: Bool
    /// Why fresh data couldn't be loaded (plain language), when `fromCache` is true.
    public var error: String?
    /// The engine couldn't be reached, but its backup ntfy topic answered.
    public var backup = false
    /// When the PC itself last wrote something (its own clock): not when the backup channel or the cache answered.
    public var lastWord: Date?
}

/// How feed bytes are fetched. The default reads `<base>/<feed>.json` over HTTPS.
public protocol RemoteFeedTransport: Sendable {
    func fetch(feed name: String) async throws -> Data
    /// Only what changed since `cursor` (from an earlier answer). An engine that doesn't know cursors sends everything.
    func fetch(feed name: String, since cursor: String?) async throws -> Data
}

public extension RemoteFeedTransport {
    func fetch(feed name: String, since cursor: String?) async throws -> Data { try await fetch(feed: name) }
}

public enum RemoteFeedError: LocalizedError, Equatable {
    case notConfigured
    case http(Int)
    case wrongFormat(String)
    case newerVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "The background engine's address isn't set (Settings › Background engine)."
        case .http(401): return "Your PC answered, but the app key is missing or wrong (Settings › Background engine)."
        case .http(let code): return "The engine's feed didn't load (HTTP \(code))."
        case .wrongFormat(let why): return "The engine sent something unexpected: \(why)"
        case .newerVersion(let v): return "The engine uses a newer feed format (\(v)). Update the app."
        }
    }
}

enum FeedHTTP {
    static func data(for req: URLRequest) async throws -> Data {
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

    /// The app key only travels encrypted (https), or inside this device (tests).
    static func isSafeForKey(_ url: URL) -> Bool {
        url.scheme == "https" || ["127.0.0.1", "localhost", "::1"].contains(url.host ?? "")
    }
}

/// HTTPS GET of `<baseURL>/<feed>.json`, with the engine's app key when there is one.
public struct HTTPFeedTransport: RemoteFeedTransport {
    public var baseURL: URL
    public var timeout: TimeInterval
    /// The engine's ENGINE_APP_KEY. Sent as a header, never in the address.
    public var key: String?

    public init(baseURL: URL, timeout: TimeInterval = 20, key: String? = nil) {
        self.baseURL = baseURL
        self.timeout = timeout
        self.key = key
    }

    public func request(feed name: String, since cursor: String?) -> URLRequest {
        var url = baseURL.appendingPathComponent("\(name).json")
        if let cursor, !cursor.isEmpty, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "since", value: cursor)]
            url = c.url ?? url
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let key, !key.isEmpty, FeedHTTP.isSafeForKey(url) { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return req
    }

    public func fetch(feed name: String) async throws -> Data { try await fetch(feed: name, since: nil) }

    public func fetch(feed name: String, since cursor: String?) async throws -> Data {
        try await FeedHTTP.data(for: request(feed: name, since: cursor))
    }
}

/// Reads the engine's private backup topic on ntfy (`GET <server>/<topic>/json?poll=1&since=…`). Each message holds one
/// small feed envelope.
public struct NtfyBackup: Sendable {
    public var server: URL
    public var topic: String
    public var timeout: TimeInterval
    /// For tests: gets the bytes instead of the network.
    var load: (@Sendable (URLRequest) async throws -> Data)?

    public init?(server: String, topic: String, timeout: TimeInterval = 20) {
        let t = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }),
              let url = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https" else { return nil }
        self.server = url
        self.topic = t
        self.timeout = timeout
    }

    struct Messages {
        var envelopes: [[String: JSONValue]] = []
        var lastID: String?
    }

    func messages(since: String?) async throws -> Messages {
        var c = URLComponents(url: server.appendingPathComponent(topic).appendingPathComponent("json"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "poll", value: "1"), URLQueryItem(name: "since", value: since ?? "12h")]
        guard let url = c?.url else { throw RemoteFeedError.notConfigured }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let data = try await (load ?? { try await FeedHTTP.data(for: $0) })(req)
        return Self.parse(data)
    }

    /// One JSON object per line; anything that isn't one of the engine's envelopes is skipped.
    static func parse(_ data: Data) -> Messages {
        var out = Messages()
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let m = JSONValue.fields(Data(line)),
                  m["event"]?.text == "message" else { continue }
            if let id = m["id"]?.text { out.lastID = id }
            guard let text = m["message"]?.text,
                  let env = JSONValue.fields(Data(text.utf8)),
                  env["format"]?.text == RemoteFeedClient.format,
                  (env["version"]?.whole ?? 1) <= RemoteFeedClient.supportedVersion else { continue }
            out.envelopes.append(env)
        }
        return out
    }
}

private extension JSONValue {
    var text: String? { if case .string(let s) = self { return s } else { return nil } }
    var flag: Bool? { if case .bool(let b) = self { return b } else { return nil } }
    var whole: Int? { if case .int(let i) = self { return i } else { return nil } }
    var list: [JSONValue]? { if case .array(let a) = self { return a } else { return nil } }
    /// A JSON object's fields.
    static func fields(_ d: Data?) -> [String: JSONValue]? {
        guard let d, let v = try? JSONDecoder.chaseKit.decode(JSONValue.self, from: d) else { return nil }
        return v.objectValue
    }
}

/// Just the envelope fields, read first so a wrong file gives a clear error.
private struct FeedHead: Decodable {
    var format: String?
    var version: Int?
}

/// Reads engine feeds, keeping the last good copy of each in the `OfflineStore` (module "remote-feeds") so the app
/// still shows something, with its age, when there's no signal.
///
/// Each answer carries a `cursor`; the next request sends it back and the engine answers with only what changed
/// (`full: false`, plus `removed` ids), which is merged into the saved copy. When the engine can't be reached, its
/// backup ntfy topic fills in what's new for the small feeds in `backupFeeds`.
public struct RemoteFeedClient: Sendable {
    public static let format = "ultimate-chase-feed"
    /// The newest envelope version this build understands.
    public static let supportedVersion = 1
    public static let cacheModule = "remote-feeds"
    /// Feeds the engine also puts on its backup topic. Lightning isn't one: old flashes must never look new.
    public static let backupFeeds: Set<String> = ["local-reports", "engine-pings", "engine-status"]
    /// The backup only ever adds, so it's capped.
    static let backupKeep = 400

    public var transport: RemoteFeedTransport?
    public var cache: OfflineStore?
    public var backup: NtfyBackup?

    public init(transport: RemoteFeedTransport?, cache: OfflineStore?, backup: NtfyBackup? = nil) {
        self.transport = transport
        self.cache = cache
        self.backup = backup
    }

    /// A client for the address in `RemoteFeedSettings` (no transport when it's empty or not a valid URL).
    /// `key` and `backupTopic` come from the Keychain.
    public init(settings: RemoteFeedSettings, cache: OfflineStore?, key: String? = nil, backupTopic: String? = nil) {
        let url = Self.feedsURL(settings.baseURL)
        self.init(transport: url.map { HTTPFeedTransport(baseURL: $0, key: key?.trimmingCharacters(in: .whitespacesAndNewlines)) },
                  cache: cache, backup: backupTopic.flatMap { NtfyBackup(server: settings.ntfyServer, topic: $0) })
    }

    /// The feeds folder for a typed address. A bare Tailscale address ("https://my-pc.tail1234.ts.net") gets `/feeds`.
    public static func feedsURL(_ typed: String) -> URL? {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http" else { return nil }
        if url.path.isEmpty || url.path == "/", url.host?.hasSuffix(".ts.net") == true { return url.appendingPathComponent("feeds") }
        return url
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

    /// Puts a "what's new" answer into the saved copy: changed items replace old ones, `removed` ids go. A full answer
    /// (or one from an engine without cursors) is returned as it came. Works on the raw JSON, so fields this build
    /// doesn't know are kept. nil = the answer can't be used with this saved copy; ask for everything.
    static func merge(_ answer: Data, into saved: Data?) -> Data? {
        guard var new = JSONValue.fields(answer), new["full"]?.flag == false else { return answer }
        guard let old = JSONValue.fields(saved), let was = old["items"]?.list, let changed = new["items"]?.list else { return nil }
        var drop = Set(changed.compactMap(itemID))
        drop.formUnion((new["removed"]?.list ?? []).compactMap(\.text))
        new["items"] = .array(changed + was.filter { v in itemID(v).map { !drop.contains($0) } ?? false })
        new["removed"] = nil
        new["full"] = .bool(true)
        return try? JSONEncoder.chaseKit.encode(JSONValue.object(new))
    }

    private static func itemID(_ v: JSONValue) -> String? { v.objectValue?["id"]?.text }

    private func savedField(_ data: Data?, _ key: String) -> String? {
        JSONValue.fields(data)?[key]?.text
    }

    private func save(_ data: Data, _ name: String, now: Date) {
        _ = try? cache?.save(data, module: Self.cacheModule, name: "\(name).json",
                             meta: OfflineMeta(title: "Engine feed: \(name)", source: "background engine", downloadedAt: now))
    }

    /// Fetches a feed (only what's new when there's a saved copy). When the engine can't be reached: the saved copy
    /// plus the backup topic, then the saved copy alone; throws only when there's nothing at all.
    public func fetch<Item>(_ name: String, as type: Item.Type, now: Date = Date()) async throws -> RemoteFeedResult<Item> {
        let saved = cache?.cached(module: Self.cacheModule, name: "\(name).json")
        do {
            guard let transport else { throw RemoteFeedError.notConfigured }
            var usable = saved?.data
            // A saved copy this build can't read any more is no base for changes.
            if let d = usable, (try? Self.decode(d, as: type)) == nil { usable = nil }
            var data = try await transport.fetch(feed: name, since: savedField(usable, "cursor"))
            if let merged = Self.merge(data, into: usable) {
                data = merged
            } else {
                data = try await transport.fetch(feed: name, since: nil)
            }
            let feed = try Self.decode(data, as: type)
            save(data, name, now: now)
            return RemoteFeedResult(feed: feed, fetchedAt: now, fromCache: false, error: nil, lastWord: feed.generated)
        } catch {
            let why = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if Self.backupFeeds.contains(name), let data = await fromBackup(name, saved: saved?.data),
               let feed = try? Self.decode(data, as: type) {
                save(data, name, now: now)
                return RemoteFeedResult(feed: feed, fetchedAt: now, fromCache: true, error: why, backup: true,
                                        lastWord: savedField(data, "backupHeard").flatMap(ISO8601.parse) ?? feed.generated)
            }
            if let saved, let feed = try? Self.decode(saved.data, as: type) {
                return RemoteFeedResult(feed: feed, fetchedAt: saved.savedAt, fromCache: true, error: why)
            }
            throw error
        }
    }

    /// The first `limit` items. A road closure is never cut: it only goes when it's too old for the reader.
    static func newest(_ items: [JSONValue], _ limit: Int) -> [JSONValue] {
        func closure(_ v: JSONValue) -> Bool {
            guard let s = v.objectValue?["road"]?.objectValue?["status"]?.text else { return false }
            return s != "reopened"
        }
        var room = max(0, limit - items.filter(closure).count)
        return items.filter { v in
            if closure(v) { return true }
            room -= 1
            return room >= 0
        }
    }

    /// The saved copy with the backup topic's news added (newest message wins). The engine's own cursor is kept, so the
    /// next time it answers it still sends everything the backup missed or shortened.
    private func fromBackup(_ name: String, saved: Data?) async -> Data? {
        guard let backup else { return nil }
        guard let got = try? await backup.messages(since: savedField(saved, "backupCursor")) else { return nil }
        let mine = got.envelopes.filter { $0["feed"]?.text == name }
        var env = JSONValue.fields(saved) ?? [:]
        guard !env.isEmpty || !mine.isEmpty else { return nil }
        for m in mine {
            guard let items = m["items"]?.list else { continue }
            let ids = Set(items.compactMap(Self.itemID))
            let old = env["items"]?.list ?? []
            for (k, v) in m where k != "items" { env[k] = v }
            env["items"] = .array(items + old.filter { v in Self.itemID(v).map { !ids.contains($0) } ?? false })
        }
        if let all = env["items"]?.list, all.count > Self.backupKeep { env["items"] = .array(Self.newest(all, Self.backupKeep)) }
        // The newest message of any feed counts as a sign of life.
        let words = got.envelopes.compactMap { $0["generated"]?.text } + [env["generated"]?.text, env["backupHeard"]?.text].compactMap { $0 }
        if let newest = words.compactMap(ISO8601.parse).max() { env["backupHeard"] = .string(ISO8601.string(newest)) }
        if let id = got.lastID { env["backupCursor"] = .string(id) }
        return try? JSONEncoder.chaseKit.encode(JSONValue.object(env))
    }
}

/// What the app tells the engine: roughly where you are while chasing, and whether a report turned out true. Only to
/// the owner's own engine, only with its app key.
public struct EngineLink: Sendable {
    public enum Verdict: String, Codable, Sendable {
        case right = "true"
        case wrong = "false"
        /// Takes an earlier answer back.
        case none = ""
    }

    public var root: URL
    public var key: String

    /// nil when there's no address or key, or the address isn't encrypted.
    public init?(settings: RemoteFeedSettings, key: String?) {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty,
              let url = RemoteFeedClient.feedsURL(settings.baseURL), FeedHTTP.isSafeForKey(url) else { return nil }
        root = url.lastPathComponent == "feeds" ? url.deletingLastPathComponent() : url
        self.key = key
    }

    func request(_ path: String, _ body: [String: JSONValue]) throws -> URLRequest {
        var req = URLRequest(url: root.appendingPathComponent("api").appendingPathComponent(path))
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder.chaseKit.encode(JSONValue.object(body))
        return req
    }

    /// Two decimals: within about half a mile. The exact position never leaves the device.
    public static func rounded(_ degrees: Double) -> Double { (degrees * 100).rounded() / 100 }

    func positionRequest(lat: Double, lon: Double, chasing: Bool) throws -> URLRequest {
        try request("position", ["lat": .number(Self.rounded(lat)), "lon": .number(Self.rounded(lon)), "chasing": .bool(chasing)])
    }

    public func sendPosition(lat: Double, lon: Double, chasing: Bool) async throws {
        _ = try await FeedHTTP.data(for: positionRequest(lat: lat, lon: lon, chasing: chasing))
    }

    public func vote(id: String, _ verdict: Verdict) async throws {
        _ = try await FeedHTTP.data(for: request("vote", ["id": .string(id), "verdict": .string(verdict.rawValue)]))
    }
}
