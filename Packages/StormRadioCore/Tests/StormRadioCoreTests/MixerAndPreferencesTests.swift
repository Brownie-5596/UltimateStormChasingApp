import XCTest
@testable import StormRadioCore

final class MixerAndPreferencesTests: XCTestCase {
    // MARK: Chasers: live vs scheduled

    func testScheduledStreamsDontLookLive() throws {
        let now = Date()
        // A chaser with a stream on now and two scheduled for later (scheduled ones have no views yet).
        var on = YouTubeVideo(id: "on00000000a", channelID: "UC1", title: "🔴 LIVE Storm Chasers - Kansas", published: now.addingTimeInterval(-3 * 3600))
        on.views = 5400
        var tomorrow = YouTubeVideo(id: "sch0000000b", channelID: "UC1", title: "🔴 LIVE Storm Chasers - Nebraska tomorrow", published: now.addingTimeInterval(-600))
        tomorrow.views = 0
        var later = YouTubeVideo(id: "sch0000000c", channelID: "UC1", title: "🔴 LIVE Chase day 2", published: now.addingTimeInterval(-300))
        later.views = 0
        XCTAssertEqual(YouTubeFeed.guess(on, now: now), .live)
        XCTAssertEqual(YouTubeFeed.guess(tomorrow, now: now), .upcoming)
        var st = ChaserState(chaser: ChaserCatalog.defaults[0])
        st.videos = [later, tomorrow, on].map { v in var v = v; v.status = YouTubeFeed.guess(v, now: now); return v }
        XCTAssertEqual(st.live?.id, "on00000000a", "the newest scheduled stream isn't the one on the air")
        XCTAssertNotNil(st.upcoming)

        // With the API: two live at once (rare), the one people are watching wins; a scheduled one that never started is hidden.
        var a = YouTubeVideo(id: "aaaaaaaaaaa", channelID: "UC1", title: "Backup stream", published: now)
        a.status = .live; a.viewers = 12
        var b = YouTubeVideo(id: "bbbbbbbbbbb", channelID: "UC1", title: "Main stream", published: now.addingTimeInterval(-3600))
        b.status = .live; b.viewers = 3400
        var stale = YouTubeVideo(id: "ccccccccccc", channelID: "UC1", title: "Never happened", published: now.addingTimeInterval(-86_400))
        stale.status = .upcoming; stale.scheduledStart = now.addingTimeInterval(-5 * 3600)
        st.videos = [a, b, stale]
        XCTAssertEqual(st.live?.id, "bbbbbbbbbbb")
        XCTAssertNil(st.upcoming)
    }

    func testRSSViews() throws {
        let videos = YouTubeFeed.parseRSS(try Fixture.data("yt_freddy.xml"))
        XCTAssertTrue(videos.allSatisfy { ($0.views ?? 0) > 0 }, "\(videos.map(\.views))")
    }

    /// Older settings files get the chasers added since (once); ones you deleted stay deleted.
    func testNewBuiltInChasersAreAdded() throws {
        var old = AppSettings.defaults
        old.general.chasers.list = old.general.chasers.list.filter { ChaserCatalog.firstReleaseIDs.contains($0.id) && $0.id != "max-velocity" }
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        var general = json["general"] as! [String: Any]
        var chasers = general["chasers"] as! [String: Any]
        chasers.removeValue(forKey: "knownDefaults")
        general["chasers"] = chasers
        json["general"] = general
        let loaded = try SettingsIO.decode(try JSONSerialization.data(withJSONObject: json))
        let ids = loaded.general.chasers.list.map(\.id)
        XCTAssertTrue(ids.contains("stormrunner-media"))
        XCTAssertTrue(ids.contains("live-storms-media"))
        XCTAssertFalse(ids.contains("max-velocity"), "you removed it; it stays removed")
        XCTAssertEqual(loaded.general.chasers.knownDefaults, ChaserCatalog.defaults.map(\.id))
        // Loading again adds nothing more.
        var again = loaded
        again.normalize()
        XCTAssertEqual(again.general.chasers.list.count, loaded.general.chasers.list.count)
    }

    // MARK: Mixer

    func testFeedCategories() {
        XCTAssertEqual(FeedCategory.of("Oklahoma City Area Police and Fire"), [.police, .fire])
        XCTAssertEqual(FeedCategory.of("Cleveland County Sheriff / Norman PD"), [.police])
        XCTAssertEqual(FeedCategory.of("EMSA Central Dispatch"), [.ems])
        XCTAssertEqual(FeedCategory.of("Moore Fire/EMS"), [.fire, .ems])
        XCTAssertEqual(FeedCategory.of("OKC Skywarn Net 147.135"), [.skywarn])
        XCTAssertEqual(FeedCategory.of("NOAA Weather Radio Oklahoma City"), [.weather])
        XCTAssertTrue(FeedCategory.of("Union Pacific Rail").isEmpty)
    }

    func testPrioritize() {
        let names = ["Norman Police", "Cleveland County Fire", "EMSA", "OKC Skywarn"]
        XCTAssertEqual(ScannerMixer.prioritized(names, first: .ems), [2, 0, 1, 3])
        XCTAssertEqual(ScannerMixer.prioritized(names, first: .fire), [1, 0, 2, 3])
        XCTAssertEqual(ScannerMixer.prioritized(names, first: .skywarn), [3, 0, 1, 2])
        XCTAssertEqual(ScannerMixer.prioritized(names, first: .weather), [0, 1, 2, 3])
    }

    func testVolumes() {
        // EMS (top) is talking: police and fire below it go down; nothing above it.
        let v = ScannerMixer.volumes(active: [true, true, false], muted: [false, false, false], mode: .talkOver, duck: 0.15, background: 0.35,
                                     speaking: false, speechDuck: 0.15)
        XCTAssertEqual(v, [1, 0.15, 0.15])
        // Only the second feed is talking: the first (quiet) one stays up, the third goes down.
        XCTAssertEqual(ScannerMixer.volumes(active: [false, true, false], muted: [false, false, false], mode: .talkOver, duck: 0.15, background: 0.35,
                                            speaking: false, speechDuck: 0.15), [1, 1, 0.15])
        // A muted feed never talks over the others.
        XCTAssertEqual(ScannerMixer.volumes(active: [true, true], muted: [true, false], mode: .talkOver, duck: 0.15, background: 0.35,
                                            speaking: false, speechDuck: 0.15), [0, 1])
        XCTAssertEqual(ScannerMixer.volumes(active: [false, false, false], muted: [false, false, false], mode: .fixed, duck: 0.15, background: 0.35,
                                            speaking: false, speechDuck: 0.15), [1, 0.35, 0.35])
        // Storm Radio talking turns everything down.
        let s = ScannerMixer.volumes(active: [false, false], muted: [false, false], mode: .equal, duck: 0.15, background: 0.35, speaking: true, speechDuck: 0.2)
        XCTAssertEqual(s, [0.2, 0.2])
    }

    func testScannerAccounts() {
        let omaha = ScannerAccount.defaults[0]
        XCTAssertTrue(omaha.applies(to: "NE"))
        XCTAssertFalse(omaha.applies(to: "OK"))
        XCTAssertTrue(ScannerAccount(name: "Anywhere", url: "https://x.com/a").applies(to: "TX"))
    }

    // MARK: Data & display

    func testDataSaver() {
        let d = DataSettings()
        XCTAssertTrue(d.saving(cellular: true, lowDataMode: false))
        XCTAssertFalse(d.saving(cellular: false, lowDataMode: false))
        XCTAssertTrue(d.saving(cellular: false, lowDataMode: true), "iOS Low Data Mode always saves")
        XCTAssertFalse(DataSettings(saver: .off).saving(cellular: true, lowDataMode: false))
        // Alerts are never slowed down; the rest are.
        XCTAssertEqual(DataPlan.interval(30, .alerts, saving: true), 30)
        XCTAssertEqual(DataPlan.interval(60, .reports, saving: true), 120)
        XCTAssertEqual(DataPlan.interval(120, .spc, saving: true), 300)
        XCTAssertEqual(DataPlan.interval(300, .forecasts, saving: true), 900)
        XCTAssertEqual(DataPlan.interval(120, .spc, saving: false), 120)
    }

    func testQuickButtons() {
        var d = DisplaySettings()
        XCTAssertEqual(d.quickActions.first, .repeatLast)
        d.quickButtons = ["mixer", "notAButton", "day1"]
        XCTAssertEqual(d.quickActions, [.mixer, .day1])
        XCTAssertEqual(Set(QuickAction.allCases.map(\.group)).count, 4)
    }

    func testFlashOnlyForNewImportantThings() {
        var d = DisplaySettings()
        let tor = Announcement(date: Date(), category: .warning, title: "Tornado Warning", spokenText: "", priority: 9, kind: "Tornado Warning")
        let sps = Announcement(date: Date(), category: .warning, title: "Special Weather Statement", spokenText: "", priority: 4)
        let update = Announcement(date: Date(), category: .update, title: "Tornado Warning updated", spokenText: "", priority: 9)
        let report = Announcement(date: Date(), category: .report, title: "Tornado report", spokenText: "", priority: 9)
        let path = Announcement(date: Date(), category: .path, title: "Storm heading your way", spokenText: "", priority: 7)
        XCTAssertTrue(d.flashes(tor))
        XCTAssertTrue(d.flashes(path))
        XCTAssertFalse(d.flashes(sps), "below the minimum priority")
        XCTAssertFalse(d.flashes(update))
        XCTAssertFalse(d.flashes(report))
        d.flashMinimumPriority = 3
        XCTAssertTrue(d.flashes(sps))
        d.flashBanner = false
        XCTAssertFalse(d.flashes(tor))
    }
}
