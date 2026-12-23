import Foundation
import UIKit
import StormRadioCore

/// The graphics the NWS offices near you put out (Weather Stories): downloads the lists, says which are new, and keeps the
/// last ones for when there's no signal.
@MainActor
final class WeatherStoryCenter: ObservableObject {
    static let shared = WeatherStoryCenter()

    @Published private(set) var stories: [WeatherStory] = []
    @Published private(set) var checked: Date?
    @Published private(set) var problem: String?
    @Published private(set) var loading = false
    /// Graphics you haven't opened.
    @Published private(set) var unopened: Set<String> = []
    /// A tapped notification asks the Feed tab to show NWS offices.
    @Published var openRequested = false

    private struct Saved: Codable { var stories: [WeatherStory]; var checked: Date?; var seen: [String]; var offices: [String]; var unopened: [String] }
    private var seen: [String] = []
    /// Offices read before: what a new office already had isn't news.
    private var offices: Set<String> = []
    private var tried = Date.distantPast
    private let folder: URL
    private var file: URL { folder.appendingPathComponent("stories.json") }

    private init() {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("WeatherStories")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        stories = s.stories
        checked = s.checked
        seen = s.seen
        offices = Set(s.offices)
        unopened = Set(s.unopened)
    }

    /// While you look at the list every 2 minutes; otherwise, while monitoring, every 5 (15 on Data Saver) if you want notifications.
    func checkIfDue(model: AppModel, now: Date, looking: Bool = false) async {
        let s = model.settings.general.officeFeed
        guard s.graphics, looking || s.graphicsNotify else { return }
        if now.timeIntervalSince(tried) >= (looking ? 115 : model.savingData ? 900 : 300) { await check(model: model) }
    }

    func check(model: AppModel) async {
        let s = model.settings.general.officeFeed
        guard s.graphics, !loading else { return }
        var list = model.feedOffices.map(NWSOffices.shortID)
        if list.isEmpty {
            guard let p = model.currentReferencePoint else { return }
            list = (NWSOffices.covering(p, miles: s.radiusMiles) + s.extraOffices).filter { !s.hiddenOffices.contains($0) }
        }
        var wanted: [String] = []
        for o in list.map({ $0.uppercased() }) where !wanted.contains(o) { wanted.append(o) }
        wanted = Array(wanted.prefix(8))
        loading = true
        tried = Date()
        defer { loading = false }

        let answers = await withTaskGroup(of: (String, Result<[WeatherStory], Error>).self) { group in
            for o in wanted { group.addTask { (o, await Self.load(o)) } }
            var out: [String: Result<[WeatherStory], Error>] = [:]
            for await (o, r) in group { out[o] = r }
            return out
        }
        let now = Date()
        var all: [WeatherStory] = [], failed: [String] = [], fresh: [WeatherStory] = []
        for o in wanted {
            switch answers[o] {
            case .success(let new)?:
                all += new
                fresh += WeatherStories.fresh(new, seen: Set(seen), knownOffices: offices, at: now)
                offices.insert(o)
            default:
                // What it had stays until it ends.
                failed.append(NWSOffices.office(o)?.city ?? o)
                all += stories.filter { $0.office == o && ($0.ends ?? now) >= now }
            }
        }
        stories = all
        seen = Array((seen + all.map(\.id).filter { !seen.contains($0) }).suffix(400))
        unopened = unopened.union(fresh.map(\.id)).intersection(all.map(\.id))
        if failed.count < wanted.count { checked = now }
        problem = failed.isEmpty ? nil : "Couldn't check \(failed.joined(separator: ", "))."
        save()
        if s.graphicsNotify { for g in fresh.prefix(4) { NotificationService.shared.post(graphic: g) } }
    }

    nonisolated private static func load(_ office: String) async -> Result<[WeatherStory], Error> {
        do {
            let d = try await get(WeatherStories.url(office))
            return .success(try WeatherStories.parse(d, office: office, now: Date()))
        } catch { return .failure(error) }
    }

    nonisolated private static func get(_ url: URL) async throws -> Data {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        // A generic name: nothing about the owner goes to outside services.
        r.setValue("(storm map app)", forHTTPHeaderField: "User-Agent")
        let (d, resp) = try await URLSession.shared.data(for: r)
        guard (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 200) else { throw URLError(.badServerResponse) }
        return d
    }

    func opened(_ s: WeatherStory) {
        guard unopened.remove(s.id) != nil else { return }
        save()
    }

    // MARK: Pictures

    private func pictureFile(_ s: WeatherStory) -> URL { folder.appendingPathComponent(s.id.replacingOccurrences(of: "/", with: "_") + ".img") }

    func saved(_ s: WeatherStory) -> UIImage? { (try? Data(contentsOf: pictureFile(s))).flatMap(UIImage.init(data:)) }

    func picture(_ s: WeatherStory) async throws -> UIImage {
        if let i = saved(s) { return i }
        let d = try await Self.get(s.picture)
        guard let i = UIImage(data: d) else { throw URLError(.cannotDecodeContentData) }
        try? d.write(to: pictureFile(s), options: .atomic)
        return i
    }

    private func save() {
        let s = Saved(stories: stories, checked: checked, seen: seen, offices: Array(offices), unopened: Array(unopened))
        try? JSONEncoder().encode(s).write(to: file, options: .atomic)
        // Pictures of graphics that are gone.
        let keep = Set(stories.map { pictureFile($0).lastPathComponent } + [file.lastPathComponent])
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(f) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) }
    }
}
