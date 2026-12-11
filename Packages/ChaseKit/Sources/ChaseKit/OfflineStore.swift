import Foundation

/// What we know about a downloaded file (kept in a small `<name>.meta.json` next to it).
public struct OfflineMeta: Codable, Hashable, Sendable {
    /// Plain-language name shown in Settings › Offline files ("Nebraska roads").
    public var title: String
    /// Where it came from (URL or a short description). Never a secret.
    public var source: String
    public var downloadedAt: Date
    /// Two-letter state or region code, if it belongs to one ("NE").
    public var region: String?
    /// Version or release tag of the data, if known (used for "update available").
    public var version: String?

    public init(title: String, source: String = "", downloadedAt: Date = Date(), region: String? = nil, version: String? = nil) {
        self.title = title
        self.source = source
        self.downloadedAt = downloadedAt
        self.region = region
        self.version = version
    }
}

/// One file in the offline store.
public struct OfflineItem: Identifiable, Hashable, Sendable {
    /// `<module>/<name>`.
    public var id: String { "\(module)/\(name)" }
    public var module: String
    public var name: String
    public var url: URL
    public var sizeBytes: Int64
    public var modified: Date
    public var meta: OfflineMeta?

    /// When the data was downloaded (meta if present, else the file date).
    public var savedAt: Date { meta?.downloadedAt ?? modified }
    public var title: String { meta?.title ?? name }
}

/// Where downloaded files live: one folder per module under one root, with size, age and delete.
///
/// Use it for anything worth keeping offline: map files (PMTiles), the last good copy of a feed, guides. The app
/// puts the root in Application Support (not Caches, so iOS doesn't purge map downloads) and excludes it from backup.
public final class OfflineStore: @unchecked Sendable {
    public enum StoreError: LocalizedError, Equatable {
        case badName(String)

        public var errorDescription: String? {
            switch self {
            case .badName(let n): return "\"\(n)\" can't be used as a file name."
            }
        }
    }

    public let root: URL
    private let fm = FileManager.default
    static let metaSuffix = ".meta.json"

    public init(root: URL) {
        self.root = root
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// The folder for a module's files (created if needed). Modules may write there directly (e.g. streaming a
    /// large download to disk) and then call `setMeta`.
    public func directory(for module: String) throws -> URL {
        try Self.check(module)
        let url = root.appendingPathComponent(module, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public func url(module: String, name: String) throws -> URL {
        try Self.check(name)
        return try directory(for: module).appendingPathComponent(name)
    }

    /// Saves data atomically (and its meta). Returns the file URL.
    @discardableResult
    public func save(_ data: Data, module: String, name: String, meta: OfflineMeta? = nil) throws -> URL {
        let url = try self.url(module: module, name: name)
        try data.write(to: url, options: .atomic)
        if let meta { try setMeta(meta, module: module, name: name) }
        return url
    }

    public func setMeta(_ meta: OfflineMeta, module: String, name: String) throws {
        let url = try self.url(module: module, name: name)
        try JSONEncoder.chaseKit.encode(meta).write(to: URL(fileURLWithPath: url.path + Self.metaSuffix), options: .atomic)
    }

    public func meta(module: String, name: String) -> OfflineMeta? {
        guard let url = try? self.url(module: module, name: name),
              let data = try? Data(contentsOf: URL(fileURLWithPath: url.path + Self.metaSuffix)) else { return nil }
        return try? JSONDecoder.chaseKit.decode(OfflineMeta.self, from: data)
    }

    /// The last saved copy and when it was saved (for "cache what was last downloaded and show its age").
    public func cached(module: String, name: String) -> (data: Data, savedAt: Date)? {
        guard let url = try? self.url(module: module, name: name), let data = try? Data(contentsOf: url) else { return nil }
        let date = meta(module: module, name: name)?.downloadedAt ?? modified(url) ?? Date.distantPast
        return (data, date)
    }

    /// All files (optionally one module's), biggest first. Meta files are not listed.
    public func items(module: String? = nil) -> [OfflineItem] {
        let modules: [String]
        if let module { modules = [module] } else {
            modules = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { !$0.hasPrefix(".") }
        }
        var out: [OfflineItem] = []
        for m in modules {
            let dir = root.appendingPathComponent(m, isDirectory: true)
            let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            for n in names where !n.hasSuffix(Self.metaSuffix) && !n.hasPrefix(".") {
                let url = dir.appendingPathComponent(n)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let date = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
                out.append(OfflineItem(module: m, name: n, url: url, sizeBytes: size, modified: date, meta: meta(module: m, name: n)))
            }
        }
        return out.sorted { $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.id < $1.id }
    }

    public func totalBytes(module: String? = nil) -> Int64 {
        items(module: module).reduce(0) { $0 + $1.sizeBytes }
    }

    public func delete(_ item: OfflineItem) throws {
        try delete(module: item.module, name: item.name)
    }

    public func delete(module: String, name: String) throws {
        let url = try self.url(module: module, name: name)
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        let metaURL = URL(fileURLWithPath: url.path + Self.metaSuffix)
        if fm.fileExists(atPath: metaURL.path) { try fm.removeItem(at: metaURL) }
    }

    /// Deletes all of a module's files.
    public func deleteAll(module: String) throws {
        try Self.check(module)
        let dir = root.appendingPathComponent(module, isDirectory: true)
        if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
    }

    private func modified(_ url: URL) -> Date? {
        (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    static func check(_ name: String) throws {
        let bad = name.isEmpty || name == "." || name == ".." || name.contains("/") || name.contains("\\")
            || name.hasPrefix(".") || name.hasSuffix(metaSuffix) || name.contains("\0")
        if bad { throw StoreError.badName(name) }
    }

    // MARK: Plain-language labels

    /// "Just now", "5 min old", "3 h old", "2 days old".
    public static func ageText(since date: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return "Just now" }
        if s < 3600 { return "\(Int(s / 60)) min old" }
        if s < 86400 { return "\(Int(s / 3600)) h old" }
        let d = Int(s / 86400)
        return d == 1 ? "1 day old" : "\(d) days old"
    }

    /// "820 KB", "12.4 MB", "1.2 GB".
    public static func sizeText(_ bytes: Int64) -> String {
        let b = Double(bytes)
        if b < 1000 { return "\(bytes) bytes" }
        if b < 1_000_000 { return "\(Int((b / 1000).rounded())) KB" }
        if b < 1_000_000_000 { return String(format: "%.1f MB", b / 1_000_000) }
        return String(format: "%.1f GB", b / 1_000_000_000)
    }
}
