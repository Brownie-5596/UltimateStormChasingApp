import XCTest
@testable import StormRadioCore

final class WeatherStoryTests: XCTestCase {
    private let now = WxDate.iso("2026-12-23T18:00:00Z")!

    private let json = #"""
    {"stories":[
     {"officeId":"DMX","startTime":"2026-12-22T21:00:00+00:00","endTime":"2026-12-24T14:00:00+00:00","updateTime":"2026-12-23T17:30:00+00:00","title":"Snow Timing","description":"Heaviest until noon. ","altText":"Map","priority":false,"order":2,"download":"https://api.weather.gov/offices/DMX/weatherstories/download/aaa"},
     {"officeId":"DMX","startTime":"2026-12-22T21:00:00+00:00","endTime":null,"updateTime":"2026-12-23T10:00:00+00:00","title":null,"description":null,"altText":null,"order":1,"download":"https://api.weather.gov/offices/DMX/weatherstories/download/bbb"},
     {"officeId":"DMX","endTime":"2026-12-23T17:00:00+00:00","updateTime":"2026-12-23T10:00:00+00:00","title":"Over","download":"https://api.weather.gov/x/ccc"},
     {"officeId":"DMX","updateTime":"2026-12-23T10:00:00+00:00","title":"No picture","download":null}, null]}
    """#

    func testParse() throws {
        let s = try WeatherStories.parse(Data(json.utf8), office: "KDMX", now: now)
        XCTAssertEqual(s.map(\.title), ["Weather story", "Snow Timing"])
        XCTAssertEqual(s.last?.spoken, "Snow Timing. Heaviest until noon.")
        XCTAssertEqual(s.last?.officeName, "Des Moines")
        XCTAssertEqual(WeatherStories.url("KDMX").absoluteString, "https://api.weather.gov/offices/DMX/weatherstories")
        XCTAssertThrowsError(try WeatherStories.parse(Data(#"{"status":503}"#.utf8), office: "DMX", now: now))
    }

    func testOnlyRealNewsIsNew() throws {
        var s = try WeatherStories.parse(Data(json.utf8), office: "DMX", now: now)
        XCTAssertTrue(WeatherStories.fresh(s, seen: [], knownOffices: [], at: now).isEmpty, "first look at an office")
        XCTAssertEqual(WeatherStories.fresh(s, seen: [], knownOffices: ["DMX"], at: now).map(\.title), ["Snow Timing"], "the other is 8 hours old")
        let seen = Set(s.map(\.id))
        XCTAssertTrue(WeatherStories.fresh(s, seen: seen, knownOffices: ["DMX"], at: now).isEmpty)
        s[1].updated = now
        XCTAssertEqual(WeatherStories.fresh(s, seen: seen, knownOffices: ["DMX"], at: now).count, 1, "updated")
    }

    func testOldSettingsGetTheNewSwitches() throws {
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: SettingsIO.encode(.defaults)) as? [String: Any])
        var g = o["general"] as! [String: Any], f = g["officeFeed"] as! [String: Any]
        f["graphics"] = nil; f["graphicsNotify"] = nil; f["pollSeconds"] = 300
        g["officeFeed"] = f; o["general"] = g
        let s = try SettingsIO.decode(JSONSerialization.data(withJSONObject: o)).general.officeFeed
        XCTAssertTrue(s.graphics && s.graphicsNotify && s.pollSeconds == 300)
    }
}
