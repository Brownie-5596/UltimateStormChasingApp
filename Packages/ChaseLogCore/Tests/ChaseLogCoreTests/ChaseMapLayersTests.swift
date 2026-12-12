import XCTest
import ChaseKit
import StormRadioCore
import MapCore
@testable import ChaseLogCore

/// Spec 20 item 3: My marks and Today's chase route on the main Map.
final class ChaseMapLayersTests: XCTestCase {
    func testMarksDrawWithTheirIcons() throws {
        let t = Date(timeIntervalSince1970: 1_797_000_000)
        let marks = [ChaseMark(id: "m1", time: t, lat: 47.9, lon: -97.0, heading: 270, label: "wall cloud", note: "Lowering west"),
                     ChaseMark(id: "m2", time: t, label: "hail")]
        let json = ChaseMarksLayer.geoJSON(marks).value.compactJSON
        XCTAssertTrue(json.contains("\"m1\""))
        XCTAssertFalse(json.contains("\"m2\""), "a mark without a position isn't drawn")
        XCTAssertTrue(json.contains("uc.wallcloud"))
        let layer = ChaseMarksLayer()
        XCTAssertTrue(layer.info.id.hasPrefix("chaselog."))
        for l in layer.styleLayers(in: MapEnvironment()) { XCTAssertTrue(l.id.hasPrefix(layer.info.id), l.id) }
        let card = try XCTUnwrap(layer.card(for: MapFeature(properties: ["id": "m1", "title": "Wall Cloud", "note": "Lowering west",
                                                                         "heading": .num(270), "iconName": "uc.wallcloud"],
                                                             tap: GeoPoint(lat: 47.9, lon: -97.0), location: GeoPoint(lat: 47.9, lon: -97.0),
                                                             styleLayerID: "chaselog.marks.icon")))
        XCTAssertEqual(card.title, "Wall Cloud")
        XCTAssertEqual(card.text, "Lowering west")
        XCTAssertTrue(card.rows.contains { $0.label == "Heading" })
    }

    func testRouteIsOneThinnedLine() throws {
        let t = Date(timeIntervalSince1970: 1_797_000_000)
        let pts = (0..<5000).map { TrackPoint(time: t.addingTimeInterval(Double($0)), lat: 47 + Double($0) * 0.0001, lon: -97) }
        let b = ChaseRouteLayer.geoJSON(pts, title: "Today's chase", maxPoints: 1000)
        XCTAssertEqual(b.features.count, 1)
        let json = b.value.compactJSON
        XCTAssertTrue(json.contains("LineString"))
        XCTAssertTrue(json.contains("47.4999"), "keeps the last point")
        XCTAssertTrue(ChaseRouteLayer.geoJSON(Array(pts.prefix(1)), title: "x").isEmpty)
    }
}
