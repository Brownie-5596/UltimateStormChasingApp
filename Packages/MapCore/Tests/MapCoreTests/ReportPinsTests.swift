import XCTest
import ChaseKit
import StormRadioCore
@testable import MapCore

final class ReportPinsTests: XCTestCase {
    private let now = Date()

    private func report(_ id: String, _ category: ReportCategory, _ type: String, _ magnitude: Double?, unit: String? = nil,
                        source: ReportSource = .nwsLSR, hoursAgo: Double = 1) -> StormReport {
        StormReport(id: id, source: source, category: category, typeText: type, magnitude: magnitude, unit: unit, place: "5 S Harlan",
                    county: "Shelby", state: "IA", point: GeoPoint(lat: 41.58, lon: -95.34), eventTime: now.addingTimeInterval(-hoursAgo * 3600),
                    office: "OAX")
    }

    func testAmountsUnderThePin() {
        XCTAssertEqual(report("a", .snow, "snow", 5.4, unit: "Inch").pinAmount, "5.4\"")
        XCTAssertEqual(report("b", .windGust, "non-thunderstorm wind gust", 45, unit: "MPH").pinAmount, "45 mph")
        XCTAssertEqual(report("c", .hail, "hail", 1.75, unit: "Inch").pinAmount, "1.75\"")
        XCTAssertEqual(report("d", .snow, "blizzard", 0.25, unit: "Mile").pinAmount, "0.25 mi vis")
        XCTAssertEqual(report("e", .snow, "snow", 0.0001, unit: "Inch").pinAmount, "T")
        XCTAssertNil(report("f", .tornado, "tornado", nil).pinAmount)
    }

    func testWinterTypesHaveTheirOwnColors() {
        let colors = ["snow", "freezing rain", "sleet", "blizzard"].map { ReportPinColor.color(report($0, .snow, $0, nil)) }
        XCTAssertEqual(Set(colors).count, 4)
        XCTAssertEqual(ReportPinColor.color(report("i", .snow, "ice storm", nil)), ReportPinColor.ice)
    }

    func testOldReportsStayWhenAskedAndAreMarked() throws {
        let r = report("old", .windGust, "non-thunderstorm wind gust", 45, unit: "MPH", hoursAgo: 5)
        XCTAssertEqual(ReportsLayer.geoJSON([r], now: now).features.count, 0)
        let p = try XCTUnwrap(ReportsLayer.geoJSON([r], maxAgeHours: 24, now: now).features.first?["properties"])
        XCTAssertEqual(p["short"]?.stringValue, "45 mph")
        XCTAssertEqual(p["old"], .bool(true))
        XCTAssertEqual(p["official"], .bool(true))
    }

    func testMergeKeepsEachReportOnce() {
        let a = report("a", .snow, "snow", 2), b = report("b", .snow, "snow", 3, source: .mping, hoursAgo: 0.5)
        let old = report("c", .snow, "snow", 3, hoursAgo: 30)
        XCTAssertEqual(MapReportStore.merged([a, old], [a, b], hours: 24, now: now).map(\.id), ["b", "a"])
    }

    func testTappedPinHasACard() {
        MapReportStore.shared.set([report("tap", .snow, "snow", 5.4, unit: "Inch")])
        let f = MapFeature(properties: ["id": "tap"], featureID: nil, tap: GeoPoint(lat: 41.58, lon: -95.34), location: nil,
                           styleLayerID: "map.reports.dot")
        XCTAssertEqual(ReportsLayer().card(for: f)?.subtitle, "5 S Harlan, Shelby County, IA")
    }

    func testReportsComeBeforeSpottersAndCounties() {
        func card(_ layer: String) -> MapDetailCard { MapDetailCard(id: layer, title: layer, systemImage: "circle", layerID: layer) }
        let order = MapTapOrder.sorted([card(MapEngineInfo.counties), card(MapEngineInfo.chasers), card("roads.closures"), card(MapEngineInfo.reports)])
        XCTAssertEqual(order.map(\.layerID), [MapEngineInfo.reports, "roads.closures", MapEngineInfo.chasers, MapEngineInfo.counties])
    }
}
