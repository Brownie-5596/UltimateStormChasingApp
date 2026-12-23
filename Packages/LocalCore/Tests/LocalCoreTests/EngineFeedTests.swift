import XCTest
import ChaseKit
import StormRadioCore
@testable import LocalCore

/// The app reading the engine's real output: the files in `engine/tests/fixtures/engine_output/` are written by the
/// engine itself from real public posts (`engine/tests/test_engine_output.py`).
final class EngineFeedTests: XCTestCase {
    private static func file(_ name: String) throws -> Data {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return try Data(contentsOf: url.appendingPathComponent("engine/tests/fixtures/engine_output/\(name).json"))
    }

    /// Hands out the engine's answers in order, and checks the app asks for what's new since the last one.
    private final class Engine: RemoteFeedTransport, @unchecked Sendable {
        var answers: [Data]
        var asked: [String?] = []
        init(_ a: [Data]) { answers = a }
        func fetch(feed name: String) async throws -> Data { try await fetch(feed: name, since: nil) }
        func fetch(feed name: String, since cursor: String?) async throws -> Data {
            asked.append(cursor)
            guard !answers.isEmpty else { throw RemoteFeedError.http(502) }
            return answers.removeFirst()
        }
    }

    private func store() -> OfflineStore {
        OfflineStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)"))
    }

    private let i29 = OfficialClosure(id: "ia1", state: "IA", route: "I-29", routeKey: "I29", title: "I-29: Road closed",
                                      lines: [[GeoPoint(lat: 42.10, lon: -96.17), GeoPoint(lat: 42.30, lon: -96.30)]])

    func testARoadClosureAndDamageReachTheApp() async throws {
        let engine = Engine([try Self.file("1-road-blocked"), try Self.file("2-reopened-and-damage"), try Self.file("3-another-source")])
        let client = RemoteFeedClient(transport: engine, cache: store())

        // 1. The road is blocked. The post names no town, so 511 is compared by route and state.
        var items = try await client.fetch("local-reports", as: LocalReport.self).feed.items
        var groups = LocalMerger().merge(items)
        XCTAssertEqual(groups.count, 1)
        let blocked = groups[0]
        XCTAssertEqual(blocked.road?.line, "I-29: Blocked")
        XCTAssertEqual(blocked.trustLine, "Known source")
        XCTAssertEqual(blocked.primary.link?.absoluteString, "https://bsky.app/profile/ktiv.com/post/3mjximvg6du2g")
        XCTAssertEqual(blocked.primary.postedAt, ISO8601.parse("2026-05-17T22:16:16Z"))
        XCTAssertTrue(LocalTopic.roads.matches(blocked))
        XCTAssertFalse(LocalTopic.damage.matches(blocked))
        XCTAssertFalse(LocalTopic.official.matches(blocked))
        XCTAssertEqual(Official511(closures: [i29], currentStates: ["IA"]).match(blocked), .listed(i29))
        XCTAssertEqual(Official511(closures: [], currentStates: ["IA"]).match(blocked), .notListedNearby(state: "IA"))
        XCTAssertEqual(Official511(closures: [], currentStates: ["NE"]).match(blocked), .notChecked(state: "IA"))

        // 2. Only the news comes: the road is open again, and a tornado damaged homes.
        items = try await client.fetch("local-reports", as: LocalReport.self).feed.items
        XCTAssertEqual(items.count, 3)
        groups = LocalMerger().merge(items)
        XCTAssertEqual(groups.count, 2)
        let road = try XCTUnwrap(groups.first { $0.road != nil })
        XCTAssertEqual(road.reports.count, 2)
        XCTAssertEqual(road.road?.line, "I-29: Reopened")
        XCTAssertTrue(road.primary.text.contains("reopens"))
        XCTAssertEqual(road.independentSources, 1, "one station posting twice is one source")
        XCTAssertEqual(Official511(closures: [i29], currentStates: ["IA"]).match(road), .stillListed(i29))
        XCTAssertEqual(Official511(currentStates: ["IA"]).match(road), .clear(state: "IA"))
        var damage = try XCTUnwrap(groups.first { $0.damage != nil })
        XCTAssertEqual(damage.damage?.line, "Damage: buildings")
        XCTAssertEqual(damage.place?.countyFIPS, "31093")

        // 3. A second station reports the same homes.
        items = try await client.fetch("local-reports", as: LocalReport.self).feed.items
        XCTAssertEqual(items.count, 4)
        damage = try XCTUnwrap(LocalMerger().merge(items).first { $0.damage != nil })
        XCTAssertEqual(damage.reports.count, 2)
        XCTAssertEqual(damage.trustLine, "Known source · 2 separate sources")
        XCTAssertEqual(damage.firstSource, "10/11 News")
        XCTAssertEqual(engine.asked, [nil, "abc123-1", "abc123-2"])

        // 4. The PC goes away: everything stays, marked as a saved copy.
        let r = try await client.fetch("local-reports", as: LocalReport.self)
        XCTAssertTrue(r.fromCache)
        XCTAssertEqual(r.feed.items.count, 4)

        // On the map: a road pin and a damage pin with their labels.
        let geo = try JSONDecoder.chaseKit.decode(JSONValue.self, from: LocalMapLayer.builder(LocalMerger().merge(items)).data)
        let text = String(decoding: try JSONEncoder.chaseKit.encode(geo), as: UTF8.self)
        XCTAssertTrue(text.contains("I-29: Reopened") && text.contains("Damage: buildings") && text.contains("Known source"))
    }

    /// The same news through the backup topic, as the engine packed it for ntfy.
    func testTheBackupTopicCarriesTheSameItems() throws {
        let lines = try JSONDecoder().decode([[String: String]].self, from: Self.file("2-backup-topic"))
        let direct = try RemoteFeedClient.decode(Self.file("2-reopened-and-damage"), as: LocalReport.self).items
        var ids: [String] = []
        for l in lines {
            let feed = try RemoteFeedClient.decode(Data(XCTUnwrap(l["message"]).utf8), as: LocalReport.self)
            XCTAssertLessThan(l["message"]!.utf8.count, 4096)
            ids += feed.items.map(\.id)
        }
        XCTAssertTrue(Set(direct.map(\.id)).isSubset(of: Set(ids)))
    }

    func testOldPostsStepBack() throws {
        let json = #"""
        {"id":"o","source":"A post on X","sourceKind":"x","postedAt":"2026-12-23T18:00:00Z","text":"Trees down everywhere, people trapped",
         "trust":"unconfirmed","old":true,"oldWhy":"The same photo was posted in May 2022","origin":{"source":"Omaha Scanner","trust":"known","postedAt":"2022-05-12T22:00:00Z"},
         "damage":{"kinds":["trees"]},"trackRecord":{"checked":12,"right":9},"stayClear":true,"somethingNew":[1]}
        """#
        let r = try JSONDecoder.chaseKit.decode(LocalReport.self, from: Data(json.utf8))
        XCTAssertTrue(r.isOld)
        XCTAssertEqual(r.saidBy, "Omaha Scanner")
        XCTAssertEqual(r.trackRecord?.line, "9 of 12 checked reports were right")
        let again = try JSONDecoder.chaseKit.decode(LocalReport.self, from: JSONEncoder.chaseKit.encode(r))
        XCTAssertEqual(again, r)
        let old = LocalMerger().merge([r])[0]
        let fresh = LocalMerger().merge([LocalReport(id: "n", source: "KTIV", sourceKind: .rss, postedAt: r.postedAt, text: "Snow tonight")])[0]
        XCTAssertEqual(LocalRanking.sorted([old, fresh], now: r.postedAt).map(\.id), ["n", "o"])
        let speech = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, maxMiles: 0))
        XCTAssertFalse(speech.shouldSpeak(old, alreadySpoken: [], you: nil, now: r.postedAt))
    }

    func testLabels() {
        func r(_ id: String, _ s: String, _ t: LocalTrust?, _ kind: LocalSourceKind = .x, n: Int? = nil) -> LocalReport {
            var x = LocalReport(id: id, source: s, sourceKind: kind, postedAt: Date(timeIntervalSince1970: 1_798_000_000), text: "Trees down on Blondo")
            x.trust = t
            x.independentSources = n
            return x
        }
        func c(_ rs: [LocalReport]) -> LocalCluster { LocalCluster(id: "c", reports: rs, urgency: UrgencyResult(level: .normal, matched: [])) }
        XCTAssertEqual(c([r("1", "a", nil)]).trustLine, "Not confirmed")
        XCTAssertEqual(c([r("1", "a", nil), r("2", "b", nil)]).trustLine, "2 separate sources, none official")
        XCTAssertEqual(c([r("1", "a", nil, n: 1), r("2", "b", nil, n: 1)]).independentSources, 1, "the engine knows b copied a")
        XCTAssertEqual(c([r("1", "NWS Omaha", nil, .nwsLSR)]).trustLine, "Official")
        XCTAssertEqual(c([r("1", "a", nil), r("2", "Douglas County Sheriff", .official)]).primary.id, "2")
    }

    func test511Rules() {
        func road(_ key: String?, _ p: LocalPlace?, _ status: LocalRoad.Status = .closed) -> LocalCluster {
            var x = LocalReport(id: "1", source: "a", sourceKind: .x, postedAt: Date(), text: "closed", place: p)
            x.road = LocalRoad(status: status, route: key, routeKey: key)
            return LocalCluster(id: "1", reports: [x], urgency: UrgencyResult(level: .normal, matched: []))
        }
        let near = LocalPlace(state: "ND", lat: 47.93, lon: -97.05, precision: .town)
        let far = LocalPlace(state: "ND", lat: 46.88, lon: -96.79, precision: .town)
        let us2 = OfficialClosure(id: "1", state: "ND", route: "US 2", routeKey: "US2", title: "US 2: Closed",
                                  lines: [[GeoPoint(lat: 47.93, lon: -98.0), GeoPoint(lat: 47.93, lon: -97.1)]])
        let now = Official511(closures: [us2], currentStates: ["ND"])
        XCTAssertEqual(now.match(road("US2", near)), .listed(us2))
        XCTAssertEqual(now.match(road("HWY2", near)), .listed(us2))
        XCTAssertEqual(now.match(road("US2", far)), .notListed(state: "ND"))
        XCTAssertEqual(now.match(road("ND2", near)), .notListed(state: "ND"))
        XCTAssertEqual(now.match(road("CR2", near)), .notCovered(state: "ND"))
        XCTAssertEqual(now.match(road(nil, near)), .notCovered(state: "ND"))
        XCTAssertEqual(now.match(road("US2", nil)), .notChecked(state: nil))
        // An old 511 copy still links a closure it has, but never backs "not in 511".
        let old = Official511(closures: [us2])
        XCTAssertEqual(old.match(road("US2", near)), .listed(us2))
        XCTAssertEqual(old.match(road("US81", near)), .notChecked(state: "ND"))
    }

    /// Local reports never make a warning wait.
    func testSpeechYieldsToTheWeatherService() {
        func a(_ c: AnnouncementCategory, kind: String? = nil) -> Announcement {
            Announcement(date: Date(), category: c, title: "t", spokenText: "s", kind: kind)
        }
        let local = a(.localReport), queuedLocal = a(.report, kind: LocalSpeechPolicy.speechKind)
        XCTAssertTrue(LocalSpeechPolicy.mustYield(current: local, queue: [a(.warning)]))
        XCTAssertTrue(LocalSpeechPolicy.mustYield(current: queuedLocal, queue: [local, a(.update)]))
        XCTAssertFalse(LocalSpeechPolicy.mustYield(current: local, queue: [a(.driving)]))
        XCTAssertFalse(LocalSpeechPolicy.mustYield(current: a(.warning), queue: [a(.warning)]))
        XCTAssertTrue(LocalSpeechPolicy.mustWait(current: a(.warning), queue: []))
        XCTAssertTrue(LocalSpeechPolicy.mustWait(current: nil, queue: [a(.watch)]))
        XCTAssertFalse(LocalSpeechPolicy.mustWait(current: nil, queue: [a(.report)]))
    }

    /// Against a running engine: set ENGINE_URL (…/feeds) and ENGINE_KEY (see engine/tests/test_app_end_to_end.py).
    func testLiveEngine() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["ENGINE_URL"], let key = env["ENGINE_KEY"] else { throw XCTSkip("no engine running") }
        let s = RemoteFeedSettings(baseURL: url)
        let cache = store()
        let client = RemoteFeedClient(settings: s, cache: cache, key: key)
        let first = try await client.fetch("local-reports", as: LocalReport.self)
        XCTAssertFalse(first.fromCache)
        XCTAssertFalse(first.feed.items.isEmpty)
        let link = try XCTUnwrap(EngineLink(settings: s, key: key))
        try await link.sendPosition(lat: 41.257812, lon: -96.012345, chasing: true)
        try await link.vote(id: first.feed.items[0].id, .right)
        let again = try await client.fetch("local-reports", as: LocalReport.self)
        XCTAssertFalse(again.fromCache)
        XCTAssertEqual(again.feed.items.count, first.feed.items.count)
        XCTAssertEqual(again.feed.items.first { $0.id == first.feed.items[0].id }?.verdict, "true")
        // A stranger without the key gets nothing.
        do {
            _ = try await RemoteFeedClient(settings: s, cache: nil, key: "wrong").fetch("local-reports", as: LocalReport.self)
            XCTFail("should be refused")
        } catch { XCTAssertEqual(error as? RemoteFeedError, .http(401)) }
    }

    func testRoughPlaceIsNeverSpokenAsADistance() {
        func say(_ precision: LocalPlacePrecision) -> String {
            let r = LocalReport(id: "r", source: "KETV", sourceKind: .x, postedAt: Date(), text: "Interstate closed",
                                place: LocalPlace(name: "near Douglas County, NE", state: "NE", lat: 41.29, lon: -96.15, precision: precision))
            return LocalSpeechPolicy(settings: LocalSpeechSettings()).spokenText(LocalMerger().merge([r])[0], you: GeoPoint(lat: 41.0, lon: -96.0))
        }
        XCTAssertTrue(say(.area).contains("exact place not given"))
        XCTAssertFalse(say(.area).contains("mile"))
        XCTAssertFalse(say(.town).contains("near near"))
        XCTAssertTrue(say(.town).contains("mile"))
    }
}
