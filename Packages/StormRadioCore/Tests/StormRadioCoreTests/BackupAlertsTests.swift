import XCTest
@testable import StormRadioCore

/// Spec 20: alerts that survive api.weather.gov errors (quick retries, clearer messages, the IEM backup).
final class BackupAlertsTests: XCTestCase {
    let now = date("2026-06-12T22:30:00Z")

    func testParsesIEMWarnings() throws {
        let alerts = try IEMWarningsParser.parse(try Fixture.data("iem_sbw.geojson"), now: now)
        // The cancelled warning and the one that already ran out are left out.
        XCTAssertEqual(alerts.map(\.event), ["Tornado Warning", "Severe Thunderstorm Warning"])
        let tor = alerts[0]
        XCTAssertEqual(tor.eventKey, "KFGF.TO.W.0012")
        XCTAssertEqual(tor.backupSource, "Iowa Environmental Mesonet")
        XCTAssertEqual(tor.tornadoDetection, .observed)
        XCTAssertEqual(tor.tornadoDamage, .considerable)
        XCTAssertEqual(tor.maxHailInches, 1.75)
        XCTAssertTrue(tor.isPDS)
        XCTAssertEqual(tor.endTime, date("2026-06-12T22:45:00Z"))
        XCTAssertEqual(tor.senderName, "NWS Grand Forks")
        // Counties come from the polygon (Grand Forks County's middle is inside it).
        XCTAssertTrue(tor.ugc.contains("NDC035"), "\(tor.ugc)")
        XCTAssertTrue(tor.areaDesc.contains("Grand Forks"))
        XCTAssertNotNil(tor.geometry)
        XCTAssertFalse(tor.description.contains("http"))

        let svr = alerts[1]
        XCTAssertEqual(svr.eventKey, "KOAX.SV.W.0101")
        XCTAssertEqual(svr.maxWindMPH, 70)
        XCTAssertEqual(svr.windBasis, .observed)
        XCTAssertEqual(svr.thunderstormDamage, .destructive)
        XCTAssertEqual(svr.tornadoDetection, .possible)
        XCTAssertEqual(svr.messageType, "Update")
    }

    func testMergeKeepsAlertsTheBackupDoesNotCarry() throws {
        let backup = try IEMWarningsParser.parse(try Fixture.data("iem_sbw.geojson"), now: now)
        var watch = WeatherAlert(id: "w", event: "Tornado Watch")
        watch.vtec = [VTEC(productClass: "O", action: .new, office: "KWNS", phenomena: "TO", significance: "A", eventNumber: 300,
                           begin: now.addingTimeInterval(-3600), end: now.addingTimeInterval(3600))]
        var oldWarning = makeAlert(event: "Severe Thunderstorm Warning", etn: 99, sent: now.addingTimeInterval(-600))
        oldWarning.vtec[0].office = "KFSD"
        var nwsCopy = WeatherAlert(id: "nws", event: "Tornado Warning")
        nwsCopy.vtec = backup[0].vtec
        var expiredAdvisory = WeatherAlert(id: "adv", event: "Wind Advisory")
        expiredAdvisory.expires = now.addingTimeInterval(-60)
        let merged = StormMonitor.mergeBackup(backup, tracked: [watch, oldWarning, nwsCopy, expiredAdvisory], now: now)
        let ids = merged.map(\.id)
        // The watch stays; a storm-based warning missing from the backup has ended; no duplicate of the tornado
        // warning; the advisory that ran out is gone.
        XCTAssertTrue(ids.contains("w"))
        XCTAssertFalse(ids.contains(oldWarning.id))
        XCTAssertFalse(ids.contains("nws"))
        XCTAssertFalse(ids.contains("adv"))
        XCTAssertEqual(merged.count, 3)
    }

    func testBackupUsedOnlyWhileNWSFails() async throws {
        let fetcher = ScriptedFetcher()
        let client = WeatherClient(fetcher: fetcher)
        var settings = AppSettings.defaults
        settings.general.limitToNearbyStates = false
        let monitor = StormMonitor(settings: settings, client: client)
        // NWS fails with a server error: the backup is fetched and used.
        fetcher.nws = .failure(503)
        fetcher.iem = try Fixture.data("iem_sbw.geojson")
        _ = await monitor.pollAlerts(now: now)
        var source = await monitor.alertSource
        XCTAssertEqual(source, StormMonitor.AlertSource.backup)
        let problem = await monitor.alertProblem
        XCTAssertEqual(problem, AlertDownloadProblem.serverError(503))
        XCTAssertEqual(fetcher.iemCalls, 1)
        let tracked = await monitor.tracker.activeEvents.map { $0.key }.sorted()
        XCTAssertEqual(tracked, ["KFGF.TO.W.0012", "KOAX.SV.W.0101"])
        // A quick retry a few seconds later doesn't download the backup again.
        _ = await monitor.pollAlerts(now: now.addingTimeInterval(5))
        XCTAssertEqual(fetcher.iemCalls, 1)
        // NWS back: the backup isn't used any more.
        fetcher.nws = .success(Data(#"{"type":"FeatureCollection","features":[]}"#.utf8))
        _ = await monitor.pollAlerts(now: now.addingTimeInterval(120))
        source = await monitor.alertSource
        XCTAssertEqual(source, StormMonitor.AlertSource.nws)
        XCTAssertEqual(fetcher.iemCalls, 1)
        let status = await monitor.status
        XCTAssertNotNil(status[StormMonitor.backupStatusName]?.lastSuccess)
    }

    func testNoInternetSkipsTheBackup() async throws {
        let fetcher = ScriptedFetcher()
        fetcher.nws = .offline
        fetcher.iem = try Fixture.data("iem_sbw.geojson")
        let monitor = StormMonitor(settings: AppSettings.defaults, client: WeatherClient(fetcher: fetcher))
        _ = await monitor.pollAlerts(now: now)
        XCTAssertEqual(fetcher.iemCalls, 0)
        let problem = await monitor.alertProblem
        XCTAssertEqual(problem, AlertDownloadProblem.noInternet)
    }

    func testRetrySoonerAfterServerErrors() {
        XCTAssertEqual(AlertRetry.delay(after: .serverError(503), failuresInARow: 1), 5)
        XCTAssertEqual(AlertRetry.delay(after: .serverError(500), failuresInARow: 2), 15)
        XCTAssertNil(AlertRetry.delay(after: .serverError(503), failuresInARow: 3))
        XCTAssertEqual(AlertRetry.delay(after: .serverNotAnswering, failuresInARow: 1), 5)
        XCTAssertNil(AlertRetry.delay(after: .serverError(404), failuresInARow: 1))
        XCTAssertNil(AlertRetry.delay(after: .noInternet, failuresInARow: 1))
        XCTAssertNil(AlertRetry.delay(after: nil, failuresInARow: 1))
    }

    func testProblemKinds() {
        XCTAssertEqual(AlertDownloadProblem(HTTPError(status: 502, url: URL(string: "https://api.weather.gov")!)), .serverError(502))
        XCTAssertEqual(AlertDownloadProblem(URLError(.notConnectedToInternet)), .noInternet)
        XCTAssertEqual(AlertDownloadProblem(URLError(.timedOut)), .serverNotAnswering)
    }

    func testMessagesSayWhatIsWrong() {
        var w = ConnectionWatch()
        let start = date("2026-06-12T22:00:00Z")
        let server = w.check(lastSuccess: start, startedAt: start, now: start.addingTimeInterval(200), minutes: 3,
                             problem: .serverError(503), onBackup: true)
        XCTAssertEqual(server?.title, "The N W S alert server isn't answering")
        XCTAssertEqual(server?.spokenText, "The N W S alert server isn't answering. Your internet is working. Ultimate Chase "
                       + "hasn't had new alerts from it for 3 minutes. Tornado, severe thunderstorm, flash flood and snow squall "
                       + "warnings are coming from the backup source, the Iowa Environmental Mesonet. New blizzard, winter storm "
                       + "and other county-wide alerts won't come in until it's back.")
        var w2 = ConnectionWatch()
        let offline = w2.check(lastSuccess: start, startedAt: start, now: start.addingTimeInterval(200), minutes: 3, problem: .noInternet)
        XCTAssertEqual(offline?.title, "No internet connection")
        XCTAssertTrue(offline?.spokenText.hasPrefix("No internet connection. Ultimate Chase hasn't") ?? false)
        for a in [server, offline] {
            XCTAssertFalse(a?.spokenText.contains("http") ?? true)
            XCTAssertFalse(a?.spokenText.contains("Storm Radio") ?? true)
        }
    }
}

/// Answers api.weather.gov and the IEM differently.
final class ScriptedFetcher: HTTPFetching, @unchecked Sendable {
    enum NWS { case success(Data), failure(Int), offline }
    var nws: NWS = .failure(500)
    var iem = Data()
    var iemCalls = 0

    func get(_ url: URL, headers: [String: String]) async throws -> Data {
        if url.host == "mesonet.agron.iastate.edu" {
            iemCalls += 1
            return iem
        }
        if url.path.hasPrefix("/alerts") {
            switch nws {
            case .success(let d): return d
            case .failure(let code): throw HTTPError(status: code, url: url)
            case .offline: throw URLError(.notConnectedToInternet)
            }
        }
        throw URLError(.notConnectedToInternet)
    }
}
