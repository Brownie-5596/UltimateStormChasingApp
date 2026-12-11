import Foundation
import XCTest
import ChaseKit
import StormRadioCore
@testable import ChaseLogCore

final class LogTests: XCTestCase {
    func testManifest() {
        let reg = ModuleRegistry([ChaseLogInfo.manifest])
        XCTAssertTrue(reg.problems.isEmpty, "\(reg.problems)")
        XCTAssertEqual(reg.sections(for: .chase).first?.id, "chase.mychase")
        XCTAssertEqual(ChaseLogInfo.manifest.jobs.first?.dataUse, JobDataUse.none)
    }

    func testSettingsDefaultsAndMerge() throws {
        var chase = ChaseSettings.defaults
        XCTAssertEqual(chase.module(ChaseLogSettings.self), .defaults)
        chase.modules["chaselog"] = .object(["autoStart": .bool(true), "homes": .array([.object(["id": .string("h"), "name": .string("Base"), "lat": .number(47), "lon": .number(-97)])])])
        let s = chase.module(ChaseLogSettings.self)
        XCTAssertTrue(s.autoStart)
        XCTAssertEqual(s.homes.first?.name, "Base")
        XCTAssertEqual(s.reportRadiusMiles, 10)
        XCTAssertTrue(s.isHome(GeoPoint(lat: 47.05, lon: -97)))
        XCTAssertFalse(s.isHome(GeoPoint(lat: 46.0, lon: -97)))
    }

    func testChaseDecodesOldFile() throws {
        let json = #"{"id":"c1","start":"2026-05-14T18:00:00Z","title":"Old","fuel":[{"id":"f","time":"2026-05-14T19:00:00Z","gallons":20,"pricePerGallon":3.5}]}"#
        let c = try JSONDecoder.chaseKit.decode(ChaseRecord.self, from: Data(json.utf8))
        XCTAssertEqual(c.title, "Old")
        XCTAssertTrue(c.isOpen)
        XCTAssertEqual(c.fuelCost, 70, accuracy: 0.001)
        XCTAssertTrue(c.journal.isEmpty)
        let m = try JSONDecoder.chaseKit.decode(ChaseMark.self, from: Data(#"{"time":"2026-05-14T18:00:05Z","source":"flic"}"#.utf8))
        XCTAssertEqual(m.source, .other)
    }

    func testStoreRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chaselog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ChaseLogStore(root: dir)
        var c = ChaseRecord(title: "Store test", start: t0)
        c.kestrel.append(KestrelReading(time: t0, tempF: 85))
        store.save(c)
        XCTAssertEqual(store.loadChases().first?.kestrel.first?.tempF, 85)
        store.saveMarks([ChaseMark(time: t0.addingTimeInterval(5), label: "tornado"), ChaseMark(time: t0)])
        XCTAssertEqual(store.loadMarks().map(\.label), [nil, "tornado"])
        XCTAssertEqual(store.loadGear().count, GearItem.starterKit.count)
        var st = ChaseLogState()
        st.suppressAutoStart = true
        store.saveState(st)
        XCTAssertTrue(store.loadState().suppressAutoStart)
        store.append(SignalSample(time: t0, device: "iPad", interface: "wifi", expensive: true, dataWorked: true, latencyMs: 80))
        store.append(SignalSample(time: t0.addingTimeInterval(60), device: "iPad", interface: "wifi", dataWorked: false))
        XCTAssertEqual(store.signal(from: t0, to: t0.addingTimeInterval(120)).count, 2)
        let added = store.importSignal([SignalSample(time: t0, device: "iPad", interface: "wifi", dataWorked: true),
                                        SignalSample(time: t0.addingTimeInterval(30), device: "iPhone", interface: "cellular", radio: "LTE", dataWorked: true)])
        XCTAssertEqual(added, 1)
        XCTAssertEqual(store.signal(from: t0, to: t0.addingTimeInterval(120)).map(\.device), ["iPad", "iPhone", "iPad"])
        let name = try XCTUnwrap(store.savePhoto(Data([1, 2, 3]), time: t0))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.photoURL(name).path))
        store.delete(c)
        XCTAssertTrue(store.loadChases().isEmpty)
    }

    func testSignalSampling() {
        let a = GeoPoint(lat: 47, lon: -97)
        let b = GeoPoint(lat: 47.01, lon: -97) // 0.69 mi
        XCTAssertTrue(SignalLog.shouldSample(lastTime: nil, lastPoint: nil, now: t0, here: a, everyMiles: 0.4, everyMinutes: 5, saving: false))
        XCTAssertFalse(SignalLog.shouldSample(lastTime: t0, lastPoint: a, now: t0.addingTimeInterval(10), here: b, everyMiles: 0.4, everyMinutes: 5, saving: false))
        XCTAssertTrue(SignalLog.shouldSample(lastTime: t0, lastPoint: a, now: t0.addingTimeInterval(40), here: b, everyMiles: 0.4, everyMinutes: 5, saving: false))
        XCTAssertFalse(SignalLog.shouldSample(lastTime: t0, lastPoint: a, now: t0.addingTimeInterval(40), here: b, everyMiles: 0.4, everyMinutes: 5, saving: true))
        XCTAssertTrue(SignalLog.shouldSample(lastTime: t0, lastPoint: a, now: t0.addingTimeInterval(301), here: a, everyMiles: 0.4, everyMinutes: 5, saving: false))
        XCTAssertEqual(SignalLog.radioName("CTRadioAccessTechnologyNRNSA"), "5G NSA")
        XCTAssertEqual(SignalLog.radioName("CTRadioAccessTechnologyLTE"), "LTE")
        XCTAssertNil(SignalLog.radioName(nil))
        XCTAssertEqual(SignalLog.workedPercent([SignalSample(time: t0, device: "x", interface: "wifi", dataWorked: true),
                                                SignalSample(time: t0, device: "y", interface: "wifi", dataWorked: false)]), 50)
    }

    func testExportBundle() throws {
        let track = drive(minutes: 60)
        var chase = ChaseRecord(title: "Pierce County tornado", start: t0, end: t0.addingTimeInterval(3600), timeZoneID: "America/Chicago")
        chase.journal.target = "Triple point near Devils Lake"
        chase.fuel = [FuelFill(time: t0, gallons: 20, pricePerGallon: 3)]
        chase.kestrel = [KestrelReading(time: t0, tempF: 75, dewpointF: 65)]
        WarningArchive.record([("K", warning("a", shape: box(lat: 47, lon: -96.8, half: 0.5), sent: t0, expires: t0.addingTimeInterval(3600)))],
                              into: &chase.warnings, now: t0)
        chase.warnings[0].lastSeen = t0.addingTimeInterval(3600)
        let marks = [ChaseMark(time: t0.addingTimeInterval(600), lat: 47, lon: -96.8, heading: 90, label: "tornado", note: "rope out", source: .key),
                     ChaseMark(time: t0.addingTimeInterval(7200), label: "after")]
        let b = ChaseExporter.export(chase: chase, track: track, marks: marks, recoveries: [], signal: nil, homes: [], app: "Ultimate Chase test", now: t0.addingTimeInterval(9000))
        XCTAssertEqual(b.export.marks.count, 1)
        XCTAssertEqual(b.export.marks[0].label, "tornado")
        XCTAssertEqual(b.extras.utcOffsetSeconds, -5 * 3600)
        XCTAssertFalse(b.extras.summary.warningsInside.isEmpty)
        let data = try ExportKit.json(b.export)
        let back = try ExportKit.decode(data)
        let extras = try XCTUnwrap(back.extras["chaselog"]).decode(ChaseLogExtras.self)
        XCTAssertEqual(extras.chase.journal.target, "Triple point near Devils Lake")
        XCTAssertEqual(extras.marks.first?.source, .key)
        let files = ChaseExporter.csvFiles(b)
        XCTAssertEqual(files.map(\.suffix), ["track", "marks", "warnings", "reports", "costs", "kestrel", "journal"])
        XCTAssertTrue(files[1].text.hasPrefix("time,lat,lon,heading_deg,label,note,id,source"))
        XCTAssertTrue(files[4].text.contains("fuel,60.00"))
        XCTAssertTrue(ExportKit.gpx(b.export).contains("<name>tornado</name>"))
        // Season
        var ended = chase
        ended.summary = b.extras.summary
        let totals = Season.totals(year: Calendar(identifier: .gregorian).component(.year, from: t0), chases: [ended], marks: marks, recoveries: [],
                                   timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(totals.chases, 1)
        XCTAssertEqual(totals.miles, 60, accuracy: 0.5)
        XCTAssertEqual(totals.fuelPerMile ?? 0, 1.0, accuracy: 0.02)
        let season = ChaseExporter.season(year: totals.year, totals: totals, chases: [b.export], app: "test")
        let gpx = ChaseExporter.seasonGPX(season)
        XCTAssertTrue(gpx.contains("<trk><name>Pierce County tornado</name>"))
        XCTAssertTrue(ChaseExporter.seasonCSV([ended]).contains("Triple point near Devils Lake"))
        XCTAssertFalse(Season.heat([track]).isEmpty)
        XCTAssertGreaterThan(Season.thinRoute(track).count, 100)
        // The saved route keeps the season map working without the track files.
        XCTAssertGreaterThan(ended.summary!.route.count, 50)
        let fromRoutes = Season.heat(routes: [ended.summary!.route])
        XCTAssertEqual(fromRoutes.map(\.count).reduce(0, +), 60, accuracy: 3)
    }

    func testAchievements() {
        var c1 = ChaseRecord(title: "a", start: t0, end: t0.addingTimeInterval(3600))
        c1.tornadoCount = 2
        c1.largestHailInches = 2.0
        c1.summary = ChaseSummary(start: t0, end: t0.addingTimeInterval(3600), miles: 600, states: ["ND", "MN"])
        let marks = [ChaseMark(time: t0.addingTimeInterval(100), label: "sprite")]
        let list = Achievements.evaluate(.init(chases: [c1], marks: marks, recoveries: [RecoveryRecord(start: t0, outcome: .freed)],
                                               timeZone: TimeZone(identifier: "UTC")!), now: t0)
        func a(_ id: String) -> Achievement { list.first { $0.id == id }! }
        XCTAssertTrue(a("tornado-first").unlocked)
        XCTAssertTrue(a("tornado-2026").unlocked)
        XCTAssertTrue(a("hail-2").unlocked)
        XCTAssertFalse(a("hail-baseball").unlocked)
        XCTAssertTrue(a("sprite").unlocked)
        XCTAssertTrue(a("long-day").unlocked)
        XCTAssertFalse(a("miles-10000").unlocked)
        XCTAssertEqual(a("miles-1000").progressText, "600 of 1,000 miles")
        XCTAssertTrue(a("recovery-1").unlocked)
        XCTAssertEqual(Set(list.map(\.id)).count, list.count, "ids must be unique")
    }

    func testFormat() {
        XCTAssertEqual(Fmt.thousands(10000), "10,000")
        XCTAssertEqual(Fmt.thousands(999), "999")
        XCTAssertEqual(Fmt.number(1.75), "1.75")
        XCTAssertEqual(Fmt.number(2.0), "2")
        XCTAssertEqual(Fmt.money(3.5), "$3.50")
    }
}
