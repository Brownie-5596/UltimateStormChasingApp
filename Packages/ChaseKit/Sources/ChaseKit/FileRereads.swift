import Foundation

/// Rereads the downloaded files after something changed: one module at a time for the whole app, and only once the
/// downloads are finished. Several readings at once took over a gigabyte, enough for iOS to close the app, and an
/// older one could finish last and put the old files back.
@MainActor
public final class FileRereads {
    public static let shared = FileRereads()

    /// Is a map file still downloading?
    public var downloading: @MainActor () -> Bool = { false }
    /// On a slow connection downloads can go on for hours: finished files are read after this long anyway.
    private let longestWait: TimeInterval, look: TimeInterval
    private var waiting: [(id: String, since: Date, read: @MainActor () async -> Void)] = []
    private var running = false

    public init(longestWait: TimeInterval = 180, look: TimeInterval = 0.5) { self.longestWait = longestWait; self.look = look }

    /// Reads soon. Asked again before it started, it's read once; asked while it's reading, once more after that. `read`
    /// must look up its files itself, so the last reading always has the newest ones.
    public func request(_ id: String, _ read: @escaping @MainActor () async -> Void) {
        if let i = waiting.firstIndex(where: { $0.id == id }) { waiting[i].read = read } else { waiting.append((id, Date(), read)) }
        guard !running else { return }
        running = true
        Task { await run() }
    }

    private func run() async {
        while let next = waiting.first {
            if downloading(), Date().timeIntervalSince(next.since) < longestWait {
                try? await Task.sleep(nanoseconds: UInt64(look * 1e9))
                continue
            }
            waiting.removeFirst()
            await next.read()
        }
        running = false
    }
}
