import XCTest
@testable import StormRadioCore

final class ScannerTalkTests: XCTestCase {
    func testCleaningStreamTitles() {
        XCTAssertEqual(ScannerMetadata.clean("1234567 - OKC PD Dispatch")?.text, "OKC PD Dispatch · radio 1234567")
        XCTAssertEqual(ScannerMetadata.clean("OKC PD Dispatch - 1234567")?.text, "OKC PD Dispatch · radio 1234567")
        XCTAssertEqual(ScannerMetadata.clean("ID 1234567 | Cleveland Co SO")?.text, "Cleveland Co SO · radio 1234567")
        XCTAssertEqual(ScannerMetadata.clean("TO: OKC PD DISP FROM: 1234567"), TalkLabel(talkgroup: "OKC PD DISP", radio: "1234567"))
        XCTAssertEqual(ScannerMetadata.clean("to:Norman FD Tac 2")?.text, "Norman FD Tac 2")
        XCTAssertEqual(ScannerMetadata.clean("  Norman   Fire  ")?.text, "Norman Fire")
        XCTAssertEqual(ScannerMetadata.clean("Fire Dispatch - Tac 2")?.text, "Fire Dispatch - Tac 2", "no IDs: kept whole")
        XCTAssertEqual(ScannerMetadata.clean("154.4300 Norman Fire")?.text, "154.4300 Norman Fire")
        XCTAssertEqual(ScannerMetadata.clean("Idabel PD")?.text, "Idabel PD", "not mistaken for an ID prefix")
        XCTAssertNil(ScannerMetadata.clean("Scanning..."))
        XCTAssertNil(ScannerMetadata.clean("Scanning... - "))
        XCTAssertNil(ScannerMetadata.clean(" - "))
        XCTAssertNil(ScannerMetadata.clean(""))
        XCTAssertNil(ScannerMetadata.clean("Norman Police / Fire", feedName: "Norman Police/Fire"), "just the feed's own name")
        XCTAssertNil(ScannerMetadata.clean("Norman PD - Scanning...", feedName: "Norman PD"))
        XCTAssertEqual(ScannerMetadata.clean("Norman PD - OPD Dispatch", feedName: "Norman PD")?.text, "OPD Dispatch")
        XCTAssertEqual(ScannerMetadata.clean("Scanning... | Cleveland Co SO")?.text, "Cleveland Co SO")
    }

    func testTransmissionsWithLateTags() {
        var t = TalkTracker()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        // A transmission starts; its tag arrives two seconds in.
        XCTAssertTrue(t.talking(true, feedID: "a", feedName: "Norman PD", at: t0))
        XCTAssertFalse(t.talking(true, feedID: "a", feedName: "Norman PD", at: t0.addingTimeInterval(0.5)), "already open")
        XCTAssertNil(t.entries[0].detail)
        XCTAssertTrue(t.label("OPD Dispatch", feedID: "a", feedName: "Norman PD", at: t0.addingTimeInterval(2)))
        XCTAssertEqual(t.entries[0].detail, "OPD Dispatch")
        // It ends (quiet detected 1.5 s after the last loud audio).
        XCTAssertTrue(t.talking(false, feedID: "a", feedName: "Norman PD", at: t0.addingTimeInterval(6.5), lastTalk: t0.addingTimeInterval(5)))
        XCTAssertEqual(t.entries[0].duration, 5)
        XCTAssertEqual(t.entries.count, 1)

        // A short one whose tag only shows up after it ended.
        let t1 = t0.addingTimeInterval(30)
        t.talking(true, feedID: "a", feedName: "Norman PD", at: t1)
        XCTAssertEqual(t.entries[0].detail, "OPD Dispatch", "starts with the last known tag")
        t.talking(false, feedID: "a", feedName: "Norman PD", at: t1.addingTimeInterval(3), lastTalk: t1.addingTimeInterval(1.5))
        XCTAssertTrue(t.label("OPD Car to Car", feedID: "a", feedName: "Norman PD", at: t1.addingTimeInterval(4)))
        XCTAssertEqual(t.entries.count, 2)
        XCTAssertEqual(t.entries[0].detail, "OPD Car to Car")

        // A tag long after anything was heard is its own entry.
        t.label("OPD Dispatch", feedID: "a", feedName: "Norman PD", at: t1.addingTimeInterval(60))
        XCTAssertEqual(t.entries.count, 3)
        XCTAssertEqual(t.entries[0].duration, 0)
    }

    func testNoiseAndUnmeasuredFeeds() {
        var t = TalkTracker()
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        // A blip of static: dropped.
        t.talking(true, feedID: "b", feedName: "Cleveland Co SO", at: t0)
        t.talking(false, feedID: "b", feedName: "Cleveland Co SO", at: t0.addingTimeInterval(1.6), lastTalk: t0.addingTimeInterval(0.1))
        XCTAssertTrue(t.entries.isEmpty)

        // A feed whose audio can't be measured: each new tag is traffic; "Scanning..." (nil) in between.
        XCTAssertTrue(t.label("SO Dispatch", feedID: "c", feedName: "Moore PD", at: t0))
        XCTAssertFalse(t.label("SO Dispatch", feedID: "c", feedName: "Moore PD", at: t0.addingTimeInterval(1)), "same tag again")
        XCTAssertFalse(t.label(nil, feedID: "c", feedName: "Moore PD", at: t0.addingTimeInterval(9)))
        XCTAssertTrue(t.label("SO Dispatch", feedID: "c", feedName: "Moore PD", at: t0.addingTimeInterval(20)), "a new call")
        XCTAssertEqual(t.entries.count, 2)

        // Removing a feed closes what it had open.
        t.talking(true, feedID: "d", feedName: "EMSA", at: t0.addingTimeInterval(30))
        XCTAssertTrue(t.ended(feedID: "d", at: t0.addingTimeInterval(32)))
        XCTAssertEqual(t.entries[0].durationText, "2 s")
        XCTAssertNil(t.label(feedID: "d"))

        // The log keeps the newest entries.
        var big = TalkTracker()
        big.maxEntries = 3
        for i in 0..<5 { big.label("TG \(i)", feedID: "x", feedName: "X", at: t0.addingTimeInterval(Double(i) * 100)) }
        XCTAssertEqual(big.entries.map { $0.detail }, ["TG 4", "TG 3", "TG 2"])
    }

    func testAgoText() {
        let t0 = Date(timeIntervalSince1970: 3_000_000)
        let e = TalkEntry(feedID: "a", feedName: "A", start: t0, end: t0.addingTimeInterval(4))
        XCTAssertEqual(e.agoText(now: t0.addingTimeInterval(6)), "just now")
        XCTAssertEqual(e.agoText(now: t0.addingTimeInterval(20)), "16 s ago")
        XCTAssertEqual(e.agoText(now: t0.addingTimeInterval(200)), "3 min ago")
        XCTAssertEqual(TalkEntry(feedID: "a", feedName: "A", start: t0).agoText(now: t0.addingTimeInterval(100)), "just now", "still on the air")
    }
}
