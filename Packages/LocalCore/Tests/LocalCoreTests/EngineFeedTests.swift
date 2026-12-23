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
        XCTAssertEqual(road.closureLine, "I-29: Blocked", "the station's own second post doesn't clear it")
        XCTAssertTrue(road.reopenReport?.text.contains("has reopened") == true)
        XCTAssertEqual(road.independentSources, 1, "one station posting twice is one source")
        XCTAssertEqual(Official511(closures: [i29], currentStates: ["IA"]).match(road), .listed(i29))
        XCTAssertTrue(road.reopenLine(.listed(i29))?.hasSuffix("). IA 511 still lists it closed") == true)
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
        XCTAssertTrue(text.contains("A post says I-29 reopened (KTIV News 4") && text.contains("I-29: Blocked") && text.contains("Damage: buildings") && text.contains("Known source"))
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
        XCTAssertEqual(r.trustLevel, .unconfirmed, "what it quotes lends no trust")
        XCTAssertEqual(old_(r).firstSource, "A post on X")
        XCTAssertEqual(r.trackRecord?.line, "9 of 12 checked reports were right")
        let again = try JSONDecoder.chaseKit.decode(LocalReport.self, from: JSONEncoder.chaseKit.encode(r))
        XCTAssertEqual(again, r)
        let old = LocalMerger().merge([r])[0]
        let fresh = LocalMerger().merge([LocalReport(id: "n", source: "KTIV", sourceKind: .rss, postedAt: r.postedAt, text: "Snow tonight")])[0]
        XCTAssertEqual(LocalRanking.sorted([old, fresh], now: r.postedAt).map(\.id), ["n", "o"])
        let speech = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, maxMiles: 0))
        XCTAssertFalse(speech.shouldSpeak(old, alreadySpoken: [], you: nil, now: r.postedAt))
    }

    private func old_(_ r: LocalReport) -> LocalCluster { LocalMerger().merge([r])[0] }

    // MARK: What the reviewer of PR 61 found

    private static let t0 = Date(timeIntervalSince1970: 1_798_000_000)

    private func road(_ id: String, _ source: String, _ trust: LocalTrust, _ status: LocalRoad.Status, min: Double, text: String? = nil) -> LocalReport {
        var r = LocalReport(id: id, source: source, sourceKind: .x, postedAt: Self.t0.addingTimeInterval(min * 60),
                            text: text ?? (status == .reopened ? "I-29 is open again" : "I-29 closed"),
                            place: LocalPlace(state: "ND", lat: 46.88, lon: -96.79, precision: .town), clusterId: "c")
        r.trust = trust
        r.independentSources = 1
        r.road = LocalRoad(status: status, route: "I-29", routeKey: "I29", from: "Fargo", to: "Grand Forks")
        return r
    }

    private func group(_ rs: [LocalReport]) -> LocalCluster { LocalMerger().merge(rs)[0] }

    private func at(_ min: Double) -> Date { Self.t0.addingTimeInterval(min * 60) }

    /// S1: a post never clears a closure and never makes a road open, whoever wrote it, and 511 doesn't either.
    func testAPostNeverClearsAClosure() {
        let dot = road("1", "North Dakota DOT", .official, .closed, min: 0)
        let i29 = OfficialClosure(id: "n", state: "ND", route: "I-29", routeKey: "I29", title: "I-29: Closed", lines: [[GeoPoint(lat: 46.88, lon: -96.79)]])
        let listing = Official511(closures: [i29], currentStates: ["ND"]), gone = Official511(currentStates: ["ND"])
        for (source, trust, who) in [("A post on X", LocalTrust.unconfirmed, "A post on X, not confirmed"), ("KVRR", .known, "KVRR"),
                                     ("North Dakota DOT", .official, "North Dakota DOT")] {
            let c = group([dot, road("2", source, trust, .reopened, min: 48)])
            XCTAssertEqual(c.closureLine, "I-29: Closed, Fargo to Grand Forks")
            XCTAssertEqual(c.primary.id, "1")
            XCTAssertEqual(c.trustLine, "Official")
            XCTAssertEqual(c.shownAt, at(0), "the reopening doesn't make the closure look new")
            XCTAssertEqual(LocalMapLayer.icon(c), "nosign")
            XCTAssertEqual(c.reopenLine(nil, now: at(60)), "A post says I-29 reopened (\(who), 12 min ago). Check 511")
            XCTAssertEqual(c.reopenLine(listing.match(c), now: at(60)),
                           "A post says I-29 reopened (\(who), 12 min ago). ND 511 still lists it closed")
            // 511 dropping it changes nothing, and "not in 511" isn't said next to a reopening.
            XCTAssertNil(gone.match(c))
            XCTAssertTrue(c.reopenLine(gone.match(c), now: at(60))!.hasSuffix("Check 511"))
            XCTAssertEqual(Official511().match(c), .notChecked(state: "ND"))
        }
        XCTAssertEqual(gone.match(group([dot])), .notListed(state: "ND"))
        // Closed again after that: the older reopening isn't mentioned.
        XCTAssertNil(group([dot, road("2", "KVRR", .known, .reopened, min: 10), road("3", "a", .unconfirmed, .closed, min: 20)]).reopenLine(nil))
        // On its own: said, never shown as open.
        let c = group([road("2", "North Dakota DOT", .official, .reopened, min: 48)])
        XCTAssertNil(c.closureLine)
        XCTAssertEqual(c.reopenLine(gone.match(c), now: at(60)), "A post says I-29 reopened (North Dakota DOT, 12 min ago). Check 511")
        XCTAssertEqual(LocalMapLayer.icon(c), "exclamationmark.circle")
        XCTAssertFalse(LocalMapLayer.allIcons.contains("road.lanes"))
    }

    private func post(_ id: String, _ text: String, _ key: String?, _ status: LocalRoad.Status = .closed, trust: LocalTrust = .official, min: Double) -> LocalReport {
        var r = LocalReport(id: id, source: "s" + id, sourceKind: .x, postedAt: at(min), text: text,
                            place: LocalPlace(name: "Fargo, ND", countyFIPS: "38017", state: "ND", lat: 46.88, lon: -96.79, precision: .town))
        r.trust = trust
        r.road = LocalRoad(status: status, route: key, routeKey: key)
        return r
    }

    /// Second review, S1: the words are nearly the same, the roads aren't.
    func testTwoRoadsAreNeverOneItem() {
        let a = post("1", "I-29 closed at Fargo due to blizzard conditions", "I29", min: 0)
        let b = post("2", "I-94 closed at Fargo due to blizzard conditions", "I94", min: 10)
        let open94 = post("3", "I-94 reopened at Fargo after blizzard conditions", "I94", .reopened, trust: .unconfirmed, min: 25)
        let unnamed = post("4", "Road closed at Fargo due to blizzard conditions", nil, min: 26)
        let crash = LocalReport(id: "0", source: "s0", sourceKind: .x, postedAt: at(-1), text: "Fargo blizzard conditions", place: a.place)
        for i29 in [Official511(currentStates: ["ND"]), Official511(closures: [OfficialClosure(id: "o", state: "ND", route: "I-29", routeKey: "I29", title: "I-29: Closed",
                                                                                           lines: [[GeoPoint(lat: 46.9, lon: -96.8)]])], currentStates: ["ND"])] {
            for list in [[a, b, open94, unnamed], [crash, a, b, open94, unnamed]] {
                let out = LocalMerger().merge(list)
                XCTAssertEqual(Set(out.compactMap(\.closureLine)), ["I29: Closed", "I94: Closed", "Road: Closed"])
                let c29 = out.first { $0.road?.routeKey == "I29" }!
                XCTAssertNil(c29.reopenLine(i29.match(c29)))
            }
            let two = LocalMerger().merge([a, open94])
            XCTAssertEqual(two.count, 2)
            XCTAssertEqual(two.compactMap(\.closureLine), ["I29: Closed"])
        }
        // The same link or the same engine group doesn't join them either.
        var c = a, d = b
        c.clusterId = "g"; d.clusterId = "g"; c.url = "https://a.b/live"; d.url = c.url
        XCTAssertEqual(LocalMerger().merge([c, d]).count, 2)
        // Even a group that somehow holds both only takes the reopening of its own road.
        XCTAssertNil(LocalCluster(id: "1", reports: [a, open94], urgency: UrgencyResult(level: .low, matched: [])).reopenLine(nil))
    }

    /// The engine's test_which_road_posts_may_join has the same list.
    func testWhichRoadPostsMayJoin() {
        func r(_ text: String, _ s: LocalRoad.Status = .closed, _ key: String? = "I29", also: [String]? = nil, from: String? = nil, to: String? = nil) -> LocalReport {
            var p = post("1", text, key, s, min: 0)
            p.road = LocalRoad(status: s, route: key, routeKey: key, alsoRoutes: also, from: from, to: to)
            return p
        }
        let a = r("I-29 closed")
        for (o, ok) in [(r("y"), true), (r("y", .closed, "I94"), false), (r("y", .closed, nil), false), (r("y", .reopened, "I94"), false),
                        (r("y", .reopened, nil), false), (r("y", .reopened), true), (r("y", .noTravel), false), (r("y", .blocked), true),
                        (r("y", also: ["I-94"]), false),
                        (LocalReport(id: "n", source: "s", sourceKind: .x, postedAt: at(0), text: "crash at Fargo"), true)] {
            XCTAssertEqual(a.mayJoin(o), ok, "\(String(describing: o.road))")
            XCTAssertEqual(o.mayJoin(a), ok)
        }
        XCTAssertTrue(r("Main Ave closed. https://a.b/c", .closed, nil).mayJoin(r("Main Ave: CLOSED", .closed, nil)))
        XCTAssertFalse(r("Main Ave closed", .closed, nil).mayJoin(r("13th Ave closed", .closed, nil)))
        XCTAssertFalse(r("a", .closed, "US2").mayJoin(r("b", .closed, "HWY2")), "not sure it's the same road: two items")
        let south = r("a", from: "Fargo", to: "Hillsboro")
        XCTAssertTrue(south.mayJoin(r("b", from: "Hillsboro", to: "fargo")))
        XCTAssertFalse(south.mayJoin(r("b", from: "Hillsboro", to: "Grand Forks")))
    }

    /// Second review, M1: 511 lists a closure there without a road's name. That isn't "not in 511".
    func testAnUnnamed511ClosureIsNotMissing() {
        let near = OfficialClosure(id: "o", state: "ND", title: "Road closed", lines: [[GeoPoint(lat: 46.9, lon: -96.8)]])
        let far = OfficialClosure(id: "f", state: "ND", title: "Road closed", lines: [[GeoPoint(lat: 48.9, lon: -103)]])
        let nowhere = OfficialClosure(id: "n", state: "ND", title: "Road closed")
        let c = group([post("1", "I-29 closed at Fargo", "I29", min: 0)])
        XCTAssertEqual(Official511(closures: [near], currentStates: ["ND"]).match(c), .listedUnnamed(near))
        XCTAssertEqual(Official511(closures: [nowhere], currentStates: ["ND"]).match(c), .listedUnnamed(nowhere))
        XCTAssertEqual(Official511(closures: [far], currentStates: ["ND"]).match(c), .notListed(state: "ND"))
        XCTAssertEqual(c.closureLine, "I29: Closed")
    }

    /// Second review, M2: closed again, but that post has no readable time.
    func testAnUndatedClosureStillCounts() {
        var again = post("3", "I-29 closed again at Fargo due to blizzard conditions", "I29", min: 28)
        again.timeUnknown = true
        let open = post("2", "I-29 reopened at Fargo after blizzard conditions", "I29", .reopened, min: 20)
        for list in [[open, again], [post("1", "I-29 closed at Fargo due to blizzard conditions", "I29", min: 0), open, again]] {
            let out = LocalMerger().merge(list)
            XCTAssertEqual(out.count, 1)
            XCTAssertTrue(out[0].closureLine!.hasPrefix("I29: Closed"))
            XCTAssertEqual(LocalMapLayer.icon(out[0]), "nosign")
        }
    }

    /// A post across the state line doesn't change which 511 the closure is compared with.
    func testTheClosureKeepsItsOwnPlace() {
        var moorhead = road("2", "KVRR", .known, .reopened, min: 5)
        moorhead.place = LocalPlace(state: "MN", lat: 46.87, lon: -96.77, precision: .exact)
        let c = group([road("1", "North Dakota DOT", .official, .closed, min: 0), moorhead])
        XCTAssertEqual(c.place?.state, "ND")
        XCTAssertEqual(c.point?.lat, 46.88)
    }

    /// Never read out on its own, and it doesn't get an old closure read out either.
    func testAReopeningIsNeverSpoken() {
        let policy = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, minUrgency: .low, maxMiles: 0))
        let open = road("2", "North Dakota DOT", .official, .reopened, min: 48, text: "People trapped earlier, I-29 is open again")
        XCTAssertFalse(policy.shouldSpeak(group([open]), alreadySpoken: [], you: nil, now: at(49)))
        let dot = road("1", "North Dakota DOT", .official, .closed, min: 0)
        XCTAssertTrue(policy.shouldSpeak(group([dot]), alreadySpoken: [], you: nil, now: at(5)))
        XCTAssertFalse(policy.shouldSpeak(group([dot, open]), alreadySpoken: [], you: nil, now: at(49)), "the closure is 49 minutes old")
        XCTAssertFalse(policy.spokenText(group([dot, open]), you: nil).contains("open"))
        // Read aloud, when you tap it.
        XCTAssertEqual(policy.spokenText(group([open]), you: nil, now: at(60)), "A post says I-29 reopened (North Dakota DOT, 12 min ago). Check 5 1 1.")
    }

    /// Hazards' stuck-vehicle pins only take reports from now.
    func testRecentOnly() {
        var old = road("o", "a", .known, .closed, min: 0), undated = road("u", "a", .known, .closed, min: 0)
        old.old = true
        undated.timeUnknown = true
        XCTAssertEqual(LocalReport.recentOnly([old, undated, road("n", "a", .known, .closed, min: 0)]).map(\.id), ["n"])
    }

    /// S2: quoting or naming an agency lends nothing, not even from an older engine that still sends a label with it.
    func testMentionsLendNoTrust() throws {
        let json = #"""
        {"id":"v","source":"A post on X","sourceKind":"x","postedAt":"2026-12-23T18:00:00Z","text":"I-29 is open again via @x","trust":"unconfirmed",
         "origin":{"kind":"mentions","source":"North Dakota DOT","trust":"official"},"road":{"status":"reopened","route":"I-29","routeKey":"I29"}}
        """#
        let r = try JSONDecoder.chaseKit.decode(LocalReport.self, from: Data(json.utf8))
        let c = group([r])
        XCTAssertEqual(c.trustLine, "Not confirmed")
        XCTAssertFalse(LocalTopic.official.matches(c))
        XCTAssertEqual(c.firstSource, "A post on X")
        XCTAssertEqual(r.origin?.line, "Mentions North Dakota DOT")
        XCTAssertTrue(LocalSpeechPolicy(settings: LocalSpeechSettings()).spokenText(c, you: nil).contains("not confirmed"))
    }

    /// S3: no readable time is never new, never first, never spoken.
    func testTimeUnknown() throws {
        let json = #"{"id":"u","source":"Cass County Sheriff","sourceKind":"facebook","postedAt":"2026-12-23T18:00:00Z","timeUnknown":true,"trust":"official","text":"People trapped, I-94 closed at Casselton","road":{"status":"closed","route":"I-94","routeKey":"I94"}}"#
        var r = try JSONDecoder.chaseKit.decode(LocalReport.self, from: Data(json.utf8))
        r.urgency = 3
        let c = group([r])
        XCTAssertTrue(c.isTimeUnknown)
        XCTAssertEqual(c.closureLine, "I-94: Closed (time unknown)")
        let policy = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, minUrgency: .low, maxMiles: 0))
        XCTAssertFalse(policy.shouldSpeak(c, alreadySpoken: [], you: nil, now: r.postedAt))
        XCTAssertTrue(policy.spokenText(c, you: nil).contains("time unknown"))
        var dated = r
        dated.timeUnknown = nil
        XCTAssertTrue(policy.shouldSpeak(group([dated]), alreadySpoken: [], you: nil, now: r.postedAt))
        let calm = group([LocalReport(id: "n", source: "KTIV", sourceKind: .rss, postedAt: r.postedAt.addingTimeInterval(1), text: "Snow tonight")])
        XCTAssertEqual(LocalRanking.sorted([c, calm], now: r.postedAt).map(\.id), ["n", "u"])
        // An undated reopening never replaces a dated closure.
        var undated = road("2", "North Dakota DOT", .official, .reopened, min: 60)
        undated.timeUnknown = true
        XCTAssertEqual(group([road("1", "North Dakota DOT", .official, .closed, min: 0), undated]).road?.status, .closed)
        // Missing altogether, or an RSS item without a date.
        let none = try JSONDecoder.chaseKit.decode(LocalReport.self, from: Data(#"{"id":"m","text":"x"}"#.utf8))
        XCTAssertTrue(none.isTimeUnknown)
        let rss = LocalSources.reports(fromRSS: LocalSources.parseRSS(Data("<rss><channel><item><title>Highway 5 closed</title></item></channel></rss>".utf8)), sourceName: "s")
        XCTAssertEqual(rss.map(\.isTimeUnknown), [true])
    }

    /// S4: half reopened is still closed.
    func testPartlyReopened() {
        var r = road("1", "North Dakota DOT", .official, .closed, min: 0)
        r.road = LocalRoad(status: .closed, route: "I-80", routeKey: "I80", from: "Grand Island", to: "North Platte", partly: true)
        XCTAssertEqual(group([r]).closureLine, "I-80: Closed (a post says part of it reopened), Grand Island to North Platte")
    }

    /// M1: the same road closed further along isn't "not in 511".
    func testClosedOnAnotherStretch() {
        let post = road("1", "KFYR", .known, .closed, min: 0)
        let north = OfficialClosure(id: "n", state: "ND", route: "I-29", routeKey: "I29", title: "I-29: Closed",
                                    lines: [[GeoPoint(lat: 47.9, lon: -97.1), GeoPoint(lat: 48.9, lon: -97.2)]])
        let m = Official511(closures: [north], currentStates: ["ND"]).match(group([post]))
        XCTAssertEqual(m, .listedElsewhere(north))
        XCTAssertEqual(m?.text, "ND 511 lists I-29 closed, maybe another stretch: I-29: Closed")
    }

    /// M7: blowing snow and close lightning don't wait for a local report either.
    func testBlowingSnowAndLightningGoFirst() {
        for k in [AnnouncementCategory.blowingSnow, .lightning, .warning] {
            let a = Announcement(date: Date(), category: k, title: "x", spokenText: "x", notify: false)
            let local = Announcement(date: Date(), category: .localReport, title: "x", spokenText: "x", notify: false)
            XCTAssertTrue(LocalSpeechPolicy.mustWait(current: nil, queue: [a]))
            XCTAssertTrue(LocalSpeechPolicy.mustYield(current: local, queue: [a]))
        }
    }

    /// M6: only web links open.
    func testOnlyWebLinks() {
        XCTAssertNil(LocalOrigin(url: "javascript:alert(1)").link)
        XCTAssertNotNil(LocalOrigin(url: "https://x.com/a").link)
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
        XCTAssertEqual(now.match(road("US2", far)), .listedElsewhere(us2))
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
        // The core check gives way to everything, local reports too. Other storm messages still go first.
        let core = a(.stormTrack, kind: Announcement.coreCheckKind)
        XCTAssertFalse(LocalSpeechPolicy.mustYield(current: queuedLocal, queue: [core]))
        XCTAssertFalse(LocalSpeechPolicy.mustWait(current: core, queue: [core]))
        XCTAssertTrue(LocalSpeechPolicy.mustYield(current: queuedLocal, queue: [core, a(.warning)]))
        XCTAssertTrue(LocalSpeechPolicy.mustWait(current: core, queue: [a(.stormTrack)]))
        XCTAssertTrue(LocalSpeechPolicy.mustYield(current: queuedLocal, queue: [a(.stormTrack)]))
    }

    // MARK: Third review: a live closure never vanishes

    private struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return s ^ (s >> 29)
        }
    }

    /// Every closure in `reports` younger than 12 hours that you didn't call false must be shown as closed: in the list, on the
    /// map, in glance mode, and above any item that only says its road reopened.
    private func check(_ reports: [LocalReport], closures: Set<String>, now: Date, _ note: String) {
        let settings = LocalSettings()
        let live = LocalReport.current(Dictionary(uniqueKeysWithValues: reports.map { ($0.id, $0) }), since: now.addingTimeInterval(-24 * 3600))
        let merged = settings.merger.merge(Array(live.values))
        XCTAssertEqual(Set(merged.flatMap { $0.reports.map(\.id) }), Set(live.keys), note)
        for newest in [true, false] {
            let shown = LocalRanking.sorted(settings.filter.apply(merged, context: LocalFilterContext(now: now)), now: now, newestFirst: newest)
            let top = Set(LocalRanking.top(shown, 6).map(\.id))
            let pins = String(decoding: LocalMapLayer.builder(shown, now: now).data, as: UTF8.self)
            for r in reports where closures.contains(r.id) && r.verdict != "false" && now.timeIntervalSince(r.postedAt) < 12 * 3600 {
                guard let c = shown.first(where: { $0.reports.contains { $0.id == r.id } }) else { XCTFail("\(note): \(r.id) \(r.text) is gone"); continue }
                XCTAssertTrue(c.isLiveClosure && c.closureLine != nil && c.closureLine?.contains("reopened,") != true, "\(note): \(r.text) → \(c.closureLine ?? "-")")
                XCTAssertEqual(LocalMapLayer.icon(c), "nosign", note)
                XCTAssertEqual(c.road?.routeKey, r.road?.routeKey, note)
                XCTAssertTrue(top.contains(c.id), note)
                if c.point != nil { XCTAssertTrue(pins.contains(c.id), note) }
            }
            for (n, o) in shown.enumerated() where o.isOnlyReopening {
                XCTAssertFalse(shown[n...].contains { $0.isLiveClosure && $0.road?.routeKey == o.road?.routeKey }, note)
            }
        }
    }

    /// The engine's own output of random runs (test_closures_never_vanish.py), arriving in any order, with your answers.
    func testClosuresNeverVanish() throws {
        struct Run: Decodable { var now: Date; var items: [LocalReport]; var closures: [String]; var `false`: [String] }
        for (n, run) in try JSONDecoder.chaseKit.decode([Run].self, from: Self.file("closures")).enumerated() {
            XCTAssertGreaterThan(run.closures.count, 5)
            for seed in 0..<10 {
                var dice = Dice(s: UInt64(n * 100 + seed))
                let items = run.items.shuffled(using: &dice).map { r -> LocalReport in
                    var r = r
                    r.verdict = run.false.contains(r.id) || Int.random(in: 0..<8, using: &dice) == 0 ? "false" : r.verdict == "false" ? nil : r.verdict
                    return r
                }
                // What arrived so far, then everything.
                for k in [items.count / 3, items.count * 2 / 3, items.count] {
                    check(Array(items.prefix(k)), closures: Set(run.closures), now: run.now, "run \(n).\(seed).\(k)")
                }
            }
        }
    }

    /// The same with made-up reports, so odd mixes come up that the engine wouldn't send.
    func testClosuresNeverVanishInRandomMixes() {
        let keys: [String?] = ["I29", "I94", "US2", "HWY2", nil]
        let texts = ["%@ closed at Fargo, blizzard conditions", "%@ is open again at Fargo after the blizzard", "Blizzard conditions at Fargo", "Trees down at Fargo", "People trapped at Fargo"]
        for seed in 0..<400 {
            var d = Dice(s: UInt64(seed) &* 7919)
            var closures = Set<String>()
            let list = (0..<Int.random(in: 2...40, using: &d)).map { n -> LocalReport in
                let kind = Int.random(in: 0..<texts.count, using: &d), key = keys.randomElement(using: &d)!
                var r = post("p\(n)", texts[kind].replacingOccurrences(of: "%@", with: key ?? "Road"), key, kind == 1 ? .reopened : [.closed, .noTravel, .blocked].randomElement(using: &d)!,
                             trust: [.official, .known, .unconfirmed].randomElement(using: &d)!, min: -Double.random(in: 0...1000, using: &d))
                if kind > 1 { r.road = nil }
                if kind == 0 { closures.insert(r.id) }
                if Bool.random(using: &d) { r.clusterId = "c\(Int.random(in: 0..<5, using: &d))" }
                if Int.random(in: 0..<5, using: &d) == 0 { r.verdict = ["true", "false", "backed"].randomElement(using: &d)! }
                if Int.random(in: 0..<6, using: &d) == 0 { r.timeUnknown = true }
                if Int.random(in: 0..<4, using: &d) == 0 { r.url = "https://a.b/live" }
                if kind != 0, Int.random(in: 0..<5, using: &d) == 0 { r.old = true }
                if Int.random(in: 0..<6, using: &d) == 0 { r.place = nil }
                return r
            }
            check(list, closures: closures, now: at(0), "mix \(seed)")
        }
    }

    /// Your "false" on someone's post, then the DOT closes the road: shown, on the map, and read.
    func testFalseIsOnlyAboutThatPost() {
        var guy = post("1", "I-29 closed at Fargo due to blizzard conditions", "I29", trust: .unconfirmed, min: 0)
        guy.verdict = "false"
        let policy = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, minUrgency: .low, maxMiles: 0))
        XCTAssertEqual(group([guy]).verdict, "false")
        XCTAssertFalse(policy.shouldSpeak(group([guy]), alreadySpoken: [], you: nil, now: at(1)))
        let c = group([guy, post("2", "I-29 is closed at Fargo due to blizzard conditions", "I29", min: 10)])
        XCTAssertEqual(c.reports.count, 2)
        XCTAssertNil(c.verdict)
        XCTAssertEqual(c.primary.id, "2")
        XCTAssertTrue(String(decoding: LocalMapLayer.builder([c]).data, as: UTF8.self).contains("I29: Closed"))
        XCTAssertTrue(policy.shouldSpeak(c, alreadySpoken: ["1"], you: nil, now: at(11)), "the group was handled, this closure wasn't")
        XCTAssertFalse(policy.shouldSpeak(c, alreadySpoken: [c.speechKey], you: nil, now: at(11)))
    }

    // MARK: Fourth review: people in danger are never silent because something was read before

    /// Plays posts one at a time, as the engine groups them, and returns the ids of what's read after each.
    private func read(_ posts: [LocalReport], minUrgency: LocalUrgency = .critical, room: Int = 2) -> [[String]] {
        let policy = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, minUrgency: minUrgency, maxMiles: 0))
        var memory = LocalSpokenMemory(), seen: [LocalReport] = []
        return posts.map { p in
            seen.append(p)
            let all = LocalMerger().merge(seen)
            let next = memory.candidates(all, policy: policy, ranker: UrgencyRanker(), you: nil, now: p.postedAt)
            memory.read(Array(next.prefix(room)), left: Array(next.dropFirst(room)), all: all, now: p.postedAt)
            return next.prefix(room).map { $0.primary.id }
        }
    }

    private func grouped(_ id: String, _ text: String, _ key: String? = "I29", trust: LocalTrust = .known, min: Double) -> LocalReport {
        var r = post(id, text, key, trust: trust, min: min)
        r.clusterId = "g"
        return r
    }

    func testASecondRescueHoursLaterIsRead() {
        let posts = [grouped("1", "I-29 closed at Fargo, people trapped in a rollover", min: 0),
                     grouped("2", "I-29 closed at Fargo, people trapped in a rollover, crews on the way", min: 10),
                     grouped("3", "I-29 closed near Fargo, family trapped in a car buried in snow", min: 300)]
        XCTAssertEqual(LocalMerger().merge(posts).count, 1)
        XCTAssertEqual(read(posts), [["1"], [], ["3"]])
    }

    /// The closure was read; then people get trapped there. Their post is what's read, not the more trusted closure again.
    func testPeopleTrappedOnAClosedRoadAreRead() {
        let dot = grouped("1", "I-29 closed at Fargo due to blizzard conditions", trust: .official, min: 0)
        var rescue = grouped("2", "People trapped in a car on I-29 at Fargo", min: 5)
        rescue.road = nil
        let later = grouped("3", "I-29 closed at Fargo, family trapped in a car buried in snow", trust: .unconfirmed, min: 300)
        XCTAssertEqual(read([dot, rescue, later], minUrgency: .low), [["1"], ["2"], ["3"]])
        XCTAssertEqual(read([dot, rescue, later]), [[], ["2"], ["3"]])
        // Both new at once: people first, and the closure isn't lost when there's room for one.
        let policy = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, minUrgency: .low, maxMiles: 0))
        var memory = LocalSpokenMemory(), order: [String] = []
        let all = LocalMerger().merge([dot, rescue])
        for _ in 0..<3 {
            let next = memory.candidates(all, policy: policy, ranker: UrgencyRanker(), you: nil, now: at(6))
            memory.read(Array(next.prefix(1)), left: Array(next.dropFirst()), all: all, now: at(6))
            order += next.prefix(1).map { $0.primary.id }
        }
        XCTAssertEqual(order, ["2", "1"])
        XCTAssertTrue(policy.spokenText(LocalCluster(id: "x", reports: [rescue], urgency: UrgencyRanker().rank(rescue)), you: nil).contains("trapped"))
    }

    func testWhatWasSkippedIsNotReadLater() {
        let all = LocalMerger().merge([grouped("1", "I-29 closed at Fargo, people trapped", min: 0)])
        var memory = LocalSpokenMemory()
        memory.skip(all)
        let policy = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, minUrgency: .low, maxMiles: 0))
        XCTAssertTrue(memory.candidates(all, policy: policy, ranker: UrgencyRanker(), you: nil, now: at(1)).isEmpty)
    }

    /// Closed, reopened, closed again: read again, once.
    func testClosedAgainIsReadAgain() {
        let policy = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true, minUrgency: .low, maxMiles: 0))
        let a = post("1", "I-29 closed at Fargo due to blizzard conditions", "I29", min: 0)
        let o = post("2", "I-29 open again at Fargo after blizzard conditions", "I29", .reopened, min: 5)
        let b = post("3", "I-29 closed again at Fargo due to blizzard conditions", "I29", min: 10)
        let more = post("4", "I-29 closed at Fargo due to blizzard conditions tonight", "I29", trust: .known, min: 12)
        XCTAssertEqual(group([a]).speechKey, "1")
        XCTAssertEqual(group([a, o]).speechKey, "1", "a reopening isn't news to read")
        XCTAssertTrue(policy.shouldSpeak(group([a, o, b]), alreadySpoken: ["1"], you: nil, now: at(11)))
        XCTAssertEqual(group([a, o, b]).speechKey, group([a, o, b, more]).speechKey)
    }

    /// A closure stays until its reopening goes too, in the store and in the list's own age limit.
    func testAClosureDoesntGoBeforeItsReopening() {
        var a = post("1", "I-29 closed at Fargo due to blizzard conditions", "I29", min: 0), o = post("2", "I-29 open again at Fargo", "I29", .reopened, min: 600)
        a.clusterId = "g"; o.clusterId = "g"
        XCTAssertEqual(LocalReport.current(["1": a, "2": o], since: at(300)).count, 2)
        XCTAssertEqual(LocalReport.current(["1": a, "2": o], since: at(700)).count, 0)
        let shown = LocalFilter(maxAgeHours: 12).apply(LocalMerger().merge([a, o]), context: LocalFilterContext(now: at(14 * 60)))
        XCTAssertEqual(shown.first?.closureLine, "I29: Closed")
        var muted = LocalFilter(mutes: LocalMuteRules(reportIDs: ["1"])).apply(LocalMerger().merge([a, o]), context: LocalFilterContext(now: at(601)))
        XCTAssertNil(muted.first?.closureLine, "what you hid yourself stays hidden")
        muted = []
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
