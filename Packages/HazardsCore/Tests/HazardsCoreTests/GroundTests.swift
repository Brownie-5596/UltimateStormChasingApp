import XCTest
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore
@testable import HazardsCore

final class GroundTests: XCTestCase {
    let here = GeoPoint(lat: 47.2, lon: -97.2)
    let june = Date(timeIntervalSince1970: 1_781_600_000)     // 2026-06-16
    let december = Date(timeIntervalSince1970: 1_798_000_000) // 2026-12-23
    let soft = GroundInfo(state: .soft, rainShare: 1, why: "test")

    func fixture(_ n: String) throws -> Data { try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(n)", withExtension: nil))) }
    func file() throws -> GroundFile { try GroundFile(data: fixture("hazards-test-ahead.json")) }

    func rain(_ h1: Float?, _ h24: Float?, _ h48: Float?, _ h72: Float?, at: Date, around p: GeoPoint? = nil, week: Float? = 0) -> RainGrid {
        let b = GridBox(around: p ?? here, lonDegrees: 3, latDegrees: 2.4, step: 0.03), n = b.cols * b.rows
        return RainGrid(box: b, validAt: at, inches: [1: .init(repeating: h1, count: n), 24: .init(repeating: h24, count: n), 48: .init(repeating: h48, count: n), 72: .init(repeating: h72, count: n)],
                        week: week.map { WeekRain(ends: at.addingTimeInterval(-20 * 3600), fetched: at, inches: .init(repeating: $0, count: n)) })
    }

    /// A north-south gravel road through `here`.
    func gravel(_ cls: Int = 1) throws -> SurfaceIndex {
        let o: [String: Any] = ["format": SurfaceIndex.formatName, "version": 1, "state": "ND", "dataVersion": "x", "classes": RoadClass.pipelineOrder.map(\.rawValue), "cls": [cls], "n": [2],
                                "lat": [4_700_000, 50_000], "lon": [-9_720_000, 0]]
        return try SurfaceIndex(data: JSONSerialization.data(withJSONObject: o))
    }

    func store(_ s: HazardsSettings = .defaults, obs: [RoadOb] = [], roads: SurfaceIndex? = nil, files: Bool = true, routes: Set<String> = []) throws -> GroundStore {
        let g = GroundStore(settings: { s }, obs: { obs }, surfaces: { _ in roads }, routes: { _ in routes })
        if files { g.setFiles([try file()]) }
        return g
    }

    func drive(_ p: GeoPoint? = nil, heading: Double = 0, mph: Double = 55) -> AheadContext { AheadContext(position: p ?? here, heading: heading, speedMPH: mph) }

    // MARK: Downloaded file

    func testFile() throws {
        let f = try file()
        XCTAssertEqual(f.state, "ND")
        XCTAssertEqual(f.soil(at: GeoPoint(lat: 47.9, lon: -97.9)), Soil(clay: 0, drainage: 0))
        XCTAssertEqual(f.soil(at: GeoPoint(lat: 47.9, lon: -96.1)), Soil(clay: 3, drainage: 2))
        XCTAssertNil(f.soil(at: GeoPoint(lat: 47.2, lon: -97.9)), "no soil data isn't sandy soil")
        XCTAssertNil(f.soil(at: GeoPoint(lat: 40, lon: -97)))
        let c = f.crossings(near: here, miles: 1)
        XCTAssertEqual(c.map(\.road), ["1st Street"])
        XCTAssertTrue(c[0].ford && c[0].surface == .gravel && !c[0].intermittent)
        XCTAssertEqual(f.deer(at: GeoPoint(lat: 47.35, lon: -97.2), heading: 0), 2)
        XCTAssertEqual(f.deer(at: GeoPoint(lat: 47.45, lon: -97.2), heading: 180), 1)
        XCTAssertEqual(f.deer(at: GeoPoint(lat: 47.35, lon: -97.2), heading: 90), 0, "a road you're crossing doesn't count")
        XCTAssertEqual(f.deer(at: here, heading: 0), 0)
        XCTAssertThrowsError(try GroundFile(data: Data("{}".utf8)))
    }

    // MARK: Feeds

    func testRainIsMillimetersWithAMask() throws {
        // A real answer from the Cascades: 40 x 40 cells, 172.2 mm at most in 72 hours.
        let v = try GridFeed.rainInches(fixture("rain-72h.bsq"), count: 1600)
        XCTAssertEqual(Double(v.compactMap { $0 }.max()!), 172.2 / 25.4, accuracy: 0.01)
        XCTAssertEqual(Double(v[0]!), 9.6 / 25.4, accuracy: 0.001)
        var d = Data([0, 0, 200, 65, 0, 0, 200, 65]) // 25, 25
        d.append(0b1000_0000)
        XCTAssertEqual(try GridFeed.rainInches(d, count: 2).map { $0 != nil }, [true, false], "masked out isn't dry")
        XCTAssertThrowsError(try GridFeed.rainInches(Data(count: 10), count: 1600))
        let list = try GridFeed.rainPictures(fixture("rain-list.json"))
        XCTAssertTrue(RainGrid.hours.allSatisfy { list.ids[$0] != nil })
        // Seen at 04:24 UTC: they're replaced one at a time.
        func f(_ h: String, _ id: Int, _ t: Int) -> String { #"{"attributes":{"objectid":\#(id),"name":"conus_QPE_\#(h)H","idp_validendtime":\#(t)}}"# }
        let mixed = try GridFeed.rainPictures(Data(#"{"features":[\#([f("01", 1, 1797998400000), f("24", 2, 1797998400000), f("48", 3, 1797998400000), f("72", 4, 1797994800000), f("72", 5, 1797991200000)].joined(separator: ","))]}"#.utf8))
        XCTAssertEqual(mixed.validAt, Date(timeIntervalSince1970: 1_797_994_800), "the oldest one counts")
        XCTAssertEqual(mixed.ids[72], 4)
        XCTAssertThrowsError(try GridFeed.rainPictures(Data(#"{"features":[\#(f("01", 1, 1797998400000))]}"#.utf8)))
    }

    func testRadarColors() throws {
        XCTAssertEqual(RadarColors.dbz(red: 255, green: 226, blue: 0), 40)
        XCTAssertEqual(RadarColors.dbz(red: 255, green: 177, blue: 0), 45)
        XCTAssertEqual(RadarColors.dbz(red: 255, green: 0, blue: 0), 50)
        XCTAssertEqual(RadarColors.dbz(red: 216, green: 0, blue: 0), 52.5, accuracy: 0.1)
        for c in [(206, 200, 2), (14, 214, 20), (67, 94, 159), (207, 209, 175), (200, 202, 165)] { XCTAssertEqual(RadarColors.dbz(red: c.0, green: c.1, blue: c.2), 0) }
        XCTAssertEqual(RadarColors.inchesPerHour(44.4), 1, accuracy: 0.03)
        XCTAssertEqual(RadarColors.inchesPerHour(75), RadarColors.inchesPerHour(53), "hail isn't rain")
        // Two cells: red, and see-through.
        XCTAssertEqual(try RadarColors.dbz(Data([255, 255, 0, 0, 0, 0, 255, 0]), count: 2), [50, 0])
    }

    func testGaugesSkipThePlaceholderFloodStages() throws {
        XCTAssertEqual(try FloodFeeds.gauges(fixture("gauges.json")), [], "Devils Lake is \"major\" all year because its flood stage is 0.1 ft")
        let one = #"{"features":[{"geometry":{"type":"Point","coordinates":[-97.0,47.9]},"properties":{"gaugelid":"X","status":"minor","waterbody":"Red River","obstime":"2026-06-16 08:00:00","flood":"28","observed":"30.1","units":"ft"}}]}"#
        XCTAssertEqual(try FloodFeeds.gauges(Data(one.utf8)).map(\.stage), [.minor])
        XCTAssertThrowsError(try FloodFeeds.gauges(Data(#"{"features":[]}"#.utf8)))
        let r = try FloodFeeds.rising(fixture("rising.json"))
        XCTAssertEqual(r.first?.line.count, 3)
        XCTAssertEqual(try FloodFeeds.rising(Data(#"{"features":[]}"#.utf8)), [])
        XCTAssertTrue(FloodFeeds.isCut(Data(#"{"properties":{"exceededTransferLimit":true},"features":[]}"#.utf8)))
        XCTAssertFalse(FloodFeeds.isCut(Data(#"{"features":[]}"#.utf8)))
    }

    func groundJSON(surface: Double, below: Double, rain: Double, snow: Double, depth: [Double] = [0, 0], air: Double = 50, deep: Double = 45, at: Date) -> Data {
        let t0 = (at.timeIntervalSince1970 / 3600).rounded(.down) * 3600, n = 72
        func col(_ v: Double) -> [Double] { Array(repeating: v, count: n) }
        let o: [[String: Any]] = [["latitude": 47.2, "longitude": -97.2, "hourly_units": ["snow_depth": "ft"],
                                   "hourly": ["time": (0..<n).map { t0 - Double(n - 1 - $0) * 3600 }, "temperature_2m": col(air), "rain": col(rain / 72), "showers": col(0), "snowfall": col(snow / 72),
                                              "snow_depth": (0..<n).map { depth[$0 < n - 10 ? 0 : 1] }, "soil_temperature_0cm": col(surface), "soil_temperature_6cm": col(below), "soil_temperature_18cm": col(deep), "soil_temperature_54cm": col(40)]]]
        return try! JSONSerialization.data(withJSONObject: o)
    }

    func testGroundModel() throws {
        let now = december
        func p(_ d: Data) throws -> GroundPoint { try XCTUnwrap(GroundFeed.parse(d, now: now).first) }
        XCTAssertEqual(try p(groundJSON(surface: 20, below: 28, rain: 0, snow: 7, at: now)).state, .frozen)
        XCTAssertEqual(try XCTUnwrap(p(groundJSON(surface: 20, below: 28, rain: 1, snow: 7, at: now)).rainShare), 0.5, accuracy: 0.01)
        XCTAssertNil(try p(groundJSON(surface: 20, below: 28, rain: 0, snow: 0, at: now)).rainShare)
        XCTAssertEqual(try p(groundJSON(surface: 36, below: 32, rain: 0, snow: 0, at: now)).state, .thawing)
        XCTAssertEqual(try p(groundJSON(surface: 36, below: 36, rain: 0, snow: 0, depth: [0.5, 0.2], at: now)).state, .thawing, "3.6 inches of snow melted")
        XCTAssertEqual(try p(groundJSON(surface: 36, below: 36, rain: 0, snow: 0, depth: [0.5, 0.2], air: 20, at: now)).state, .soft, "it settled or blew away")
        XCTAssertThrowsError(try GroundFeed.parse(Data(#"{"error":true,"reason":"Daily API request limit exceeded. Please try again tomorrow."}"#.utf8), now: now))
        XCTAssertThrowsError(try GroundFeed.parse(groundJSON(surface: 36, below: 36, rain: 0, snow: 0, at: now.addingTimeInterval(-86400)), now: now), "yesterday's run")
    }

    func testGroundWithoutTheModel() {
        XCTAssertEqual(GroundInfo.at(here, model: [], obs: [], now: december).state, .unknown)
        XCTAssertEqual(GroundInfo.at(here, model: [], obs: [], now: june).state, .soft)
        func ob(_ f: Double) -> RoadOb { RoadOb(id: "a", name: "Hillsboro", point: here, time: december, airF: f) }
        XCTAssertEqual(GroundInfo.at(here, model: [], obs: [ob(10)], now: december).state, .crust, "how deep isn't known from cold air")
        XCTAssertEqual(GroundInfo.at(here, model: [], obs: [ob(60)], now: december).state, .unknown, "warm air over ground that may be frozen")
    }

    // MARK: Mud

    func testMud() {
        func call(_ c: RoadClass, _ r: RainGrid?, soil: Soil? = Soil(clay: 2, drainage: 1), ground: GroundInfo? = nil, muddy: Double? = nil, now: Date? = nil) -> MudCall {
            Mud.assess(surface: c, soil: soil, rain: r, at: here, ground: ground ?? soft, muddyMark: muddy, now: now ?? june)
        }
        let wet = rain(0, 0.8, 0.8, 0.8, at: june), dry = rain(0, 0, 0, 0, at: june)
        XCTAssertEqual(call(.dirt, wet).level, .likely)
        XCTAssertEqual(call(.gravel, wet).level, .likely)
        XCTAssertEqual(call(.gravel, wet, soil: Soil(clay: 0, drainage: 0)).level, .none, "sandy gravel drains")
        XCTAssertEqual(call(.paved, wet).level, .none)
        XCTAssertTrue(call(.dirt, dry).isClear)
        XCTAssertLessThan(call(.dirt, rain(0, 0, 0, 0.8, at: june)).level, .likely, "three days ago, in summer")
        // Missing or old data is never clear.
        XCTAssertFalse(call(.dirt, nil).isClear)
        XCTAssertFalse(call(.dirt, rain(nil, nil, nil, nil, at: june)).isClear)
        XCTAssertFalse(call(.dirt, rain(0, 0, 0, 0, at: june.addingTimeInterval(-4 * 3600))).isClear)
        XCTAssertEqual(call(.dirt, rain(0, 0.8, 0.8, 0.8, at: june.addingTimeInterval(-4 * 3600))).level, .likely, "that rain is still in the ground")
        XCTAssertFalse(call(.dirt, rain(0, 9, 9, 9, at: june.addingTimeInterval(-24 * 3600))).isClear)
        XCTAssertTrue(call(.dirt, dry, soil: nil).isClear, "no rain is no mud on any soil")
        XCTAssertFalse(call(.dirt, rain(0, 0.15, 0.15, 0.15, at: june), soil: nil).isClear, "gumbo would be muddy")
        XCTAssertFalse(call(.dirt, dry, ground: GroundInfo(state: .unknown, rainShare: nil, why: "")).isClear)
        // Winter.
        let ice = GroundInfo(state: .frozen, rainShare: 0, why: "ground surface about 20°F (model)")
        let frozen = call(.dirt, wet, ground: ice)
        XCTAssertEqual(frozen.level, .none)
        XCTAssertTrue(frozen.frozen && !frozen.isClear)
        XCTAssertEqual(call(.dirt, wet, ground: GroundInfo(state: .soft, rainShare: 0, why: "")).level, .none, "0.8 inches of melted snow isn't rain")
        let who = call(.dirt, wet, ground: GroundInfo(state: .soft, rainShare: nil, why: ""))
        XCTAssertTrue(who.level == .possible && who.unsure, "rain or snow isn't known")
        XCTAssertEqual(call(.dirt, dry, ground: GroundInfo(state: .thawing, rainShare: nil, why: "")).level, .likely)
        // Your own mark.
        XCTAssertEqual(call(.gravel, dry, muddy: 5).level, .likely)
        XCTAssertEqual(call(.gravel, dry, muddy: 100).level, .none)
    }

    func testMudAlert() throws {
        let g = try store(roads: gravel())
        g.rain = rain(0, 2, 2, 2, at: june)
        let a = g.mudAlerts(drive(), now: june, layerID: "m")
        XCTAssertEqual(a.map(\.priority), [0])
        XCTAssertTrue(a[0].speak)
        XCTAssertEqual(a[0].spoken, "This gravel road is likely muddy. That's an estimate from rain and soil.")
        XCTAssertTrue(a[0].title.contains("estimate"))
        // The radio hears it once an hour, counted from when it said it. The banner stays.
        XCTAssertTrue(g.mudAlerts(drive(), now: june.addingTimeInterval(600), layerID: "m")[0].speak, "still waiting for a quiet moment")
        g.spoken(a[0].id, now: june)
        XCTAssertFalse(g.mudAlerts(drive(), now: june.addingTimeInterval(1200), layerID: "m")[0].speak)
        XCTAssertFalse(g.mudAlerts(drive(), now: june.addingTimeInterval(3500), layerID: "m")[0].speak)
        XCTAssertTrue(g.mudAlerts(drive(), now: june.addingTimeInterval(3601), layerID: "m")[0].speak)
        // Not from a highway: the gravel road is another one.
        XCTAssertEqual(g.mudAlerts(drive(mph: 75), now: june, layerID: "m"), [], "nobody does 75 on gravel")
        XCTAssertEqual(g.mudAlerts(drive(GeoPoint(lat: 47.2, lon: -97.3)), now: june, layerID: "m"), [])
        let i94 = try store(roads: gravel(), routes: ["I94"])
        i94.rain = g.rain
        XCTAssertEqual(i94.mudAlerts(drive(), now: june, layerID: "m"), [])
        // Crossing the gravel road on pavement says nothing.
        XCTAssertEqual(g.mudAlerts(drive(heading: 90), now: june, layerID: "m"), [])
        XCTAssertEqual(try store(roads: nil).mudAlerts(drive(), now: june, layerID: "m"), [])
        var off = HazardsSettings.defaults
        off.mudAhead = .off
        let quiet = try store(off, roads: gravel())
        quiet.rain = g.rain
        XCTAssertEqual(quiet.mudAlerts(drive(), now: june, layerID: "m"), [])
    }

    // MARK: Low water

    func testLowWater() throws {
        let g = try store()
        let before = GeoPoint(lat: 47.19, lon: -97.2)
        XCTAssertEqual(g.waterAlerts(drive(before), now: june, layerID: "w"), [], "no data, no alert")
        let c = try XCTUnwrap(g.files.first?.crossings(near: here, miles: 1).first)
        XCTAssertTrue(g.water(c, now: june).unsure, "and the card says it wasn't checked")
        XCTAssertNotNil(g.problemText(you: here, layers: [HazardsInfo.water], now: june))
        g.rain = rain(0, 0.2, 0.2, 0.2, at: june)
        XCTAssertEqual(g.waterAlerts(drive(before), now: june, layerID: "w"), [])
        g.rain = rain(0, 0.7, 0.7, 0.7, at: june)
        XCTAssertEqual(g.water(c, now: june).level, .possible)
        g.rain = rain(1, 2.5, 2.5, 2.5, at: june)
        let a = g.waterAlerts(drive(before), now: june, layerID: "w")
        XCTAssertEqual(a.map(\.priority), [1], "below closures, ice and whiteouts")
        XCTAssertTrue(a[0].speak && a[0].spoken.contains("could well be under water"))
        XCTAssertEqual(g.waterAlerts(drive(before, heading: 180), now: june, layerID: "w"), [], "behind you")
        // A possible one is often a culvert: banner only.
        let p = g.waterAlerts(drive(GeoPoint(lat: 47.4, lon: -97.115), heading: 90), now: june, layerID: "w")
        XCTAssertEqual(p.map(\.speak), [false])
        XCTAssertTrue(p[0].title.hasPrefix("Possible low-water crossing"))
    }

    func testLowWaterWinterFloodsAndMarks() throws {
        let c = LowCrossing(point: here, ford: true)
        let r = rain(0, 2, 2, 2, at: december)
        func call(_ share: Double?, rain: RainGrid? = nil, gauges: [RiverGauge] = [], rising: [RisingStream] = [], mark: Double? = nil) -> WaterCall {
            WaterCall.assess(c, rain: rain ?? r, ground: GroundInfo(state: .frozen, rainShare: share, why: ""), gauges: gauges, rising: rising, floodedMark: mark, now: december)
        }
        XCTAssertEqual(call(0).level, .none, "2 inches of melted snow")
        XCTAssertEqual(call(1).level, .likely, "rain on frozen ground runs off")
        XCTAssertTrue(call(nil).unsure && call(nil).level == .possible)
        let dry = rain(0, 0, 0, 0, at: december)
        XCTAssertEqual(call(1, rain: dry).title, "No heavy rain nearby")
        XCTAssertTrue(call(1, rain: rain(0, 0, 0, 0, at: december.addingTimeInterval(-5 * 3600))).unsure)
        XCTAssertEqual(call(1, rain: dry, mark: 5).level, .likely)
        XCTAssertEqual(call(1, rain: dry, mark: 100).level, .none)
        let g = RiverGauge(id: "g", river: "Goose River", place: "", point: here, stage: .minor, time: december, observed: "12 ft")
        XCTAssertEqual(call(1, rain: dry, gauges: [g]).level, .possible, "in winter it could be ice")
        var old = g
        old.time = december.addingTimeInterval(-8 * 3600)
        XCTAssertEqual(call(1, rain: dry, gauges: [old]).level, .none)
        let s = RisingStream(id: "s", name: "Creek", line: [GeoPoint(lat: 47.19, lon: -97.2), GeoPoint(lat: 47.21, lon: -97.2)], starts: december.addingTimeInterval(3600), ends: december.addingTimeInterval(7200))
        XCTAssertEqual(call(1, rain: dry, rising: [s]).level, .likely)
    }

    func testAMissingCellNearbyIsSaid() {
        var r = rain(0, 0, 0, 0, at: june)
        r.inches[24]![r.box.index(Geo.destination(from: here, bearingDegrees: 90, miles: 6))!] = nil
        XCTAssertTrue(WaterCall.assess(LowCrossing(point: here, ford: true), rain: r, ground: soft, gauges: [], rising: [], now: june).unsure)
    }

    func testFordsOnOtherRoads() throws {
        let before = GeoPoint(lat: 47.19, lon: -97.2)
        func ford(_ g: GroundStore, _ p: GeoPoint? = nil, heading: Double = 0, mph: Double = 45) -> Int { g.waterAlerts(drive(p ?? before, heading: heading, mph: mph), now: june, layerID: "w").count }
        func wet(_ g: GroundStore) -> GroundStore { g.rain = rain(1, 2.5, 2.5, 2.5, at: june); return g }
        XCTAssertEqual(ford(wet(try store(roads: gravel()))), 1)
        XCTAssertEqual(ford(wet(try store(roads: gravel())), Geo.destination(from: here, bearingDegrees: 270, miles: 0.5), heading: 90), 0, "the ford's road runs the other way")
        XCTAssertEqual(ford(wet(try store(roads: gravel(), routes: ["I94"]))), 0)
        XCTAssertEqual(ford(wet(try store(roads: gravel(), routes: ["ND18"])), mph: 75), 0, "a gravel ford, at 75 mph")
        // No unpaved road leads to it from here.
        let elsewhere = try SurfaceIndex(data: JSONSerialization.data(withJSONObject: ["format": SurfaceIndex.formatName, "version": 1, "state": "ND", "dataVersion": "x",
                                                                                      "classes": RoadClass.pipelineOrder.map(\.rawValue), "cls": [1], "n": [2], "lat": [4_700_000, 50_000], "lon": [-9_730_000, 0]] as [String: Any]))
        XCTAssertEqual(ford(wet(try store(roads: elsewhere))), 0)
        // Water you marked yourself counts on any road.
        let marked = try store(routes: ["I94"])
        marked.marks = [HazardMark(kind: .flooded, point: here, at: june)]
        XCTAssertEqual(ford(marked, mph: 75), 1)
    }

    func testThePavedHighwayYouAreOn() throws {
        let f = try file()
        XCTAssertTrue(f.hasPaved)
        XCTAssertEqual(f.highway(at: GeoPoint(lat: 47.2, lon: -97.3), heading: 185), .freeway)
        XCTAssertNil(f.highway(at: GeoPoint(lat: 47.2, lon: -97.3), heading: 90), "crossing it")
        XCTAssertEqual(f.highway(at: GeoPoint(lat: 47.35, lon: -97.0), heading: 90), .highway)
        XCTAssertNil(f.highway(at: here, heading: 0))
        XCTAssertEqual(f.crossings.map(\.bearing), [0, 90])
    }

    func testEachFordHasItsOwnLimitFromWhenItWasSpoken() throws {
        let g = try store()
        g.rain = rain(1, 2.5, 2.5, 2.5, at: june)
        func at(_ s: Double) -> DrivingAlert? { g.waterAlerts(drive(GeoPoint(lat: 47.19, lon: -97.2)), now: june.addingTimeInterval(s), layerID: "w").first }
        XCTAssertTrue(at(0)!.speak)
        XCTAssertTrue(at(1500)!.speak, "found long ago, never said")
        g.spoken(at(1500)!.id, now: june.addingTimeInterval(1500))
        XCTAssertFalse(at(2000)!.speak)
        XCTAssertTrue(at(2101)!.speak)
        // "Could be" said, then "could well be": that's news.
        let up = try store()
        up.rain = rain(0, 0.7, 0.7, 0.7, at: june)
        up.spoken(up.waterAlerts(drive(GeoPoint(lat: 47.19, lon: -97.2)), now: june, layerID: "w")[0].id, now: june)
        up.rain = g.rain
        XCTAssertTrue(up.waterAlerts(drive(GeoPoint(lat: 47.19, lon: -97.2)), now: june.addingTimeInterval(20), layerID: "w")[0].speak)
    }

    func testFloodDataOnlyCountsWhereItWasDownloaded() throws {
        let g = try store()
        g.rain = rain(0, 0, 0, 0, at: june)
        g.setGauges([], at: june, area: .init(here, miles: 120))
        g.setRising([], at: june, area: .init(here, miles: 45))
        let c = LowCrossing(point: here, ford: true)
        XCTAssertNil(g.problemText(you: here, layers: [HazardsInfo.water], now: june))
        XCTAssertFalse(g.water(c, now: june).unsure)
        XCTAssertNotNil(g.problemText(you: Geo.destination(from: here, bearingDegrees: 180, miles: 44), layers: [HazardsInfo.water], now: june), "the edge of the stream forecasts")
        g.setRising([], at: june, area: .init(here, miles: 10))
        XCTAssertNil(g.problemText(you: here, layers: [HazardsInfo.water], now: june), "a small box in the middle of it still covers you")
        XCTAssertTrue(g.water(LowCrossing(point: Geo.destination(from: here, bearingDegrees: 90, miles: 12), ford: true), now: june).unsure)
        XCTAssertNotNil(g.problemText(you: here, layers: [HazardsInfo.water], now: june.addingTimeInterval(3.1 * 3600)))
    }

    func testTheDaysBefore() {
        func older(_ week: Float?, _ d1: Float, _ d3: Float, gap: Double = 20) -> Double? {
            var r = rain(0, d1, d3, d3, at: june)
            r.week = week.map { WeekRain(ends: june.addingTimeInterval(-gap * 3600), fetched: june, inches: .init(repeating: $0, count: r.box.cols * r.box.rows)) }
            return r.older(here)
        }
        XCTAssertNil(older(nil, 0, 0))
        XCTAssertEqual(older(4.5, 0, 0), 4.5)
        XCTAssertEqual(older(4.5, 1, 4), 0.5)
        XCTAssertEqual(older(0, 3, 3), 0, "all of it fell since")
        XCTAssertEqual(older(4.5, 1, 1, gap: 30), 4.5, "yesterday's rain came after the week")
        XCTAssertNil(older(4.5, 0, 0, gap: 80), "an old picture")
        func call(_ week: Float, _ soil: Soil, _ c: RoadClass, _ now: Date, share: Double? = 1) -> MudCall {
            Mud.assess(surface: c, soil: soil, rain: rain(0, 0, 0, 0, at: now, week: week), at: here, ground: GroundInfo(state: .soft, rainShare: 1, why: "", olderShare: share), now: now)
        }
        let gumbo = Soil(clay: 3, drainage: 2), sand = Soil(clay: 0, drainage: 0), november = Date(timeIntervalSince1970: 1_794_312_000)
        XCTAssertEqual(call(4.5, gumbo, .dirt, november).level, .likely)
        XCTAssertEqual(call(4.5, gumbo, .dirt, june).level, .possible, "it dries faster")
        XCTAssertTrue(call(0, gumbo, .dirt, june).isClear)
        XCTAssertTrue(call(0.75, sand, .gravel, november).isClear)
        let snow = call(4.5, gumbo, .dirt, november, share: nil)
        XCTAssertTrue(snow.level == .possible && snow.unsure, "maybe it was snow")
        XCTAssertEqual(call(4.5, gumbo, .dirt, november, share: 0).level, .none)
    }

    func testTheWeekPicture() throws {
        // A real answer for the northern Plains: 100 x 80, almost dry.
        let box = GridBox(around: here, lonDegrees: 3, latDegrees: 2.4, step: 0.03)
        let v = try GridFeed.weekInches(fixture("week-rain.bmp"), box)
        XCTAssertEqual(Dictionary(grouping: v, by: { $0 }).mapValues(\.count), [0: 2781, 0.05: 4415, 0.17: 804])
        XCTAssertThrowsError(try GridFeed.weekInches(Data("<html>".utf8), box))
        XCTAssertThrowsError(try GridFeed.weekInches(fixture("week-rain.bmp"), GridBox(around: here, lonDegrees: 2, latDegrees: 2.4, step: 0.03)))
    }

    func testSpringThaw() {
        let april = Date(timeIntervalSince1970: 1_775_577_600)
        func call(_ surface: Double, _ deep: Double?, _ now: Date) -> MudCall {
            var m = GroundPoint(point: here, time: now, surfaceF: surface, belowF: 40, snowDepthInches: 0, melted: 0, rainShare: 1, olderShare: 1)
            m.deepF = deep
            return Mud.assess(surface: .dirt, soil: Soil(clay: 2, drainage: 1), rain: rain(0, 0, 0, 0, at: now), at: here, ground: GroundInfo.at(here, model: [m], obs: [], now: now), now: now)
        }
        XCTAssertEqual(call(48, 31, april).level, .possible, "frozen farther down")
        XCTAssertTrue(call(48, 34, april).unsure)
        XCTAssertTrue(call(48, nil, april).unsure)
        XCTAssertTrue(call(55, 45, april).isClear)
        XCTAssertTrue(call(75, nil, june).isClear)
    }

    /// The radar service answers with an empty picture for one it has just taken away.
    func testABlankRadarPictureIsOnlyBelievedWhenItStillExists() async throws {
        let box = GridBox(around: here, lonDegrees: 2.4, latDegrees: 1.8, step: 0.02)
        for (left, works) in [("", false), (#"{"attributes":{"objectid":7}}"#, true)] {
            let http = Canned { u in
                u.path.hasSuffix("exportImage") ? Data(count: box.cols * box.rows * 4)
                    : u.absoluteString.contains("objectid%3D7") ? Data(#"{"features":[\#(left)]}"#.utf8) : Data(#"{"features":[{"attributes":{"objectid":7,"name":"CONUS","idp_validtime":1798000000000}}]}"#.utf8)
            }
            let r = try? await GridFeed.loadRadar(box, http: http)
            XCTAssertEqual(r != nil, works)
        }
    }

    // MARK: Hydroplaning

    func testHydroplaning() throws {
        let g = try store()
        func radar(_ v: Float, _ at: Date) -> RadarGrid {
            let b = g.radarBox(for: here)
            var d = [Float](repeating: 0, count: b.cols * b.rows)
            d[b.index(Geo.destination(from: here, bearingDegrees: 0, miles: 4))!] = v
            return RadarGrid(box: b, at: at, dbz: d)
        }
        g.radar = radar(48, june)
        let a = g.hydroAlerts(drive(), now: june, layerID: "h")
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(a[0].miles, 4, accuracy: 1.4, "cells are about 1.4 miles tall")
        XCTAssertTrue(a[0].speak)
        XCTAssertEqual(g.hydroAlerts(drive(mph: 30), now: june, layerID: "h"), [])
        XCTAssertEqual(g.hydroAlerts(drive(heading: 180), now: june, layerID: "h"), [])
        XCTAssertEqual(g.hydroAlerts(drive(), now: june.addingTimeInterval(1200), layerID: "h"), [], "old radar")
        XCTAssertNotNil(g.problemText(you: here, layers: [HazardsInfo.hydro], now: june.addingTimeInterval(1200)))
        XCTAssertNil(g.problemText(you: here, layers: [HazardsInfo.hydro], now: june))
        g.radar = radar(.nan, june)
        XCTAssertEqual(g.hydroAlerts(drive(), now: june, layerID: "h"), [])
        XCTAssertTrue(g.problemText(you: here, layers: [HazardsInfo.hydro], now: june)?.contains("part of the radar") ?? false)
        XCTAssertTrue(String(decoding: g.hydroGeoJSON(now: june), as: UTF8.self).contains("\"heavy\":2"), "drawn gray")
        g.radar = radar(42, june)
        XCTAssertEqual(g.hydroAlerts(drive(), now: june, layerID: "h"), [])
        let cold = try store(obs: [RoadOb(id: "a", name: "Hillsboro", point: here, time: june, airF: 33)])
        cold.radar = radar(48, june)
        XCTAssertEqual(cold.hydroAlerts(drive(), now: june, layerID: "h"), [], "that's snow")
        XCTAssertFalse(String(decoding: cold.hydroGeoJSON(now: june), as: UTF8.self).contains("heavy"))
        let dirt = try store(roads: gravel())
        dirt.radar = radar(48, june)
        XCTAssertEqual(dirt.hydroAlerts(drive(), now: june, layerID: "h"), [], "on gravel")
    }

    // MARK: Deer

    func testDeer() throws {
        // Grand Forks area, November 10, 2026: sunset about 4:55 PM CST.
        let dusk = Date(timeIntervalSince1970: 1_794_352_200), noon = dusk.addingTimeInterval(-5 * 3600)
        XCTAssertEqual(DeerTime.at(here, dusk), DeerTime(part: .dusk, rut: true))
        XCTAssertNil(DeerTime.at(here, noon).part)
        XCTAssertFalse(DeerTime.at(here, june).rut)
        let g = try store()
        let p = GeoPoint(lat: 47.31, lon: -97.2), thin = GeoPoint(lat: 47.41, lon: -97.2)
        let a = g.deerAlerts(drive(p), now: dusk, layerID: "d")
        XCTAssertEqual(a.map(\.speak), [true])
        XCTAssertEqual(a[0].spoken, "Watch for deer. It's dusk in the fall rut, and there's cover along this road.")
        g.spoken(a[0].id, now: dusk)
        XCTAssertEqual(g.deerAlerts(drive(p), now: dusk.addingTimeInterval(1800), layerID: "d").map(\.speak), [false], "once an evening")
        XCTAssertEqual(g.deerAlerts(drive(p), now: noon, layerID: "d"), [])
        XCTAssertEqual(g.deerAlerts(drive(p, mph: 25), now: dusk, layerID: "d"), [])
        XCTAssertEqual(g.deerAlerts(drive(thin), now: dusk, layerID: "d").count, 1)
        let duskDecember = dusk.addingTimeInterval(43 * 86400)
        XCTAssertEqual(g.deerAlerts(drive(thin), now: duskDecember, layerID: "d"), [], "after the rut, only the most cover")
    }

    // MARK: Map

    func testMapDataNeverLooksClearWithoutData() throws {
        let g = try store()
        XCTAssertFalse(String(decoding: g.mudGeoJSON(now: june), as: UTF8.self).contains("edge"), "nothing downloaded: no box that says it was checked")
        XCTAssertNotNil(g.problemText(you: here, layers: [HazardsInfo.mud], now: june))
        g.rain = rain(nil, nil, nil, nil, at: june)
        XCTAssertTrue(String(decoding: g.mudGeoJSON(now: june), as: UTF8.self).contains("\"level\":3"))
        g.rain = rain(0, 2, 2, 2, at: june)
        XCTAssertTrue(String(decoding: g.mudGeoJSON(now: june), as: UTF8.self).contains("\"level\":2"))
        XCTAssertEqual(g.problemText(you: here, layers: [HazardsInfo.mud], now: june), "Mud alerts also need the Roads download for where you are.")
        XCTAssertNotNil(g.problemText(you: GeoPoint(lat: 41.3, lon: -96), layers: [HazardsInfo.mud], now: june), "outside the box")
        let water = String(decoding: g.waterGeoJSON(you: here, now: june), as: UTF8.self)
        XCTAssertTrue(water.contains("\"likely\""))
    }

    /// The banner also carries closures and ice, so files you never downloaded only show up there when it's wet.
    func testMissingFilesOnlyInTheBannerWhenItMatters() throws {
        let both: Set<String> = [HazardsInfo.mud, HazardsInfo.water, HazardsInfo.deer], iowa = GeoPoint(lat: 41.9, lon: -95.0)
        func banner(_ r: RainGrid, _ now: Date, air: Double, gauges: [RiverGauge] = [], rising: [RisingStream] = [], share: Double? = nil) throws -> String? {
            let g = try store(obs: [RoadOb(id: "a", name: "Denison", point: iowa, time: now, airF: air)])
            g.rain = r
            g.setGauges(gauges, at: now, area: .init(iowa, miles: 120))
            g.setRising(rising, at: now, area: .init(iowa, miles: 45))
            if let share { g.ground = [GroundPoint(point: iowa, time: now, surfaceF: 40, belowF: 40, snowDepthInches: 0, melted: 0, rainShare: share)] }
            XCTAssertTrue(g.missingFilesText(iowa, layers: both, now: now)?.contains("deer stretches aren't downloaded for Iowa") ?? false, "the settings page always says it")
            return g.problemText(you: iowa, layers: both, now: now)
        }
        func r(_ v: Float, _ now: Date) -> RainGrid { rain(0, v, v, v, at: now, around: iowa) }
        XCTAssertNil(try banner(r(0.1, june), june, air: 70), "dry")
        XCTAssertEqual(try banner(r(0.8, june), june, air: 70), "Low-water crossings and soil for mud weren't checked for Iowa: not downloaded. Mud alerts also need the Roads download for where you are.")
        // Tonight: melted snow, no ground model.
        XCTAssertNil(try banner(r(0.8, december), december, air: 20))
        XCTAssertFalse(try banner(r(0.8, december), december, air: 33)?.contains("Iowa") ?? false)
        // Three inches is too much to call snow without knowing. With no station near, even less isn't called snow.
        XCTAssertTrue(try banner(r(3, december), december, air: 33)?.contains("checked for Iowa") ?? false)
        let g = try store(obs: [])
        g.rain = r(0.8, december)
        XCTAssertTrue(g.problemText(you: iowa, layers: [HazardsInfo.water], now: december)?.contains("crossings weren't checked for Iowa") ?? false)
        XCTAssertNil(try banner(r(0.8, december), december, air: 40, share: 0), "known to be snow")
        XCTAssertNotNil(try banner(r(0.8, december), december, air: 40, share: 1))
        // One wet corner 50 miles away in Iowa counts, one across the border doesn't.
        for (lon, wet) in [(-94.2, true), (-96.4, false)] {
            var one = r(0, june)
            one.inches[24]![one.box.index(GeoPoint(lat: 41.9, lon: lon))!] = 2
            XCTAssertEqual(try banner(one, june, air: 70) != nil, wet, "\(lon)")
        }
        // Flooding without rain here.
        func gauge(_ now: Date) -> [RiverGauge] { [RiverGauge(id: "g", river: "Boyer River", place: "", point: GeoPoint(lat: 42, lon: -95.1), stage: .minor, time: now, observed: "")] }
        XCTAssertNotNil(try banner(r(0, june), june, air: 70, gauges: gauge(june)))
        XCTAssertNil(try banner(r(0, december), december, air: 10, gauges: gauge(december)), "ice at the gauge")
        XCTAssertNotNil(try banner(r(0, june), june, air: 70, rising: [RisingStream(id: "s", name: "Creek", line: [iowa, GeoPoint(lat: 41.95, lon: -95)], starts: june, ends: nil)]))
    }

    /// The services answer from a little northwest of the cell, so the app asks a little southeast.
    func testTheShiftedBoxes() {
        let b = GridBox(around: here, lonDegrees: 3, latDegrees: 2.4, step: 0.03)
        func box(_ u: URL) -> [Double] { URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "bbox" }!.value!.split(separator: ",").map { Double($0)! } }
        for (base, east, south) in [(GridFeed.rain, 0.01, 0.0075), (GridFeed.radar, 0, 0.005)] {
            for (a, e) in zip(box(GridFeed.image(base, 1, b)), [b.west + east, b.south - south, b.east + east, b.north - south]) { XCTAssertEqual(a, e, accuracy: 0.0001) }
        }
    }

    func testLayersAndCards() throws {
        let g = try store(roads: gravel())
        g.rain = rain(1, 2.5, 2.5, 2.5, at: june)
        g.gauges = .init([RiverGauge(id: "g", river: "Goose River", place: "", point: here, stage: .minor, time: june, observed: "12 ft")], at: june)
        let now = june
        let file = OfflineLayerFile(module: "hazards", name: "hazards-nd.pmtiles", url: URL(fileURLWithPath: "/tmp/hazards-nd.pmtiles"), region: "ND")
        let env = MapEnvironment(files: ["hazards": [file]])
        let layers: [any MapLayerModule] = [MudLayer(store: g, now: { now }), WaterLayer(store: g, now: { now }), HydroLayer(store: g, now: { now }), DeerLayer(store: g, now: { now })]
        for l in layers {
            let sources = Set(l.sources(in: env).map(\.id))
            XCTAssertFalse(l.legend.isEmpty)
            for s in l.styleLayers(in: env) {
                XCTAssertTrue(s.id.hasPrefix(l.info.id), s.id)
                XCTAssertTrue(sources.contains(s.source ?? ""), s.id)
            }
        }
        let mud = MudLayer(store: g, now: { now }).cards(at: here, zoom: 13)
        XCTAssertEqual(mud.first?.title, "Likely muddy")
        XCTAssertEqual(mud.first?.actions.count, 2)
        XCTAssertEqual(MudLayer(store: g, now: { now }).cards(at: GeoPoint(lat: 47.2, lon: -97.4), zoom: 13), [])
        let water = WaterLayer(store: g, now: { now })
        let crossing = try XCTUnwrap(water.card(for: MapFeature(properties: ["kind": "ford"], tap: here, location: here, styleLayerID: "hazards.water.fords.nd")))
        XCTAssertTrue(crossing.subtitle!.contains("estimate"))
        XCTAssertEqual(water.card(for: MapFeature(properties: ["gauge": "g"], tap: here, location: here, styleLayerID: "hazards.water.gauges"))?.title, "Goose River: minor flooding")
        XCTAssertNotNil(DeerLayer(store: g, now: { now }).card(for: MapFeature(properties: ["level": 2, "woods": 30], tap: here, location: here, styleLayerID: "hazards.deer.road.nd")))
    }

    /// The real servers, only when asked: HAZARDS_LIVE=1. Catches a changed address or format, and a map read upside down.
    func testLiveFeeds() async throws {
        guard ProcessInfo.processInfo.environment["HAZARDS_LIVE"] != nil else { throw XCTSkip("needs the internet") }
        let http = HazardFetcher(), now = Date(), p = GeoPoint(lat: 47.0, lon: -122.0)
        let r = try await GridFeed.loadRain(GridBox(around: p, lonDegrees: 3, latDegrees: 2.4, step: 0.03), http: http)
        XCTAssertTrue(r.isCurrent(now), "\(r.validAt)")
        let list = try GridFeed.rainPictures(try await http.fetch(GridFeed.rainList).data)
        var checked = 0
        for q in [GeoPoint(lat: 46.2, lon: -121.6), GeoPoint(lat: 47.8, lon: -121.5), GeoPoint(lat: 47.0, lon: -123.2)] {
            let c = r.box.center(r.box.index(q)!)
            let u = GridFeed.url(GridFeed.rain, "/getSamples", [("geometry", "{\"x\":\(c.lon),\"y\":\(c.lat),\"spatialReference\":{\"wkid\":4326}}"), ("geometryType", "esriGeometryPoint"), ("returnFirstValueOnly", "true"),
                ("interpolation", "RSP_NearestNeighbor"), ("mosaicRule", "{\"mosaicMethod\":\"esriMosaicLockRaster\",\"lockRasterIds\":[\(list.ids[72]!)]}"), ("f", "json")])
            let o = try J.object(try await http.fetch(u).data, "samples")
            guard list.validAt == r.validAt, let v = J.num((o["samples"] as? [[String: Any]])?.first?["value"]) else { continue }
            print("live rain at", c, "service", v / 25.4, "ours", r.at(q, hours: 72) as Any)
            XCTAssertEqual(try XCTUnwrap(r.at(q, hours: 72)), v / 25.4, accuracy: 0.3)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 0)
        let week = try XCTUnwrap(r.week)
        XCTAssertLessThan(now.timeIntervalSince(week.ends), 60 * 3600)
        print("live week ends", week.ends, "most", week.inches.compactMap { $0 }.max() as Any, "unknown", week.inches.filter { $0 == nil }.count, "older here", r.older(p) as Any)
        let radar = try await GridFeed.loadRadar(GridBox(around: p, lonDegrees: 2.4, latDegrees: 1.8, step: 0.02), http: http)
        XCTAssertTrue(radar.isFresh(now), "\(radar.at)")
        print("live radar cells 40 dBZ and up:", radar.dbz.filter { $0 >= 40 }.count, "gauges", try FloodFeeds.gauges(try await http.fetch(FloodFeeds.gaugesURL(around: here)).data).count,
              "rising", try await FloodFeeds.loadRising(around: GeoPoint(lat: 31.4, lon: -87.3), http: http).list.count)
        // Shared cloud addresses are often over Open-Meteo's free limit, so this part only reports.
        do { print("live ground:", try GroundFeed.parse(try await http.fetch(GroundFeed.url(around: here)).data, now: now).map(\.state)) } catch { print("live ground failed:", error.localizedDescription) }
    }

    // MARK: Marks, settings, limits

    func testMarksAreKept() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("marks-\(UUID().uuidString)/marks.json")
        let m = HazardMark(kind: .muddy, point: here, at: june)
        let a = HazardMarks(url: url)
        XCTAssertTrue(a.add(m) && a.add(m))
        XCTAssertEqual(HazardMarks(url: url).all, [m])
        XCTAssertTrue(a.remove(m.id))
        XCTAssertEqual(HazardMarks(url: url).all, [])
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func testClosuresGoFirst() throws {
        var gate = DrivingAlertGate()
        let g = try store(roads: gravel())
        g.rain = rain(1, 2.5, 2.5, 2.5, at: june)
        let closed = DrivingAlert(id: "c", title: "Road closed ahead", spoken: "Road closed ahead", miles: 9, systemImage: "nosign", priority: 3)
        let mine = g.waterAlerts(drive(GeoPoint(lat: 47.19, lon: -97.2)), now: june, layerID: "w") + g.mudAlerts(drive(), now: june, layerID: "m")
        XCTAssertEqual(mine.count, 2)
        XCTAssertEqual(gate.next(mine + [closed], now: june, mayTalk: true).say?.id, "c")
    }

    func testBoxesStayPut() throws {
        let g = try store()
        g.rain = rain(0, 0, 0, 0, at: june)
        XCTAssertEqual(g.rainBox(for: GeoPoint(lat: 47.5, lon: -97.5)), g.rain!.box)
        XCTAssertNotEqual(g.rainBox(for: GeoPoint(lat: 46.2, lon: -97.2)), g.rain!.box)
        let b = g.rain!.box
        XCTAssertEqual(b.index(b.center(1234)), 1234)
    }
}

/// Answers from memory.
struct Canned: HazardFetching {
    var answer: @Sendable (URL) -> Data
    init(_ answer: @escaping @Sendable (URL) -> Data) { self.answer = answer }
    func fetch(_ url: URL, json body: Data?) async throws -> HazardReply { HazardReply(data: answer(url)) }
}
