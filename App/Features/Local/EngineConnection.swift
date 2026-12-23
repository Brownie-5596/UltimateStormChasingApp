import Combine
import Foundation
import HazardsCore
import LocalCore
import StormRadioCore
import ChaseKit

/// Is the PC answering? What Feed › Local's first line says. Also sends the engine your rounded position while a chase
/// is open, and your true / false answers.
@MainActor
final class EngineConnection: ObservableObject {
    static let shared = EngineConnection()

    /// When the PC last answered.
    @Published private(set) var lastAnswer: Date?
    /// When the backup topic last answered while the PC didn't.
    @Published private(set) var lastBackup: Date?
    /// When the PC last wrote something to the backup topic (its own time).
    @Published private(set) var lastWord: Date?
    /// Why the last try failed (nil = it worked, or nothing was tried yet).
    @Published private(set) var problem: String?
    /// When your rounded position was last sent (memory only).
    @Published private(set) var positionSent: Date?
    /// Your answers by report id: "true" / "false".
    @Published private(set) var votes: [String: String]

    private var unsent: [String: String]
    private var toldChasing = false
    private var sending = false
    private var speechWatch: AnyCancellable?
    private static let votesKey = "local.votes", unsentKey = "local.votes.unsent"

    private init() {
        votes = UserDefaults.standard.dictionary(forKey: Self.votesKey) as? [String: String] ?? [:]
        unsent = UserDefaults.standard.dictionary(forKey: Self.unsentKey) as? [String: String] ?? [:]
    }

    var isSetUp: Bool { RemoteFeedClient.feedsURL(ChaseServices.shared.chase.remoteFeeds.baseURL) != nil }

    private var link: EngineLink? {
        EngineLink(settings: ChaseServices.shared.chase.remoteFeeds, key: KeychainStore.get(EngineKeys.appKey))
    }

    // MARK: Status

    func record<T>(_ r: RemoteFeedResult<T>, at now: Date) {
        if !r.fromCache {
            lastAnswer = now
            problem = nil
        } else {
            if r.backup { lastBackup = now; lastWord = r.lastWord }
            problem = r.error ?? "No answer."
        }
    }

    func recordFailure(_ why: String) { problem = why }

    enum State { case notSetUp, waiting, connected, backup, unreachable }

    func state() -> State {
        guard isSetUp else { return .notSetUp }
        guard problem != nil else { return lastAnswer == nil ? .waiting : .connected }
        if let b = lastBackup, b >= (lastAnswer ?? .distantPast), Date().timeIntervalSince(b) < 15 * 60 { return .backup }
        return .unreachable
    }

    static func age(_ d: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(d)))
        return s < 90 ? "\(s) s ago" : s < 5400 ? "\(s / 60) min ago"
            : d.formatted(date: s < 12 * 3600 ? .omitted : .abbreviated, time: .shortened)
    }

    func line(now: Date) -> String {
        switch state() {
        case .notSetUp: return "PC not set up"
        case .waiting: return "PC not checked yet"
        case .connected: return "PC connected, \(Self.age(lastAnswer ?? now, now: now))"
        case .backup:
            return "PC not reachable. Backup channel: " + (lastWord.map { "last message from the PC \(Self.age($0, now: now))" } ?? "nothing from the PC yet")
        case .unreachable: return lastAnswer.map { "PC not reachable since \(Self.age($0, now: now))" } ?? "PC not reachable"
        }
    }

    // MARK: Position

    /// Every five minutes while a chase is open: your position rounded to two decimals, to your own engine only.
    /// When the chase ends the engine is told once, so it goes back to its slow pace.
    func sendPosition(model: AppModel, services: ChaseServices) async {
        guard services.chase.remoteFeeds.sharePosition, let link, let you = model.youPoint else { return }
        let chasing = ChaseLog.shared.openChase != nil
        guard chasing || toldChasing else { return }
        do {
            try await link.sendPosition(lat: you.lat, lon: you.lon, chasing: chasing)
            toldChasing = chasing
            positionSent = Date()
        } catch {}
    }

    // MARK: True / false

    /// Your answer for every report in the group that says what's shown. Tapping the same answer again takes it back.
    func vote(_ cluster: LocalCluster, _ answer: EngineLink.Verdict) {
        let same = cluster.supporting.allSatisfy { votes[$0.id] == answer.rawValue }
        for r in cluster.supporting {
            votes[r.id] = same ? nil : answer.rawValue
            // Only reports that came from the engine carry a label; it keeps the track records.
            if r.trust != nil { unsent[r.id] = same ? "" : answer.rawValue }
        }
        save()
        LocalStore.shared.applyVotes(cluster.supporting.map(\.id))
        Task { await sendVotes() }
    }

    /// Answers given without signal go out later.
    func sendVotes() async {
        guard !sending, !unsent.isEmpty, let link else { return }
        sending = true
        defer { sending = false }
        for (id, v) in unsent {
            guard (try? await link.vote(id: id, EngineLink.Verdict(rawValue: v) ?? EngineLink.Verdict.none)) != nil else { break }
            if unsent[id] == v { unsent[id] = nil }
        }
        save()
    }

    /// Forgets answers for reports that are long gone.
    func keepVotes(for ids: Set<String>) {
        let kept = votes.filter { ids.contains($0.key) }
        guard kept.count != votes.count else { return }
        votes = kept
        save()
    }

    private func save() {
        UserDefaults.standard.set(votes, forKey: Self.votesKey)
        UserDefaults.standard.set(unsent, forKey: Self.unsentKey)
    }

    // MARK: Speech

    /// If the weather service has something to say while a local report is being read, the local report stops there
    /// (it stays in Feed › Local). Uses the radio's own "skip"; the audio session isn't touched.
    func watchSpeech(_ speech: SpeechCenter) {
        guard speechWatch == nil else { return }
        speechWatch = speech.$queue
            .receive(on: DispatchQueue.main)
            .sink { [weak speech] _ in
                guard let speech, LocalSpeechPolicy.mustYield(current: speech.current, queue: speech.queue) else { return }
                speech.skip()
            }
    }
}

extension Official511 {
    /// The closures spec 08 already downloaded, and which states are complete and current.
    static func now(_ store: HazardStore = .shared, at now: Date = Date()) -> Official511 {
        var out = Official511()
        for (roads, _) in store.shown(now: now) {
            for r in roads.reports where (r.kind == .closed || r.kind == .noTravel) && r.route != nil && !r.isPlanned(now: now) {
                out.closures.append(OfficialClosure(
                    id: r.id, state: r.state.rawValue, route: r.route, routeKey: r.routeKey, title: r.title, place: r.place,
                    noTravel: r.kind == .noTravel, updated: r.updated, lines: r.lines.isEmpty ? r.marker.map { [[$0]] } ?? [] : r.lines))
            }
        }
        out.currentStates = Set(store.statuses.values.filter { $0.isTrustworthy(now: now) }.map(\.state.rawValue))
        return out
    }

    /// The state's road page, for "Open 511".
    static func website(_ state: String?) -> URL? { state.flatMap(HazardState.init(rawValue:))?.website }
}
