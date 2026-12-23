import XCTest
import ChaseKit
@testable import DashboardCore

/// The fixtures are files the PC tool (research/initiation-timing) really wrote: a check on December 22, 2026, one with
/// the servers out of reach, and a replay of September 14, 2026.
final class InitiationTests: XCTestCase {
    private let central = TimeZone(identifier: "America/Chicago")!

    private func item(_ name: String) throws -> InitiationTimingItem {
        let feed = try RemoteFeedClient.decode(try fixture("initiation-\(name).json"), as: InitiationTimingItem.self)
        return try XCTUnwrap(feed.items.first)
    }

    private func made(_ i: InitiationTimingItem) throws -> Date { utc(try XCTUnwrap(i.generatedAt)) }

    func testQuietDay() throws {
        let i = try item("quiet")
        let r = InitiationReading(i, now: try made(i).addingTimeInterval(12 * 60), timeZone: central)
        XCTAssertEqual(r.kind, .quiet)
        XCTAssertEqual(r.headline, "No storms expected through Wed 10:00 PM (04Z)")
        XCTAssertFalse(r.isStale)
        XCTAssertTrue(r.ageLine.hasPrefix("Checked Tue 10:"), r.ageLine)
        XCTAssertTrue(r.ageLine.hasSuffix("Z) · 12 min old"), r.ageLine)
        XCTAssertEqual(r.rows.first, .init(run: "HRRR 00Z (6:00 PM)", text: "No storm", problem: false))
    }

    func testOutOfReachIsNeverQuiet() throws {
        let i = try item("outage")
        let r = InitiationReading(i, now: try made(i), timeZone: central)
        XCTAssertEqual(r.kind, .unreadable)
        XCTAssertFalse(r.headline.contains("No storms"))
        XCTAssertTrue(r.details.contains("This doesn't mean no storms."))
        XCTAssertTrue(try XCTUnwrap(r.problems.first).contains("HRRR"))

        // Every HRRR run listed but none readable is the same thing; no run up yet is a different one.
        var j = i
        j.problems = []
        XCTAssertEqual(InitiationReading(j, now: try made(i), timeZone: central).kind, .notYet)
        j.models = [try JSONDecoder().decode(InitiationTimingItem.ModelRun.self, from: Data(#"{"model":"HRRR","run":"13Z","status":"missing"}"#.utf8))]
        let k = InitiationReading(j, now: try made(i), timeZone: central)
        XCTAssertEqual(k.kind, .unreadable)
        XCTAssertEqual(k.rows, [.init(run: "HRRR 13Z", text: "Couldn't be read", problem: true)])
    }

    func testStormsInLocalTimeWithUTC() throws {
        var i = try item("storms")
        let now = try made(i).addingTimeInterval(20 * 60)
        var r = InitiationReading(i, now: now, timeZone: central)
        XCTAssertEqual(r.kind, .storms)
        XCTAssertEqual(r.headline, "Storms expected Mon 10:00 AM to 5:30 PM (15Z to 2230Z)")
        XCTAssertEqual(r.details.first, "Most likely around 12:00 PM (17Z).")
        XCTAssertTrue(r.details.contains("4 of 4 HRRR runs have a storm."))
        XCTAssertEqual(r.rows.first, .init(run: "HRRR 13Z (8:00 AM)", text: "10:15 AM (1515Z)", problem: false))
        XCTAssertTrue(r.isStale)
        XCTAssertTrue(r.ageLine.hasPrefix("REPLAY of a past day"))
        XCTAssertNil(InitiationReading.madeAt(i, now: now))
        i.replay = false
        r = InitiationReading(i, now: now, timeZone: central)
        XCTAssertFalse(r.isStale)
        XCTAssertEqual(r.ageLine, "Checked Mon 10:00 AM (15Z) · 20 min old")
    }

    func testOldForecastsNeverLookCurrent() throws {
        var i = try item("storms")
        i.replay = nil
        let t = try made(i)
        func at(_ minutes: Double) -> InitiationReading { InitiationReading(i, now: t.addingTimeInterval(minutes * 60), timeZone: central) }
        XCTAssertFalse(at(90).isStale)
        XCTAssertTrue(at(91).isStale)
        XCTAssertTrue(at(91).ageLine.hasPrefix("OLD FORECAST"))
        XCTAssertTrue(at(13 * 60 + 1).ageLine.hasPrefix("OVER"))
        XCTAssertTrue(at(-60).isStale)                                  // made in the future: a wrong clock, not "just now"
        XCTAssertTrue(at(-60).ageLine.hasPrefix("AGE UNKNOWN"))
        XCTAssertNil(InitiationReading.madeAt(i, now: t.addingTimeInterval(-3600)))
        XCTAssertEqual(InitiationReading.madeAt(i, now: t), t)
        i.generatedAt = nil
        XCTAssertTrue(at(0).isStale)
        XCTAssertEqual(at(0).ageLine, "AGE UNKNOWN")
    }

    func testStormsFromTheStart() throws {
        var i = try item("storms")
        for k in (i.models ?? []).indices where i.models?[k].model == "HRRR" { i.models?[k].status = "already" }
        let r = InitiationReading(i, now: try made(i), timeZone: central)
        XCTAssertEqual(r.kind, .already)
        XCTAssertEqual(r.rows.first?.text, "Already there at 10:15 AM (1515Z)")
    }

    func testSummaryOnlyItemStillShows() throws {
        let i = InitiationTimingItem(target: "x", summary: "only a summary")
        let r = InitiationReading(i, now: Date(), timeZone: central)
        XCTAssertEqual(r.kind, .summaryOnly)
        XCTAssertEqual(r.headline, "only a summary")
        XCTAssertTrue(r.isStale)
    }

    func testEmbeddedPicture() throws {
        for name in ["quiet", "outage", "storms"] {
            let data = try XCTUnwrap(InitiationReading.embeddedPicture(try XCTUnwrap(try item(name).imageURL)))
            XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
            XCTAssertEqual(Array(data.suffix(8).prefix(4)), Array("IEND".utf8))     // all of it
        }
        XCTAssertNil(InitiationReading.embeddedPicture("https://example.com/a.png"))
        XCTAssertNil(InitiationReading.embeddedPicture("data:image/png;base64,%%%"))
    }
}
