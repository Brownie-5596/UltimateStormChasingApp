import XCTest
import StormRadioCore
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
