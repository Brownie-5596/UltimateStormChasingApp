import Foundation
import XCTest
@testable import ChaseKit
import StormRadioCore

enum Fixture {
    static func url(_ name: String) -> URL {
        Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)
            ?? Bundle.module.resourceURL!.appendingPathComponent("Fixtures").appendingPathComponent(name)
    }

    static func data(_ name: String) throws -> Data { try Data(contentsOf: url(name)) }
}

func tempDir(_ name: String = #function) -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("chasekit-tests-\(UUID().uuidString)")
        .appendingPathComponent(name.filter { $0.isLetter || $0.isNumber })
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// MARK: - JSONValue

final class JSONValueTests: XCTestCase {
    func testRoundTripAndMerge() throws {
        let json = #"{"a": 1, "b": 2.5, "c": "x", "d": [1, 2], "e": {"f": true, "g": null}}"#
        let v = try JSONDecoder.chaseKit.decode(JSONValue.self, from: Data(json.utf8))
        XCTAssertEqual(v.objectValue?["a"], .int(1))
        XCTAssertEqual(v.objectValue?["b"], .number(2.5))
        let back = try JSONDecoder.chaseKit.decode(JSONValue.self, from: JSONEncoder.chaseKit.encode(v))
        XCTAssertEqual(back, v)

        let base: JSONValue = .object(["a": .int(1), "nested": .object(["x": .int(1), "y": .int(2)]), "list": .array([.int(1)])])
        let over: JSONValue = .object(["nested": .object(["y": .int(5)]), "list": .array([.int(9), .int(8)]), "a": .null, "new": .bool(true)])
        let m = base.merged(with: over)
        XCTAssertEqual(m, .object(["a": .int(1), "nested": .object(["x": .int(1), "y": .int(5)]), "list": .array([.int(9), .int(8)]), "new": .bool(true)]))
    }
}

// MARK: - Module registry

final class ModuleRegistryTests: XCTestCase {
    let foundation = ModuleManifest(id: "foundation", name: "Foundation", sections: [
        ModuleSection(id: "dashboard.products", tab: .dashboard, title: "Products", systemImage: "doc", order: 0),
        ModuleSection(id: "dashboard.panels", tab: .dashboard, title: "Panels", systemImage: "square", order: 10, isPlaceholder: true),
        ModuleSection(id: "chase.mychase", tab: .chase, title: "My chase", systemImage: "car", order: 0, isPlaceholder: true),
        ModuleSection(id: "chase.chasers", tab: .chase, title: "Chasers", systemImage: "video", order: 1000),
    ])

    func testPlaceholderIsReplacedWhicheverOrder() throws {
        let chase = ModuleManifest(id: "chaselog", name: "Chase log", sections: [
            ModuleSection(id: "chase.mychase", tab: .chase, title: "My chase", systemImage: "flag", order: 0),
            ModuleSection(id: "chase.recovery", tab: .chase, title: "Recovery", systemImage: "wrench", order: 50),
        ])
        for order in [[foundation, chase], [chase, foundation]] {
            let r = ModuleRegistry(order)
            XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
            let sections = r.sections(for: .chase)
            XCTAssertEqual(sections.map(\.id), ["chase.mychase", "chase.recovery", "chase.chasers"])
            XCTAssertFalse(sections[0].isPlaceholder)
            XCTAssertEqual(sections[0].systemImage, "flag")
            XCTAssertEqual(r.owner(ofSection: "chase.mychase")?.id, "chaselog")
            XCTAssertEqual(r.owner(ofSection: "chase.chasers")?.id, "foundation")
        }
        XCTAssertEqual(ModuleRegistry([foundation]).sections(for: .dashboard).map(\.id), ["dashboard.products", "dashboard.panels"])
        XCTAssertTrue(ModuleRegistry([foundation]).sections(for: .map).isEmpty)
    }

    func testDuplicatesAreReported() {
        var r = ModuleRegistry()
        XCTAssertNoThrow(try r.register(foundation))
        XCTAssertThrowsError(try r.register(foundation)) { e in
            XCTAssertEqual(e as? ModuleRegistry.RegistrationError, .duplicateModule("foundation"))
        }
        let clash = ModuleManifest(id: "other", name: "Other", sections: [
            ModuleSection(id: "chase.chasers", tab: .chase, title: "Mine", systemImage: "x"),
        ], mapLayers: [MapLayerInfo(id: "roads.rail", title: "Railroads", group: .roads, systemImage: "tram")])
        XCTAssertThrowsError(try r.register(clash))
        XCTAssertEqual(r.problems.count, 2)
        // The module still registered its other parts.
        XCTAssertEqual(r.mapLayers().map(\.id), ["roads.rail"])
    }

    func testMapLayersSortedByGroupThenOrder() {
        let m = ModuleManifest(id: "m", name: "M", mapLayers: [
            MapLayerInfo(id: "tools.escape", title: "Escape", group: .tools, systemImage: "a", order: 1),
            MapLayerInfo(id: "roads.b", title: "B", group: .roads, systemImage: "a", order: 20),
            MapLayerInfo(id: "roads.a", title: "A", group: .roads, systemImage: "a", order: 10),
            MapLayerInfo(id: "hazards.mud", title: "Mud", group: .hazards, systemImage: "a"),
        ])
        let r = ModuleRegistry([m])
        XCTAssertEqual(r.mapLayers().map(\.id), ["roads.a", "roads.b", "hazards.mud", "tools.escape"])
        XCTAssertEqual(r.mapLayers(in: .roads).count, 2)
    }

    func testJobSchedulerAndDataSaver() {
        let alert = BackgroundJob(id: "pings", title: "Pings", everySeconds: 60, dataUse: .alert)
        let light = BackgroundJob(id: "feed", title: "Feed", everySeconds: 60, dataUse: .light)
        let heavy = BackgroundJob(id: "tiles", title: "Tiles", everySeconds: 600, dataUse: .heavy)
        let always = BackgroundJob(id: "prune", title: "Prune", everySeconds: 3600, dataUse: .none, onlyWhileMonitoring: false)
        let jobs = [alert, light, heavy, always]
        XCTAssertEqual(light.interval(saving: true), 120)
        XCTAssertNil(heavy.interval(saving: true))
        XCTAssertEqual(alert.interval(saving: true), 60)

        var s = JobScheduler()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(s.due(jobs, now: t0, saving: false, monitoring: false), ["prune"])
        XCTAssertEqual(s.due(jobs, now: t0, saving: true, monitoring: true), ["pings", "feed", "prune"])
        for id in ["pings", "feed", "tiles", "prune"] { s.markRan(id, at: t0) }
        XCTAssertEqual(s.due(jobs, now: t0.addingTimeInterval(61), saving: false, monitoring: true), ["pings", "feed"])
        XCTAssertEqual(s.due(jobs, now: t0.addingTimeInterval(61), saving: true, monitoring: true), ["pings"])
        s.reset()
        XCTAssertEqual(s.due(jobs, now: t0, saving: false, monitoring: true).count, 4)

        let r = ModuleRegistry([ModuleManifest(id: "m", name: "M", settingsPages: [
            SettingsPage(id: "m.b", title: "B", systemImage: "b", order: 2),
            SettingsPage(id: "m.a", title: "A", systemImage: "a", order: 1),
        ], jobs: jobs)])
        XCTAssertEqual(r.jobs.map(\.id), ["pings", "feed", "tiles", "prune"])
        XCTAssertEqual(r.jobs.first?.moduleID, "m")
        XCTAssertEqual(r.settingsPages.map(\.id), ["m.a", "m.b"])
    }
}

// MARK: - Settings

struct SampleModuleSettings: ModuleSettings {
    static let moduleID = "sample"
    static let defaults = SampleModuleSettings(enabled: true, radiusMiles: 40, names: ["a"])
    var enabled: Bool
    var radiusMiles: Double
    var names: [String]
}

final class ChaseSettingsTests: XCTestCase {
    func testLenientDecodeAndModuleSettings() throws {
        var s = ChaseSettings.defaults
        s.track.minSeconds = 10
        s.display.glanceMode = true
        s.setModule(SampleModuleSettings(enabled: false, radiusMiles: 25, names: ["x", "y"]))
        let back = try ChaseSettingsIO.decode(ChaseSettingsIO.encode(s))
        XCTAssertEqual(back, s)
        XCTAssertEqual(back.module(SampleModuleSettings.self).names, ["x", "y"])

        // An older file: missing sections and a module setting added later.
        let old = #"{"track": {"recording": false}, "modules": {"sample": {"enabled": false}}}"#
        let imported = try ChaseSettingsIO.decode(Data(old.utf8))
        XCTAssertFalse(imported.track.recording)
        XCTAssertEqual(imported.track.minSeconds, TrackSettings().minSeconds)
        XCTAssertEqual(imported.remoteFeeds, RemoteFeedSettings())
        let m = imported.module(SampleModuleSettings.self)
        XCTAssertFalse(m.enabled)
        XCTAssertEqual(m.radiusMiles, 40)

        // Garbage module data falls back to defaults instead of failing.
        var broken = ChaseSettings.defaults
        broken.modules["sample"] = .string("nonsense")
        XCTAssertEqual(broken.module(SampleModuleSettings.self), .defaults)
        XCTAssertThrowsError(try ChaseSettingsIO.decode(Data("not json".utf8)))
    }

    func testImportsAStormRadioSettingsExport() throws {
        let data = try Fixture.data("stormradio-settings-export.json")
        let imported = try ChaseSettingsIO.importAny(data)
        XCTAssertEqual(imported.kind, .stormRadio)
        XCTAssertNil(imported.chase, "A Storm Radio file keeps the current chase settings")
        let radio = try XCTUnwrap(imported.radio)
        // Same result as Storm Radio's own importer.
        XCTAssertEqual(radio, try SettingsIO.decode(data))
        XCTAssertEqual(radio.profiles.map(\.id), ["chase", "home", "quiet", "overnight", "winter-chase"])
        XCTAssertEqual(radio.activeProfileID, "winter-chase")
        XCTAssertEqual(radio.activeProfile.name, "Winter chase")
        XCTAssertEqual(radio.profiles[0].alertRules["Tornado Warning"]?.priority, 10)
        XCTAssertEqual(radio.activeProfile.alertRules["Blizzard Warning"]?.priority, 9)
        XCTAssertEqual(radio.activeProfile.path, PathSettings(), "missing sections filled from defaults")
        XCTAssertEqual(radio.general.pronunciations.first?.say, "bow bells")
        XCTAssertEqual(radio.general.display, DisplaySettings())
    }

    func testImportsASingleStormRadioProfile() throws {
        var p = Profile.quiet
        p.id = "mine"
        p.name = "Mine"
        let imported = try ChaseSettingsIO.importAny(SettingsIO.encode(profile: p))
        XCTAssertEqual(imported.kind, .stormRadio)
        XCTAssertEqual(imported.radio?.activeProfile.name, "Mine")
    }

    func testBundleRoundTripAndChaseOnlyFile() throws {
        var radio = AppSettings.defaults
        radio.profiles[1].name = "Home base"
        var chase = ChaseSettings.defaults
        chase.remoteFeeds.pollSeconds = 300
        chase.setModule(SampleModuleSettings(enabled: true, radiusMiles: 10, names: []))
        let data = try ChaseSettingsIO.encodeBundle(radio: radio, chase: chase)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains(#""format" : "ultimate-chase-settings""#))
        let back = try ChaseSettingsIO.importAny(data)
        XCTAssertEqual(back.kind, .bundle)
        XCTAssertEqual(back.radio, radio)
        XCTAssertEqual(back.chase, chase)

        let chaseOnly = try ChaseSettingsIO.importAny(ChaseSettingsIO.encode(chase))
        XCTAssertEqual(chaseOnly.kind, .chaseOnly)
        XCTAssertNil(chaseOnly.radio)
        XCTAssertEqual(chaseOnly.chase, chase)

        XCTAssertThrowsError(try ChaseSettingsIO.importAny(Data(#"{"hello": 1}"#.utf8))) { e in
            XCTAssertEqual(e as? ChaseSettingsIO.ImportError, .unknown)
        }
    }
}

// MARK: - Track

final class TrackStoreTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_778_800_000) // 2026-05-14 UTC

    func p(_ seconds: Double, _ lat: Double, _ lon: Double = -97.0, acc: Double? = 5) -> TrackPoint {
        TrackPoint(time: t0.addingTimeInterval(seconds), lat: lat, lon: lon, speed: 25, course: 0, accuracy: acc)
    }

    func testFiltersPersistsAndNotifies() throws {
        let dir = tempDir()
        let store = TrackStore(directory: dir, now: t0)
        final class Box: @unchecked Sendable { var n = 0 }
        let box = Box()
        let token = store.observe { _ in box.n += 1 }

        XCTAssertTrue(store.append(p(0, 47.0)))
        XCTAssertFalse(store.append(p(2, 47.001)), "too soon")
        XCTAssertFalse(store.append(p(10, 47.0001)), "hasn't moved enough")
        XCTAssertTrue(store.append(p(10, 47.001)), "moved ~110 m")
        XCTAssertFalse(store.append(p(9, 47.01)), "older than the last point")
        XCTAssertFalse(store.append(p(30, 47.02, acc: 500)), "inaccurate")
        XCTAssertTrue(store.append(p(75, 47.001)), "parked: one a minute")
        XCTAssertEqual(box.n, 3)
        store.removeObserver(token)
        XCTAssertTrue(store.append(p(100, 47.01)))
        XCTAssertEqual(box.n, 3)

        // A new store reads the same points from disk, skipping a broken last line.
        let file = dir.appendingPathComponent("\(TrackStore.dayString(t0)).jsonl")
        let h = try FileHandle(forWritingTo: file)
        try h.seekToEnd()
        try h.write(contentsOf: Data(#"{"time":"2026-05-14T"#.utf8))
        try h.close()
        let reopened = TrackStore(directory: dir, now: t0.addingTimeInterval(200))
        let pts = reopened.points(from: t0, to: t0.addingTimeInterval(200))
        XCTAssertEqual(pts.count, 4)
        XCTAssertEqual(reopened.last?.time, t0.addingTimeInterval(100))
        XCTAssertEqual(reopened.days(), [TrackStore.dayString(t0)])
        XCTAssertGreaterThan(reopened.sizeBytes(), 0)
        XCTAssertEqual(TrackMath.miles(pts), Geo.distanceMiles(GeoPoint(lat: 47.0, lon: -97), GeoPoint(lat: 47.01, lon: -97)), accuracy: 0.01)
    }

    func testRecordingOffAndPrune() {
        let dir = tempDir()
        let store = TrackStore(directory: dir, settings: TrackSettings(recording: false), now: t0)
        XCTAssertFalse(store.append(p(0, 47)))
        store.settings = TrackSettings(recording: true, keepDays: 2)
        XCTAssertTrue(store.append(p(0, 47)))
        XCTAssertTrue(store.append(p(5 * 86400, 47.5)))
        XCTAssertEqual(store.days().count, 2)
        XCTAssertEqual(store.prune(now: t0.addingTimeInterval(5 * 86400)), [TrackStore.dayString(t0)])
        XCTAssertEqual(store.days().count, 1)
    }
}

// MARK: - Offline store

final class OfflineStoreTests: XCTestCase {
    func testSaveListAgeAndDelete() throws {
        let store = OfflineStore(root: tempDir())
        let saved = Date(timeIntervalSince1970: 1_778_800_000)
        try store.save(Data(repeating: 1, count: 2048), module: "roads", name: "NE.pmtiles",
                       meta: OfflineMeta(title: "Nebraska roads", source: "github release", downloadedAt: saved, region: "NE", version: "2026.05"))
        try store.save(Data("{}".utf8), module: "remote-feeds", name: "local.json")
        XCTAssertEqual(store.items().map(\.id), ["roads/NE.pmtiles", "remote-feeds/local.json"])
        let item = try XCTUnwrap(store.items(module: "roads").first)
        XCTAssertEqual(item.title, "Nebraska roads")
        XCTAssertEqual(item.savedAt, saved)
        XCTAssertEqual(item.sizeBytes, 2048)
        XCTAssertEqual(store.totalBytes(), 2050)
        XCTAssertEqual(store.cached(module: "roads", name: "NE.pmtiles")?.savedAt, saved)

        try store.delete(item)
        XCTAssertTrue(store.items(module: "roads").isEmpty)
        XCTAssertNil(store.meta(module: "roads", name: "NE.pmtiles"))
        try store.deleteAll(module: "remote-feeds")
        XCTAssertTrue(store.items().isEmpty)

        XCTAssertThrowsError(try store.save(Data(), module: "roads", name: "../escape"))
        XCTAssertThrowsError(try store.save(Data(), module: "..", name: "x"))
        XCTAssertThrowsError(try store.save(Data(), module: "roads", name: "x.meta.json"))
    }

    func testLabels() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(OfflineStore.ageText(since: now.addingTimeInterval(-30), now: now), "Just now")
        XCTAssertEqual(OfflineStore.ageText(since: now.addingTimeInterval(-300), now: now), "5 min old")
        XCTAssertEqual(OfflineStore.ageText(since: now.addingTimeInterval(-7200), now: now), "2 h old")
        XCTAssertEqual(OfflineStore.ageText(since: now.addingTimeInterval(-86400 * 3), now: now), "3 days old")
        XCTAssertEqual(OfflineStore.sizeText(820_000), "820 KB")
        XCTAssertEqual(OfflineStore.sizeText(12_400_000), "12.4 MB")
    }
}

// MARK: - Remote feeds

struct FakeTransport: RemoteFeedTransport {
    var result: Result<Data, RemoteFeedError>
    func fetch(feed name: String) async throws -> Data { try result.get() }
}

struct SampleReport: Codable, Equatable, Sendable {
    var id: String
    var text: String
}

final class RemoteFeedTests: XCTestCase {
    let sample = """
    {"format": "ultimate-chase-feed", "version": 1, "feed": "local-reports", "generated": "2026-05-14T22:41:00Z",
     "items": [{"id": "1", "text": "Tree down on Hwy 2", "extra": "ignored"}], "newField": true}
    """

    func testFetchCachesAndFallsBack() async throws {
        let cache = OfflineStore(root: tempDir())
        let now = Date(timeIntervalSince1970: 1_778_800_000)
        let ok = RemoteFeedClient(transport: FakeTransport(result: .success(Data(sample.utf8))), cache: cache)
        let fresh = try await ok.fetch("local-reports", as: SampleReport.self, now: now)
        XCTAssertFalse(fresh.fromCache)
        XCTAssertEqual(fresh.feed.items, [SampleReport(id: "1", text: "Tree down on Hwy 2")])
        XCTAssertEqual(fresh.feed.generated, ISO8601.parse("2026-05-14T22:41:00Z"))

        let down = RemoteFeedClient(transport: FakeTransport(result: .failure(.http(502))), cache: cache)
        let stale = try await down.fetch("local-reports", as: SampleReport.self)
        XCTAssertTrue(stale.fromCache)
        XCTAssertEqual(stale.fetchedAt, now)
        XCTAssertEqual(stale.feed.items.count, 1)
        XCTAssertNotNil(stale.error)

        let none = RemoteFeedClient(transport: nil, cache: OfflineStore(root: tempDir()))
        do {
            _ = try await none.fetch("local-reports", as: SampleReport.self)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? RemoteFeedError, .notConfigured)
        }
    }

    func testEnvelopeChecks() {
        XCTAssertThrowsError(try RemoteFeedClient.decode(Data(#"{"format": "other", "items": []}"#.utf8), as: SampleReport.self))
        XCTAssertThrowsError(try RemoteFeedClient.decode(Data(#"{"format": "ultimate-chase-feed", "version": 9, "feed": "x", "generated": "2026-05-14T22:41:00Z", "items": []}"#.utf8), as: SampleReport.self)) { e in
            XCTAssertEqual(e as? RemoteFeedError, .newerVersion(9))
        }
        XCTAssertNil(RemoteFeedClient(settings: RemoteFeedSettings(baseURL: ""), cache: nil).transport)
        XCTAssertNil(RemoteFeedClient(settings: RemoteFeedSettings(baseURL: "not a url"), cache: nil).transport)
        XCTAssertNotNil(RemoteFeedClient(settings: RemoteFeedSettings(baseURL: " https://example.com/feeds "), cache: nil).transport)
    }
}

/// Answers in turn and remembers the cursors it was asked with.
final class ScriptedTransport: RemoteFeedTransport, @unchecked Sendable {
    var answers: [String]
    var asked: [String?] = []
    init(_ a: [String]) { answers = a }
    func fetch(feed name: String) async throws -> Data { try await fetch(feed: name, since: nil) }
    func fetch(feed name: String, since cursor: String?) async throws -> Data {
        asked.append(cursor)
        guard !answers.isEmpty else { throw RemoteFeedError.http(502) }
        return Data(answers.removeFirst().utf8)
    }
}

final class RemoteFeedDeltaTests: XCTestCase {
    private func env(_ items: String, extra: String) -> String {
        """
        {"format":"ultimate-chase-feed","version":1,"feed":"local-reports","generated":"2026-12-23T18:00:00Z","items":[\(items)],\(extra)}
        """
    }

    func testOnlyWhatsNewIsMerged() async throws {
        let t = ScriptedTransport([
            env(#"{"id":"a","text":"one","later":7},{"id":"b","text":"two"}"#, extra: #""cursor":"e-1","full":true"#),
            env(#"{"id":"c","text":"three"},{"id":"a","text":"one, corrected"}"#, extra: #""cursor":"e-2","full":false,"removed":["b"]"#),
            env("", extra: #""cursor":"e-2","full":false,"removed":[]"#),
            env(#"{"id":"z","text":"after a restart"}"#, extra: #""cursor":"f-1","full":true"#),
        ])
        let client = RemoteFeedClient(transport: t, cache: OfflineStore(root: tempDir()))
        func ids() async throws -> [String] { try await client.fetch("local-reports", as: SampleReport.self).feed.items.map(\.id) }
        var got = try await ids()
        XCTAssertEqual(got, ["a", "b"])
        let second = try await client.fetch("local-reports", as: SampleReport.self)
        XCTAssertEqual(second.feed.items, [SampleReport(id: "c", text: "three"), SampleReport(id: "a", text: "one, corrected")])
        got = try await ids()
        XCTAssertEqual(got, ["c", "a"])
        got = try await ids()
        XCTAssertEqual(got, ["z"])
        XCTAssertEqual(t.asked, [nil, "e-1", "e-2", "e-2"])
    }

    func testChangesWithoutASavedCopyAskForEverything() async throws {
        let t = ScriptedTransport([
            env("", extra: #""cursor":"e-2","full":false"#),
            env(#"{"id":"a","text":"one"}"#, extra: #""cursor":"e-2","full":true"#),
        ])
        let r = try await RemoteFeedClient(transport: t, cache: nil).fetch("local-reports", as: SampleReport.self)
        XCTAssertEqual(r.feed.items.map(\.id), ["a"])
    }

    /// "Last message from the PC" is the PC's own time, not when the backup channel answered.
    func testTheBackupTellsWhenThePCLastWrote() async throws {
        let old = env(#"{"id":"n","text":"three hours old"}"#, extra: #""x":1"#)     // generated 18:00
        let status = old.replacingOccurrences(of: "local-reports", with: "engine-status").replacingOccurrences(of: "T18:00", with: "T18:20")
        let lines = try [("m1", old), ("m2", status)].map { id, m in
            String(decoding: try JSONEncoder().encode(["id": id, "event": "message", "message": m]), as: UTF8.self)
        }.joined(separator: "\n")
        var backup = try XCTUnwrap(NtfyBackup(server: "https://ntfy.example", topic: "abc_1"))
        backup.load = { $0.url!.absoluteString.hasSuffix("since=12h") ? Data(lines.utf8) : Data() }
        let client = RemoteFeedClient(transport: ScriptedTransport([]), cache: OfflineStore(root: tempDir()), backup: backup)
        let now = try XCTUnwrap(ISO8601.parse("2026-12-23T21:00:00Z"))
        for minutes in [0.0, 5] {   // the channel keeps answering, the PC stays silent
            let r = try await client.fetch("local-reports", as: SampleReport.self, now: now.addingTimeInterval(minutes * 60))
            XCTAssertTrue(r.backup)
            XCTAssertEqual(r.lastWord, ISO8601.parse("2026-12-23T18:20:00Z"))
        }
    }

    /// The saved copy has a limit, but a road closure isn't what goes.
    func testTheBackupLimitNeverCutsAClosure() {
        func item(_ n: Int, _ status: String?) -> JSONValue {
            .object(["id": .string("\(n)"), "road": status.map { .object(["status": .string($0)]) } ?? .null])
        }
        let all = (0..<10).map { item($0, nil) } + [item(10, "reopened"), item(11, "closed")]
        XCTAssertEqual(RemoteFeedClient.newest(all, 4), [all[0], all[1], all[2], all[11]])
    }

    func testBackupTopic() async throws {
        let first = env(#"{"id":"a","text":"from the PC"}"#, extra: #""cursor":"e-1","full":true"#)
        let t = ScriptedTransport([first])
        var backup = try XCTUnwrap(NtfyBackup(server: "https://ntfy.example", topic: "abc_1"))
        let news = env(#"{"id":"n","text":"from the backup"}"#, extra: #""x":1"#)
        let other = news.replacingOccurrences(of: "local-reports", with: "engine-status")
        func line(_ id: String, _ m: String) throws -> String {
            String(decoding: try JSONEncoder().encode(["id": id, "event": "message", "message": m]), as: UTF8.self)
        }
        let body = [#"{"id":"o","event":"open"}"#, try line("m1", news), try line("m2", other), try line("m3", "hello")].joined(separator: "\n")
        backup.load = { req in
            XCTAssertTrue(req.url!.absoluteString.hasPrefix("https://ntfy.example/abc_1/json?poll=1&since="))
            return req.url!.absoluteString.hasSuffix("since=12h") ? Data(body.utf8) : Data()
        }
        let client = RemoteFeedClient(transport: t, cache: OfflineStore(root: tempDir()), backup: backup)
        let direct = try await client.fetch("local-reports", as: SampleReport.self)
        XCTAssertFalse(direct.backup)
        for _ in 0..<2 {   // the second poll has nothing new and keeps what's there
            let r = try await client.fetch("local-reports", as: SampleReport.self)
            XCTAssertTrue(r.backup && r.fromCache)
            XCTAssertNotNil(r.error)
            XCTAssertEqual(r.feed.items.map(\.id), ["n", "a"])
        }
        // The engine is asked with its own cursor again, so nothing is missed.
        XCTAssertEqual(t.asked, [nil, "e-1", "e-1"])
        // Lightning never comes from the backup.
        do {
            _ = try await client.fetch("lightning", as: SampleReport.self)
            XCTFail("should throw")
        } catch {}
        XCTAssertNil(NtfyBackup(server: "https://ntfy.sh", topic: "a/b"))
        XCTAssertNil(NtfyBackup(server: "http://ntfy.sh", topic: "ab"))
    }

    func testKeyAndPosition() throws {
        let s = RemoteFeedSettings(baseURL: "https://my-pc.tail1.ts.net")
        let http = try XCTUnwrap(RemoteFeedClient(settings: s, cache: nil, key: " k1 ").transport as? HTTPFeedTransport)
        let req = http.request(feed: "local-reports", since: "e-1")
        XCTAssertEqual(req.url?.absoluteString, "https://my-pc.tail1.ts.net/feeds/local-reports.json?since=e-1")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer k1")
        // Never unencrypted.
        let plain = HTTPFeedTransport(baseURL: URL(string: "http://example.com/feeds")!, key: "k1").request(feed: "x", since: nil)
        XCTAssertNil(plain.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(EngineLink(settings: RemoteFeedSettings(baseURL: "http://example.com/feeds"), key: "k1"))
        XCTAssertNil(EngineLink(settings: s, key: ""))

        let link = try XCTUnwrap(EngineLink(settings: s, key: "k1"))
        let pos = try link.positionRequest(lat: 47.123456, lon: -97.987654, chasing: true)
        XCTAssertEqual(pos.url?.absoluteString, "https://my-pc.tail1.ts.net/api/position")
        let body = try JSONDecoder.chaseKit.decode(JSONValue.self, from: XCTUnwrap(pos.httpBody)).objectValue
        XCTAssertEqual(body, ["lat": .number(47.12), "lon": .number(-97.99), "chasing": .bool(true)])
        XCTAssertFalse(String(decoding: pos.httpBody ?? Data(), as: UTF8.self).contains("123456"))
    }

    func testNewSettingsGetDefaults() throws {
        let s = try ChaseSettingsIO.decode(Data(#"{"remoteFeeds":{"baseURL":"https://x.ts.net/feeds"}}"#.utf8))
        XCTAssertEqual(s.remoteFeeds.baseURL, "https://x.ts.net/feeds")
        XCTAssertTrue(s.remoteFeeds.sharePosition)
        XCTAssertEqual(s.remoteFeeds.ntfyServer, "https://ntfy.sh")
    }
}

// MARK: - Export

final class ExportKitTests: XCTestCase {
    func sampleExport() -> ChaseExport {
        let t0 = Date(timeIntervalSince1970: 1_778_803_200) // 2026-05-15T00:00:00Z
        return ChaseExport(
            title: "Pierce County <tornado> & hail", start: t0, end: t0.addingTimeInterval(3600), exportedAt: t0,
            app: "Ultimate Chase 0.3.1",
            track: [
                TrackPoint(time: t0, lat: 41.5, lon: -97.5, altitude: 500, speed: 20, course: 90, accuracy: 5),
                TrackPoint(time: t0.addingTimeInterval(60), lat: 41.51, lon: -97.49),
            ],
            marks: [ExportMark(id: "m1", time: t0.addingTimeInterval(30), lat: 41.505, lon: -97.495, heading: 270, label: "tornado", note: "rope, \"wow\"")],
            extras: ["chaselog": .object(["tornadoes": .int(1)])])
    }

    func testJSONRoundTrip() throws {
        let e = sampleExport()
        let data = try ExportKit.json(e)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#""format" : "ultimate-chase-export""#))
        XCTAssertEqual(try ExportKit.decode(data), e)
    }

    func testGPX() {
        let gpx = ExportKit.gpx(sampleExport())
        XCTAssertTrue(gpx.hasPrefix("<?xml"))
        XCTAssertTrue(gpx.contains("<name>Pierce County &lt;tornado&gt; &amp; hail</name>"))
        XCTAssertTrue(gpx.contains(#"<wpt lat="41.505000" lon="-97.495000"><time>2026-05-15T00:00:30Z</time><name>tornado</name>"#), gpx)
        XCTAssertTrue(gpx.contains(#"<trkpt lat="41.500000" lon="-97.500000"><ele>500.0</ele><time>2026-05-15T00:00:00Z</time><extensions><speed>20.00</speed><course>90.0</course></extensions></trkpt>"#), gpx)
        XCTAssertTrue(gpx.contains(#"<trkpt lat="41.510000" lon="-97.490000"><time>2026-05-15T00:01:00Z</time></trkpt>"#))
        XCTAssertTrue(gpx.hasSuffix("</gpx>\n"))
        // Well-formed XML.
        #if canImport(FoundationXML)
        #else
        XCTAssertNotNil(try? XMLDocument(xmlString: gpx))
        #endif
    }

    func testCSVAndFileNames() {
        let e = sampleExport()
        let track = ExportKit.trackCSV(e.track).components(separatedBy: "\r\n")
        XCTAssertEqual(track[0], "time,lat,lon,altitude_m,speed_mps,course_deg,accuracy_m")
        XCTAssertEqual(track[1], "2026-05-15T00:00:00Z,41.500000,-97.500000,500.0,20.00,90.0,5")
        XCTAssertEqual(track[2], "2026-05-15T00:01:00Z,41.510000,-97.490000,,,,")
        let marks = ExportKit.marksCSV(e.marks).components(separatedBy: "\r\n")
        XCTAssertEqual(marks[1], #"2026-05-15T00:00:30Z,41.505000,-97.495000,270.0,tornado,"rope, ""wow""",m1"#)
        XCTAssertEqual(ExportKit.fileName(for: e, kind: .gpx), "chase-2026-05-15-pierce-county-tornado-hail.gpx")
        XCTAssertEqual(ExportKit.fileName(for: e, kind: .csv, suffix: "marks"), "chase-2026-05-15-pierce-county-tornado-hail-marks.csv")
    }
}
