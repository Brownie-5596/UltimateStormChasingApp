import XCTest
import StormRadioCore
import ChaseKit
@testable import ChaseLogCore

/// Spec 20 item 6: nearest station from `/points` → `observationStations`, with a METAR backup.
final class NearestStationTests: XCTestCase {
    func testObservationStationsLink() throws {
        let points = Data(#"{"properties":{"observationStations":"https://api.weather.gov/gridpoints/FGF/93,106/stations"}}"#.utf8)
        XCTAssertEqual(try ObservationParser.observationStationsURL(points).absoluteString,
                       "https://api.weather.gov/gridpoints/FGF/93,106/stations")
        XCTAssertThrowsError(try ObservationParser.observationStationsURL(Data(#"{"properties":{}}"#.utf8)))
    }

    func testNearestMetar() throws {
        let you = GeoPoint(lat: 47.84, lon: -96.62)
        let o = try MetarParser.nearest(try fixture("metar.json"), to: you)
        XCTAssertEqual(o.stationID, "KCKN")
        XCTAssertEqual(o.stationName, "Crookston Muni, MN")
        XCTAssertEqual(o.tempF!, 27.3, accuracy: 0.1)
        XCTAssertEqual(o.windMph!, 19.6, accuracy: 0.1)
        XCTAssertEqual(o.windFromDegrees, 290)
        XCTAssertEqual(o.pressureInHg!, 29.63, accuracy: 0.01)
        XCTAssertNotNil(o.windChillF)
        XCTAssertNotNil(o.time)
        // Variable wind comes as text.
        let vrb = Data(#"[{"icaoId":"KAAA","temp":1,"wdir":"VRB","wspd":3,"lat":47,"lon":-97,"obsTime":1797107700}]"#.utf8)
        XCTAssertNil(try MetarParser.nearest(vrb, to: you).windFromDegrees)
        XCTAssertThrowsError(try MetarParser.nearest(Data("[]".utf8), to: you)) { e in
            XCTAssertEqual(e as? ObservationError, .noData)
        }
        XCTAssertTrue(MetarParser.url(near: you).absoluteString.hasPrefix("https://aviationweather.gov/api/data/metar?bbox=46.84,-98.02,48.84,-95.22"))
    }

    func testPlainErrorsAndSummary() {
        XCTAssertEqual(ObservationError.http(503).localizedDescription,
                       "The weather service didn't answer (error 503). Try again in a minute.")
        var o = StationObservation(stationID: "KGFK", stationName: "Grand Forks International Airport",
                                   time: Date(timeIntervalSince1970: 1_797_107_700), tempF: 12.2, windMph: 18.4, gustMph: 27)
        o.lat = 47.95
        o.lon = -97.18
        let text = StationText.summary(o, from: GeoPoint(lat: 47.90, lon: -97.10), timeZone: TimeZone(identifier: "America/Chicago")!)
        XCTAssertTrue(text.hasPrefix("Grand Forks International Airport (KGFK), 5 mi NW of you, at "), text)
        XCTAssertTrue(text.hasSuffix(": 12°F, wind 18 gusting 27 mph."), text)
        XCTAssertFalse(text.contains("°F °F"))
        o.windMph = 0
        o.gustMph = nil
        XCTAssertTrue(StationText.summary(o, from: nil).hasSuffix("12°F, wind calm."))
    }
}

/// Which station the wind chill uses, and what survives a restart (spec 24, lane 1A-2).
final class WinterCheckTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_990_000)

    private func obs(_ id: String, minutesOld: Double?, temp: Double? = -5, wind: Double? = 20) -> StationObservation {
        StationObservation(stationID: id, time: minutesOld.map { now.addingTimeInterval(-$0 * 60) }, tempF: temp, windMph: wind)
    }

    func testChoosesTheNearestRecentStationWithWind() {
        func pick(_ l: [StationObservation]) -> String? { ObservationChooser.best(l, now: now)?.stationID }
        XCTAssertEqual(pick([obs("A", minutesOld: 30), obs("B", minutesOld: 5)]), "A")
        XCTAssertEqual(pick([obs("A", minutesOld: 400), obs("B", minutesOld: 50)]), "B", "a dead station is passed over")
        XCTAssertEqual(pick([obs("A", minutesOld: 10, wind: nil), obs("B", minutesOld: 50)]), "B", "no wind sensor")
        XCTAssertEqual(pick([obs("A", minutesOld: 10, temp: nil), obs("B", minutesOld: 10, wind: nil)]), "B")
        XCTAssertEqual(pick([obs("A", minutesOld: 900), obs("B", minutesOld: 300)]), "B", "all old: the newest")
        XCTAssertEqual(pick([obs("A", minutesOld: nil)]), "A")
        XCTAssertNil(pick([obs("A", minutesOld: 5, temp: nil)]))
        XCTAssertTrue(ObservationChooser.isComplete(obs("A", minutesOld: 5, wind: 0), now: now), "calm is a report")
    }

    func testAgeAndMissingWindAreSaid() {
        XCTAssertEqual(ObservationChooser.age(obs("A", minutesOld: 12), now: now).text, "Reported 12 min ago.")
        let old = ObservationChooser.age(obs("A", minutesOld: 300), now: now)
        XCTAssertTrue(old.old)
        XCTAssertTrue(old.text.contains("5 hr ago"), old.text)
        XCTAssertTrue(StationText.summary(obs("A", minutesOld: 5, wind: nil), from: nil).hasSuffix("-5°F, wind not reported."))
    }

    func testPlanWithoutATemperature() {
        let p = OutsidePlan(defaultMinutes: 20)
        XCTAssertEqual(p.warmUpMinutes, 20)
        XCTAssertNil(p.headsUpMinutes)
    }

    func testMarkPositionText() {
        var m = ChaseMark(time: now)
        XCTAssertNil(m.positionText)
        m.locate(TrackPoint(time: now.addingTimeInterval(-240), lat: 47, lon: -97, accuracy: 80))
        XCTAssertEqual(m.positionText, "47.0000, -97.0000 · ±80 m · position from 4 min earlier")
        m.locate(TrackPoint(time: now, lat: 47, lon: -97, accuracy: 5))
        XCTAssertEqual(m.positionText, "47.0000, -97.0000")
    }

    private func tempStore() -> (URL, ChaseLogStore) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chaselog-\(UUID().uuidString)")
        return (dir, ChaseLogStore(root: dir))
    }

    private func asideFiles(_ dir: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains(".unreadable-") }
    }

    func testEverythingSurvivesARestart() {
        let (dir, store) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        store.save(ChaseRecord(title: "Blizzard", start: now))
        store.saveMarks([ChaseMark(time: now, label: "snow band")])
        var r = RecoveryRecord(start: now, lat: 47, lon: -97, place: "Cass County")
        r.gearUse = [GearUse(gearID: "g", pulls: 2)]
        store.saveRecoveries([r])
        var st = ChaseLogState()
        st.outsideSince = now          // started with nothing entered
        store.saveState(st)
        let again = ChaseLogStore(root: dir)
        XCTAssertEqual(again.loadChases().map(\.title), ["Blizzard"])
        XCTAssertTrue(again.loadChases()[0].isOpen)
        XCTAssertEqual(again.loadMarks().map(\.label), ["snow band"])
        XCTAssertTrue(again.loadRecoveries()[0].isRunning)
        XCTAssertEqual(again.loadRecoveries()[0].gearUse.first?.pulls, 2)
        XCTAssertEqual(again.loadState().outsideSince, now)
        XCTAssertNil(again.loadState().outsideWindChillF)
    }

    /// One bad entry used to empty the list, and the next save then wiped the file.
    func testABadEntryNeverLosesTheRest() throws {
        let (dir, store) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("marks.json")
        try Data(#"[{"time":"2026-12-22T18:00:05Z","label":"whiteout"},{"label":"no time"}]"#.utf8).write(to: file)
        var marks = store.loadMarks()
        XCTAssertEqual(marks.map(\.label), ["whiteout"])
        XCTAssertTrue(try asideFiles(dir).isEmpty)
        marks.append(ChaseMark(time: now, label: "new"))
        store.saveMarks(marks)
        XCTAssertEqual(ChaseLogStore(root: dir).loadMarks().count, 2)
        let kept = try XCTUnwrap(try asideFiles(dir).first)
        XCTAssertTrue(try String(contentsOf: kept, encoding: .utf8).contains("no time"))
        store.saveMarks(marks)
        XCTAssertEqual(try asideFiles(dir).count, 1, "set aside once")
    }

    func testAnUnreadableFileIsSetAsideNotOverwritten() throws {
        let (dir, store) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("[{\"id\": cut off".utf8).write(to: dir.appendingPathComponent("recoveries.json"))
        XCTAssertTrue(store.loadRecoveries().isEmpty)
        store.saveRecoveries([RecoveryRecord(start: now)])
        XCTAssertEqual(store.loadRecoveries().count, 1)
        XCTAssertTrue(try String(contentsOf: try XCTUnwrap(try asideFiles(dir).first), encoding: .utf8).contains("cut off"))
    }
}
