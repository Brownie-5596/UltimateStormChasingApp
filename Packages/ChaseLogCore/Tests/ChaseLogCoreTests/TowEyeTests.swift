import Foundation
import XCTest
@testable import ChaseLogCore

/// Spec 21: tow-eye verdicts, the manual's words, the kinetic rope line, and the recovery log's match.
final class TowEyeTests: XCTestCase {
    let csv = """
    make,model,years,front_tow_eye,stored,front_cover,thread,notes,confidence,source,verdict,manual_says,manual_page,kinetic_rope
    Ford,F-150,2015-2020,fixed hooks,-,-,-,Use the hooks.,manual,https://example.com/f150.pdf,frame_hooks,Hooks free a stuck truck; never from the side.,p. 312 (printed 290),
    Ford,F-150,2009-2014,fixed hooks,-,-,-,,manual,https://example.com/f150-old.pdf,frame_hooks,Older hooks.,p. 250,"Kinetic rope: OK on both hooks, if fitted."
    Subaru,Outback,2020+ (2024 manual),"yes, front and rear",under floor,front right,normal,,manual,https://example.com/outback.html,pull_ok,Emergency use to free it.,Towing hook section,
    Chevrolet / GMC,Equinox / Terrain,2018+,"yes, if equipped",jack area,front,clockwise,,manual,https://example.com/eq.pdf,tow_only,Flatbed only.,p. 354,
    Ford,Escape,2020+,none in manual,-,-,-,,manual,https://example.com/escape.pdf,no_point,No eye or hooks.,p. 300,
    Toyota,Sienna,2021+,not found,-,-,-,,not checked,,,,,
    Ram,2500 / 3500,2019+,hooks,-,-,-,,manual,https://example.com/ram.pdf,Frame-Hooks,Hooks.,p. 400,
    Toyota,Camry,2018-2020,"yes, if equipped",trunk,front,normal,,manual,https://example.com/camry.pdf,not_stated,Only road towing.,p. 500,
    Toyota,Camry,2021-2024,none in manual,-,-,-,,manual,https://example.com/camry2.pdf,no_point,None.,p. 510,
    """

    var all: [TowEyeEntry] { TowEyeLookup.parse(csv) }

    func testVerdictParsingIsLenient() {
        XCTAssertEqual(TowEyeVerdict(csv: "frame_hooks"), .frameHooks)
        XCTAssertEqual(TowEyeVerdict(csv: " Frame-Hooks "), .frameHooks)
        XCTAssertEqual(TowEyeVerdict(csv: "pull ok"), .pullOK)
        XCTAssertEqual(TowEyeVerdict(csv: ""), .notStated)
        XCTAssertEqual(TowEyeVerdict(csv: "maybe"), .notStated)
        XCTAssertEqual(all.first { $0.make == "Ram" }?.verdict, .frameHooks)
        XCTAssertEqual(all.first { $0.model == "Sienna" }?.verdict, .notStated)
    }

    func testVerdictWording() {
        XCTAssertEqual(TowEyeVerdict.pullOK.title, "Yes, steady pull only")
        XCTAssertEqual(TowEyeVerdict.frameHooks.title, "Use the frame hooks, not the eye")
        XCTAssertEqual(TowEyeVerdict.towOnly.title, "No: towing or flatbed only")
        XCTAssertEqual(TowEyeVerdict.noPoint.title, "No attachment point: call a tow truck")
        XCTAssertEqual(TowEyeVerdict.notStated.title, "The manual doesn't say")
        XCTAssertTrue(TowEyeVerdict.notStated.advice.contains("strap only"))
        XCTAssertEqual(TowEyeVerdict.frameHooks.tone, .go)
        XCTAssertEqual(TowEyeVerdict.towOnly.tone, .stop)
        XCTAssertEqual(TowEyeVerdict.notStated.tone, .caution)
        // Only rated hooks get the kinetic rope by default.
        for v in TowEyeVerdict.allCases {
            XCTAssertTrue(v.defaultKineticRope.hasPrefix("Kinetic rope:"))
            XCTAssertEqual(v.defaultKineticRope.hasPrefix("Kinetic rope: OK"), v == .frameHooks, "\(v)")
        }
    }

    func testNewColumns() throws {
        let f150 = try XCTUnwrap(all.first { $0.model == "F-150" && $0.years == "2015-2020" })
        XCTAssertEqual(f150.manualSays, "Hooks free a stuck truck; never from the side.")
        XCTAssertEqual(f150.manualPage, "p. 312 (printed 290)")
        XCTAssertEqual(f150.pdfPage, 312)
        XCTAssertEqual(f150.sourceURL?.absoluteString, "https://example.com/f150.pdf#page=312")
        XCTAssertEqual(f150.kineticRope, TowEyeVerdict.frameHooks.defaultKineticRope)
        let old = try XCTUnwrap(all.first { $0.years == "2009-2014" })
        XCTAssertEqual(old.kineticRope, "Kinetic rope: OK on both hooks, if fitted.")
        let outback = try XCTUnwrap(all.first { $0.model == "Outback" })
        XCTAssertNil(outback.pdfPage)
        XCTAssertEqual(outback.sourceURL?.absoluteString, "https://example.com/outback.html")
        XCTAssertEqual(outback.verdictLine, "Yes, steady pull only (2020+ (2024 manual))")
        let sienna = try XCTUnwrap(all.first { $0.model == "Sienna" })
        XCTAssertNil(sienna.sourceURL)
        XCTAssertEqual(sienna.confidenceText, "Manual not checked")
    }

    func testYearRanges() {
        func range(_ years: String) -> ClosedRange<Int>? {
            TowEyeEntry(make: "X", model: "Y", years: years, frontTowEye: "", stored: "", frontCover: "", thread: "",
                        notes: "", confidence: "", source: "").yearRange
        }
        XCTAssertEqual(range("2015-2020"), 2015...2020)
        XCTAssertEqual(range("2017-2021 manuals"), 2017...2021)
        XCTAssertEqual(range("2018+"), 2018...9999)
        XCTAssertEqual(range("2020+ (2024 manual)"), 2020...9999)
        XCTAssertEqual(range("2017+ (2019, 2023 manuals)"), 2017...9999)
        XCTAssertEqual(range("2019+ (XA50)"), 2019...9999)
        XCTAssertEqual(range("2016 manual"), 2016...2016)
        XCTAssertNil(range(""))
        XCTAssertEqual(TowEyeLookup.modelYear("2014"), 2014)
        XCTAssertEqual(TowEyeLookup.modelYear("'08"), 2008)
        XCTAssertNil(TowEyeLookup.modelYear(""))
        XCTAssertNil(TowEyeLookup.modelYear("123"))
    }

    func testRecoveryLogMatch() {
        // No model yet: nothing (a make alone matches too much).
        XCTAssertTrue(TowEyeLookup.rows(make: "Ford", model: "", in: all).isEmpty)
        // Make + model, both generations without a year; the year picks one.
        XCTAssertEqual(TowEyeLookup.rows(make: "Ford", model: "F150", in: all).count, 2)
        XCTAssertEqual(TowEyeLookup.rows(make: "Ford", model: "F-150", year: "2012", in: all).map(\.years), ["2009-2014"])
        XCTAssertEqual(TowEyeLookup.rows(make: "ford", model: "f150", year: "17", in: all).map(\.years), ["2015-2020"])
        // A year outside every row keeps all of them rather than showing nothing.
        XCTAssertEqual(TowEyeLookup.rows(make: "Ford", model: "F-150", year: "1999", in: all).count, 2)
        // "Dodge" typed for a Ram falls back to the model alone.
        XCTAssertEqual(TowEyeLookup.rows(make: "Dodge", model: "Ram 2500", in: all).map(\.make), ["Ram"])
        XCTAssertEqual(TowEyeLookup.rows(make: "Chevy", model: "Equinox", year: "2019", in: all).first?.verdict, .towOnly)
        XCTAssertEqual(TowEyeLookup.rows(make: "GMC", model: "Terrain", in: all).count, 1)
        // Camry: the year decides between "doesn't say" and "no attachment point".
        XCTAssertEqual(TowEyeLookup.rows(make: "Toyota", model: "Camry", year: "2019", in: all).first?.verdict, .notStated)
        XCTAssertEqual(TowEyeLookup.rows(make: "Toyota", model: "Camry", year: "2022", in: all).first?.verdict, .noPoint)
        XCTAssertTrue(TowEyeLookup.rows(make: "Honda", model: "Civic", in: all).isEmpty)
    }

    /// The real table: every row has a verdict, the manual's words and a kinetic rope line, honestly sourced.
    func testRealTableHasVerdicts() throws {
        let url = guidesRoot.appendingPathComponent("recovery/tow-eye-lookup.csv")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path))
        let text = try String(contentsOf: url, encoding: .utf8)
        let records = CSVReader.records(text)
        let entries = TowEyeLookup.parse(text)
        XCTAssertEqual(records.count, entries.count)
        XCTAssertGreaterThan(entries.count, 100)
        let ids = entries.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate make/model/years rows")
        for (r, e) in zip(records, entries) {
            let raw = (r["verdict"] ?? "").trimmingCharacters(in: .whitespaces)
            XCTAssertNotNil(TowEyeVerdict(rawValue: raw), "\(e.title): verdict '\(raw)'")
            XCTAssertFalse(e.manualSays.isEmpty, "\(e.title): no manual_says")
            XCTAssertFalse((r["kinetic_rope"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty, "\(e.title): no kinetic_rope")
            XCTAssertTrue(e.kineticRope.hasPrefix("Kinetic rope:"), "\(e.title)")
            if e.verdict != .frameHooks {
                XCTAssertFalse(e.kineticRope.hasPrefix("Kinetic rope: OK"), "\(e.title): rope on a non-rated point")
            }
            XCTAssertTrue(["manual", "secondary", "not checked"].contains(e.confidence), "\(e.title): \(e.confidence)")
            if e.confidence == "not checked" {
                XCTAssertEqual(e.verdict, .notStated, "\(e.title): a verdict needs a manual")
            } else {
                XCTAssertNotNil(e.sourceURL, "\(e.title): no source link")
            }
            if e.confidence == "manual" { XCTAssertFalse(e.manualPage.isEmpty, "\(e.title): no page") }
            XCTAssertNotNil(e.yearRange, "\(e.title): years")
            XCTAssertFalse(e.manualSays.contains("http"), "\(e.title): no links in the spoken text")
        }
        // The vehicles spec 21 asks for.
        let wanted = [("Ford", "Expedition"), ("Ford", "Ranger"), ("Ford", "Maverick"), ("Ford", "F-250"),
                      ("Ford", "Lightning"), ("Chevy", "Colorado"), ("GMC", "Canyon"), ("Chevy", "Silverado 2500"),
                      ("GMC", "Sierra 3500"), ("Chevy", "Blazer"), ("Chevy", "Trailblazer"), ("Chevy", "Impala"),
                      ("Ram", "2500"), ("Ram", "3500"), ("Toyota", "4Runner"), ("Toyota", "Sequoia"),
                      ("Jeep", "Gladiator"), ("Nissan", "Titan"), ("Nissan", "Pathfinder"), ("Nissan", "Murano"),
                      ("Nissan", "Kicks"), ("Hyundai", "Kona"), ("Hyundai", "Palisade"), ("Kia", "Seltos"),
                      ("Subaru", "Impreza"), ("Subaru", "Legacy"), ("Dodge", "Charger"), ("Chrysler", "300"),
                      ("Cadillac", "Escalade"), ("Lincoln", "Navigator"), ("Tesla", "Model S"), ("Tesla", "Model X")]
        for (make, model) in wanted {
            XCTAssertFalse(TowEyeLookup.rows(make: make, model: model, in: entries).isEmpty, "missing \(make) \(model)")
        }
    }
}
