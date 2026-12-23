import XCTest
import ChaseKit
import StormRadioCore
import MapCore
@testable import PlacesCore

private let central = TimeZone(identifier: "America/Chicago")!
private let mountain = TimeZone(identifier: "America/Denver")!

/// A moment given as Central time.
func at(_ s: String, _ tz: TimeZone = central) -> Date {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = tz
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.date(from: s)!
}

final class OpeningHoursTests: XCTestCase {
    // 2026-12-23 is a Wednesday.
    func state(_ h: String, _ t: String) -> OpeningHours.State? { OpeningHours(h)?.state(at: at(t), timeZone: central) }

    func testAlwaysOpenForms() {
        for h in ["24/7", "Mo-Su 00:00-24:00", "00:00-24:00", "Mo-Su,PH 00:00-24:00", "Mo-Su 00:00-00:00"] {
            XCTAssertEqual(OpeningHours(h)?.always, true, h)
            XCTAssertEqual(state(h, "2026-12-23 03:00"), .open(closesIn: nil), h)
        }
    }

    func testDaysAndTimes() {
        let h = "Mo-Fr 06:00-22:00; Sa 07:00-20:00; Su off"
        XCTAssertEqual(state(h, "2026-12-23 21:15"), .open(closesIn: 45))
        XCTAssertEqual(state(h, "2026-12-23 22:00"), .closed(opensIn: 480))
        XCTAssertEqual(state(h, "2026-12-26 20:00"), .closed(opensIn: 34 * 60))      // Saturday night → Monday 6 AM
        XCTAssertEqual(state(h, "2026-12-27 12:00"), .closed(opensIn: 18 * 60))
        XCTAssertEqual(state("Mo-Sa 06:00-12:00,13:00-18:00", "2026-12-23 12:30"), .closed(opensIn: 30))
    }

    func testPastMidnightAndAroundTheWeek() {
        XCTAssertEqual(state("Mo-Su 18:00-02:00", "2026-12-24 01:30"), .open(closesIn: 30))
        XCTAssertEqual(state("Su 18:00-02:00", "2026-12-28 01:00"), .open(closesIn: 60))      // Sunday night into Monday
        XCTAssertEqual(state("Su 18:00-02:00", "2026-12-27 23:00"), .open(closesIn: 180))
        XCTAssertEqual(state("Fr-Mo 08:00-17:00", "2026-12-27 09:00"), .open(closesIn: 480))
        XCTAssertEqual(state("Mo-Su 05:00-24:00", "2026-12-23 23:30"), .open(closesIn: 30))
    }

    func testUnreadableHoursAreUnknownNotGuessed() {
        for h in ["", "sunrise-sunset", "Mo-Fr 08:00+", "Apr-Oct 06:00-22:00", "\"call first\"", "Mo-Fr 6am-10pm", "week 1-20 Mo 08:00-12:00",
                  "Mo-Fr 08:00-17:00 \"card only after\"", "PH off", "Mo-Xx 08:00-10:00", "Mo[1] 08:00-10:00"] {
            XCTAssertNil(OpeningHours(h), h)
        }
    }

    func testHolidayRulesDontChangeTheWeek() {
        XCTAssertEqual(state("Mo-Su 06:00-22:00; PH off", "2026-12-23 12:00"), .open(closesIn: 600))
    }

    func testPlaceUsesItsOwnTimeZone() {
        var p = PlaceItem(kind: .gas, id: "x", point: GeoPoint(lat: 46.88, lon: -102.79), zone: "America/Denver", hours: "Mo-Su 06:00-22:00")
        XCTAssertEqual(p.openState(at: at("2026-12-23 22:30"))?.isOpen, true)       // 9:30 PM Mountain
        p.z = nil
        XCTAssertEqual(p.openState(at: at("2026-12-23 22:30"))?.isOpen, false)
    }

    func testHolidays() {
        XCTAssertEqual(OpeningHours.holiday(on: at("2026-12-24 08:00"), timeZone: central), "Christmas Eve")
        XCTAssertEqual(OpeningHours.holiday(on: at("2026-11-26 08:00"), timeZone: central), "Thanksgiving")
        XCTAssertNil(OpeningHours.holiday(on: at("2026-12-23 08:00"), timeZone: central))
        XCTAssertNil(OpeningHours.holiday(on: at("2026-12-24 00:30"), timeZone: mountain))      // still the 23rd there
    }
}

final class ClearanceTests: XCTestCase {
    func testClearance() {
        XCTAssertEqual(Clearance.check(nil, truckInches: 78), .unknown)
        XCTAssertEqual(Clearance.check(6.4, truckInches: 78), .tooLow(feet: 6.4))
        XCTAssertEqual(Clearance.check(6.5, truckInches: 78), .tight(feet: 6.5))
        XCTAssertEqual(Clearance.check(7, truckInches: 78), .fits(feet: 7))
        XCTAssertTrue(Clearance.unknown.text(truckInches: 78).hasPrefix("Unknown"))
        XCTAssertEqual(PlacesSettings.heightText(inches: 78), "6 ft 6 in")
        XCTAssertEqual(PlacesSettings.heightText(feet: 7), "7 ft")
    }
}

// MARK: - Last gas

/// Builds graph files from towns on straight roads.
private struct Roads {
    var nodes: [GeoPoint] = []
    var file: FuelGraphFile

    init(_ state: String, nodes: [GeoPoint], edges: [(Int, Int, [GeoPoint])], ends: [Int] = [], stations: [(id: String, edge: Int, at: Double)] = []) {
        func q(_ v: Double) -> Int { Int((v * 1e5).rounded()) }
        var lat: [Int] = [], lon: [Int] = [], pa = 0, po = 0
        for n in nodes { lat.append(q(n.lat) - pa); lon.append(q(n.lon) - po); pa = q(n.lat); po = q(n.lon) }
        var m: [Int] = [], n: [Int] = [], g: [Int] = []
        for (a, b, mid) in edges {
            let pts = [nodes[a]] + mid + [nodes[b]]
            m.append(Int((zip(pts, pts.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) } * 1609.344).rounded()))
            n.append(mid.count)
            var la = q(nodes[a].lat), lo = q(nodes[a].lon)
            for p in mid { g += [q(p.lat) - la, q(p.lon) - lo]; la = q(p.lat); lo = q(p.lon) }
        }
        file = FuelGraphFile(format: FuelGraphFile.formatName, version: 1, state: state, dataVersion: "2026-12-23", lat: lat, lon: lon, end: ends,
                             a: edges.map(\.0), b: edges.map(\.1), m: m, n: n, g: g, sid: stations.map(\.id), se: stations.map(\.edge),
                             sm: stations.map { Int(Double(m[$0.edge]) * $0.at) }, so: stations.map { _ in 0 })
        self.nodes = nodes
    }
}

private let start = GeoPoint(lat: 48, lon: -100)
/// `miles` east and north of the start.
private func pt(_ e: Double, _ n: Double = 0) -> GeoPoint { Geo.unproject(Geo.LocalXY(x: e, y: n), origin: start) }

final class LastGasTests: XCTestCase {
    /// A highway going east with gas at 5, 6 and 70 miles, and a side road north at mile 40 with gas 5 miles up it.
    private func highway(side: Bool = false) -> Roads {
        Roads("ND", nodes: [pt(0), pt(40), pt(100), pt(40, 60)], edges: [(0, 1, [pt(20)]), (1, 2, []), (1, 3, [])],
              stations: [("a", 0, 5.0 / 40), ("b", 0, 6.0 / 40), ("c", 1, 0.5)] + (side ? [("d", 2, 5.0 / 60)] : []))
    }

    private func gas(_ id: String, hours: String? = nil) -> PlaceItem {
        PlaceItem(kind: .gas, id: id, point: start, name: "Station \(id.uppercased())", town: "Towner", hours: hours)
    }

    private func warn(_ g: FuelGraph, from p: GeoPoint, heading: Double = 90, hours: [String: String] = [:], marks: [String: StationMark] = [:],
                      left: Double? = nil, now: Date = at("2026-12-23 12:00")) -> LastGas.Warning? {
        guard let a = g.ahead(from: p, heading: heading) else { return nil }
        return LastGas.evaluate(a, station: { self.gas($0, hours: hours[$0]) }, mark: { marks[$0] }, speedMPH: 60, now: now, threshold: 40, rangeLeft: left)
    }

    func testStationsAheadInOrder() {
        let g = FuelGraph([highway().file])
        let a = g.ahead(from: pt(2), heading: 90)!
        XCTAssertEqual(a.stations.map(\.stationID), ["a", "b", "c"])
        XCTAssertEqual(a.stations.map(\.miles)[0], 3, accuracy: 0.1)
        XCTAssertEqual(a.stations.map(\.miles)[2], 68, accuracy: 0.3)
        XCTAssertNil(a.dataEndsMiles)
        // Going the other way they're all behind.
        XCTAssertEqual(g.ahead(from: pt(2), heading: 270)!.stations, [])
        XCTAssertNil(g.ahead(from: pt(2, 30), heading: 90))
    }

    func testLastGasNamesTheLastStationInTown() {
        guard case .last(let s, let miles, let gap, let atLeast)? = warn(FuelGraph([highway().file]), from: pt(2)) else { return XCTFail() }
        XCTAssertEqual(s.id, "b")
        XCTAssertEqual(miles, 4, accuracy: 0.1)
        XCTAssertEqual(gap, 64, accuracy: 0.5)
        XCTAssertFalse(atLeast)
    }

    func testSideRoadGasMakesItFine() {
        // d is 39 miles after b by road, up the side road.
        XCTAssertNil(warn(FuelGraph([highway(side: true).file]), from: pt(2)))
    }

    func testAlreadyPastTheLastStation() {
        guard case .none(let gap, let atLeast, let next)? = warn(FuelGraph([highway().file]), from: pt(10)) else { return XCTFail() }
        XCTAssertEqual(next?.id, "c")
        XCTAssertEqual(gap, 60, accuracy: 0.5)
        XCTAssertFalse(atLeast)
        XCTAssertNil(warn(FuelGraph([highway().file]), from: pt(45)))      // 25 miles to go: no warning
    }

    func testClosedStationsDontCountUnknownHoursDo() {
        let g = FuelGraph([highway().file])
        // b closes before you get there, so a is the last one.
        guard case .last(let s, _, _, _)? = warn(g, from: pt(2), hours: ["b": "Mo-Su 06:00-12:02"]) else { return XCTFail() }
        XCTAssertEqual(s.id, "a")
        let closed = StationMark(tags: [.closed], name: "B", point: start)
        guard case .last(let s2, _, _, _)? = warn(g, from: pt(2), marks: ["b": closed]) else { return XCTFail() }
        XCTAssertEqual(s2.id, "a")
        // c opens at 1 PM; you arrive 1:08.
        guard case .last(_, _, let gap, _)? = warn(g, from: pt(2), hours: ["c": "Mo-Su 13:00-14:00"]) else { return XCTFail() }
        XCTAssertEqual(gap, 64, accuracy: 0.5)
        guard case .last(_, _, let gap2, let atLeast)? = warn(g, from: pt(2), hours: ["c": "Mo-Su 14:00-15:00"]) else { return XCTFail() }
        XCTAssertTrue(atLeast)
        XCTAssertGreaterThan(gap2, 100)
    }

    func testFuelRange() {
        let g = FuelGraph([highway().file])
        guard case .range(let next, let gap, let left)? = warn(g, from: pt(45), left: 20) else { return XCTFail() }
        XCTAssertEqual(next?.id, "c")
        XCTAssertEqual(gap, 25, accuracy: 0.5)
        XCTAssertEqual(left, 20)
        XCTAssertNil(warn(g, from: pt(45), left: 60))
    }

    func testNothingIsClaimedPastTheStateLine() {
        // The road leaves the state after 20 miles.
        let west = Roads("ND", nodes: [pt(0), pt(20)], edges: [(0, 1, [])], ends: [1])
        let alone = FuelGraph([west.file])
        XCTAssertEqual(alone.openEnds, 1)
        XCTAssertEqual(alone.ahead(from: pt(1), heading: 90)!.dataEndsMiles!, 19, accuracy: 0.1)
        XCTAssertNil(warn(alone, from: pt(1)))
        // With the next state's file the road goes on: its way starts a bit before the line.
        let east = Roads("MN", nodes: [pt(18), pt(90)], edges: [(0, 1, [])], ends: [0], stations: [("m", 0, (75.0 - 18) / 72)])
        let both = FuelGraph([west.file, east.file])
        XCTAssertEqual(both.openEnds, 0)
        let a = both.ahead(from: pt(1), heading: 90)!
        XCTAssertNil(a.dataEndsMiles)
        XCTAssertEqual(a.stations.first?.stationID, "m")
        XCTAssertEqual(a.stations.first?.miles ?? 0, 74, accuracy: 0.3)
        // And back the other way.
        XCTAssertNotNil(both.ahead(from: pt(30), heading: 270))
    }

    /// The cases of the pull request's review.
    func testABendInTheRoadHidesNothing() {
        // The road turns south for 10 miles, then east again; the gas is 25 miles on.
        let r = Roads("ND", nodes: [pt(0), pt(100, -10)], edges: [(0, 1, [pt(10), pt(10, -10)])], stations: [("a", 0, 25.0 / 110)])
        let g = FuelGraph([r.file])
        for (p, h) in [(pt(5), 90.0), (pt(10, -3), 180), (pt(10, -3), 135)] { XCTAssertNil(warn(g, from: p, heading: h), "\(h)") }
        XCTAssertEqual(g.ahead(from: pt(10, -3), heading: 180)!.stations.map(\.stationID), ["a"])
        // Turned around there, it's behind him.
        let back = g.ahead(from: pt(10, -3), heading: 0)!
        XCTAssertEqual(back.stations, [])
        XCTAssertEqual(back.behind.map(\.stationID), ["a"])
    }

    func testAcrossTheRiverIsNotNear() {
        // z is 3 miles away in a straight line, 63 by road; y is 20 miles back.
        let r = Roads("ND", nodes: [pt(0), pt(30), pt(60)], edges: [(0, 1, []), (1, 2, [pt(30, 3)])], stations: [("y", 0, 5.0 / 30), ("z", 1, 1)])
        var file = r.file
        file.m[1] = Int(60 * 1609.344)
        file.sm[1] = Int(33 * 1609.344)
        let a = FuelGraph([file]).ahead(from: pt(25), heading: 90)!
        let n = LastGas.nearest(a) { id, _ in self.gas(id) }!
        XCTAssertEqual(n.station.id, "y")
        XCTAssertEqual(n.miles, 20, accuracy: 0.3)
        XCTAssertTrue(n.behind)
    }

    func testTheNextStateHidesBehindTheTown() {
        // A town at a dead end, with a road into a state that has no file: reached sooner by turning around.
        let r = Roads("ND", nodes: [pt(0), pt(10), pt(4, -8), pt(20)], edges: [(0, 1, []), (0, 2, []), (1, 2, []), (1, 3, [])], ends: [2],
                      stations: [("a", 0, 0.5)])
        XCTAssertNil(warn(FuelGraph([r.file]), from: pt(3)))
    }

    /// The files' roads all end a mile on (Fort Yates); the real one goes on as a small road.
    func testNothingIsClaimedWhereEveryRoadEnds() {
        let r = Roads("ND", nodes: [pt(0), pt(80), pt(81)], edges: [(0, 1, []), (1, 2, [])], stations: [("a", 0, 79.5 / 80)])
        let g = FuelGraph([r.file])
        let a = g.ahead(from: pt(79), heading: 90)!
        XCTAssertTrue(a.roadsEnd)
        XCTAssertLessThan(a.searchedMiles, 4)
        for left in [nil, 0, 1, 30.0] {
            if case .range(let next, _, _)? = warn(g, from: pt(79), left: left) { XCTAssertEqual(next?.id, "a") }     // a's known
            XCTAssertNil(warn(g, from: pt(80), left: left), "\(left ?? -1)")
        }
        XCTAssertFalse(g.ahead(from: pt(79), heading: 270)!.roadsEnd && g.ahead(from: pt(79), heading: 270)!.searchedMiles > 81)
    }

    func testOneBadCheckChangesNothing() {
        var g = PlacesStore.GapState()
        let t = at("2026-12-23 12:00"), b = gas("b", hours: "24/7"), c = gas("c", hours: "24/7")
        func check(_ w: LastGas.Warning?, _ mile: Double) { g.settle(.init(warning: w), odometer: mile, now: t.addingTimeInterval(mile * 60)) }
        check(.last(station: b, miles: 4, gap: 60, atLeast: false), 0)
        XCTAssertNil(g.offer)
        check(.last(station: b, miles: 3.5, gap: 60, atLeast: false), 0.5)
        let said = g.offer
        XCTAssertNotNil(said)
        check(.none(gap: 120, atLeast: true, next: nil), 1)         // one bad check
        XCTAssertEqual(g.offer, said)
        check(nil, 1.5)
        XCTAssertEqual(g.offer, said)
        check(.last(station: b, miles: 2, gap: 60, atLeast: false), 2)
        XCTAssertEqual(g.offer, said)
        check(.none(gap: 61.5, atLeast: false, next: c), 2.5)       // two that agree: passed b
        XCTAssertEqual(g.offer?.id, said?.id)
        XCTAssertTrue(g.offer!.spoken.hasPrefix("No gas ahead for 61"))
        check(nil, 3); check(nil, 3.5)
        XCTAssertNil(g.offer)
    }

    func testEmptyTankIsSaidOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Gas every 20 miles, never tapping "I just filled up".
        let r = Roads("ND", nodes: [pt(0), pt(200)], edges: [(0, 1, [pt(100)])], stations: (1...9).map { ("s\($0)", 0, Double($0) * 0.1) })
        let g = dir.appendingPathComponent("places-nd-fuelgraph.json"), p = dir.appendingPathComponent("places-nd-points.json")
        try JSONEncoder().encode(r.file).write(to: g)
        try JSONEncoder().encode(PlacesFile(state: "ND", dataVersion: "2026-12-23", items: (1...9).map { gas("s\($0)") })).write(to: p)
        let store = PlacesStore(mine: MyPlacesStore(url: nil))
        XCTAssertEqual(store.load([g, p]), [:])
        store.settings.tankRangeMiles = 300
        var said: [(mile: Double, text: String)] = [], ids = Set<String>()
        for k in 0..<350 {
            let mile = 1 + Double(k) * 0.5, since = mile < 120 ? 320 + mile : mile + 181       // tapped in between, and empty again
            let c = AheadContext(position: pt(mile), heading: 90, speedMPH: 60, time: at("2026-12-23 12:00").addingTimeInterval(mile * 60))
            _ = store.lastGasAlerts(c, milesSinceFill: { since })
            store.waitForCheck()
            for a in store.lastGasAlerts(c, milesSinceFill: { since }) where ids.insert(a.id).inserted { said.append((mile, a.spoken)) }
        }
        let empty = said.filter { $0.text.contains("may be out of gas") }
        XCTAssertEqual(empty.filter { $0.mile < 120 }.count, 1, "\(said)")
        XCTAssertEqual(empty.filter { $0.mile > 120 }.count, 1, "\(said)")
    }

    func testMarinasDontCount() {
        var s = gas("m", hours: "24/7")
        s.n = "ARCO SPIRIT LAKE MARINA"
        XCTAssertFalse(LastGas.usable(s, mark: nil, miles: 1, speedMPH: 60, now: at("2026-12-23 12:00")))
        for (n, ok) in [("Shell (Trucks)", false), ("Sinclair - Diesel Pumps", false), ("Hasty Truck Stop", true), ("Truck Town Travel Plaza", true)] {
            s.n = n
            XCTAssertEqual(LastGas.usable(s, mark: nil, miles: 1, speedMPH: 60, now: at("2026-12-23 12:00")), ok, n)
        }
    }

    func testHolidayIsSaid() {
        let w = LastGas.Warning.last(station: gas("b", hours: "24/7"), miles: 4, gap: 64.4, atLeast: false)
        XCTAssertEqual(LastGas.alert(w, now: at("2026-12-25 12:00")).spoken,
                       "Last gas for 64 miles: Station B in Towner, in 4 miles. It's Christmas Day, so stations may be closed.")
        XCTAssertFalse(LastGas.alert(w, now: at("2026-12-23 12:00")).spoken.contains("closed"))
    }

    func testOneMileAndOneName() {
        var s = gas("b", hours: "24/7")
        s.t = "Twin Buttes / cuuk gaamaaʔuush / Tííru’pa Pshíí Wóónis"
        let a = LastGas.alert(.none(gap: 50, atLeast: false, next: nil), nearest: .init(station: s, miles: 0.6, behind: true), now: at("2026-12-23 12:00"))
        XCTAssertEqual(a.spoken, "No gas ahead for 50 miles. The nearest by road is Station B in Twin Buttes, 1 mile behind you.")
    }

    /// Two states whose roads end on the same spot, as ND and MN do at the Red River: the search must stop.
    func testRoadsThatEndOnEachOther() {
        for k in 1...300 {
            let x = 7 + Double(k) * 0.0371, y = x + 3 + Double(k) * 0.0173
            let west = Roads("ND", nodes: [pt(0), pt(x)], edges: [(0, 1, [])], ends: [1])
            let east = Roads("MN", nodes: [pt(x), pt(y)], edges: [(0, 1, [])], ends: [0], stations: [("m", 0, 0.5)])
            let g = FuelGraph([west.file, east.file])
            XCTAssertEqual(g.openEnds, 0)
            XCTAssertEqual(g.ahead(from: pt(1), heading: 90)?.stations.map(\.stationID), ["m"])
            XCTAssertEqual(g.ahead(from: pt(1), heading: 270)?.stations, [])
        }
    }

    func testBrokenFilesAreRefused() throws {
        var f = highway().file
        f.b[0] = 99
        XCTAssertThrowsError(try FuelGraphFile.read(JSONEncoder().encode(f)))
        f = highway().file
        f.version = 2
        XCTAssertThrowsError(try FuelGraphFile.read(JSONEncoder().encode(f)))
        XCTAssertNoThrow(try FuelGraphFile.read(JSONEncoder().encode(highway().file)))
    }

    func testWording() {
        let a = LastGas.alert(.last(station: gas("b"), miles: 4, gap: 64.4, atLeast: false), now: at("2026-12-23 12:00"))
        XCTAssertEqual(a.title, "Last gas for 64 mi · Station B, 4.0 mi")
        XCTAssertEqual(a.spoken, "Last gas for 64 miles: Station B in Towner, in 4 miles, hours unknown.")
        let n = LastGas.alert(.none(gap: 80, atLeast: true, next: nil), nearest: .init(station: gas("z", hours: "24/7"), miles: 9.2, behind: true),
                              now: at("2026-12-23 12:00"))
        XCTAssertEqual(n.spoken, "No gas ahead for at least 80 miles. The nearest by road is Station Z in Towner, 10 miles behind you.")
        XCTAssertTrue(LastGas.alert(.range(next: gas("c"), gap: 25, left: 20)).spoken.hasPrefix("Check your fuel gauge."))
    }

    func testAlertsAreGivenOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let g = dir.appendingPathComponent("places-nd-fuelgraph.json"), p = dir.appendingPathComponent("places-nd-points.json")
        try JSONEncoder().encode(highway().file).write(to: g)
        try JSONEncoder().encode(PlacesFile(state: "ND", dataVersion: "2026-12-23", items: ["a", "b", "c"].map { gas($0) })).write(to: p)
        let store = PlacesStore(mine: MyPlacesStore(url: nil))
        XCTAssertEqual(store.load([g, p, dir.appendingPathComponent("places-xx-points.json")]).count, 1)
        XCTAssertEqual(store.items.count, 3)
        let t0 = at("2026-12-23 12:00")
        func offered(_ mile: Double) -> [DrivingAlert] {
            let c = AheadContext(position: pt(mile), heading: 90, speedMPH: 60, time: t0.addingTimeInterval(mile * 60))
            _ = store.lastGasAlerts(c, milesSinceFill: { nil })
            store.waitForCheck()                                   // the check runs in the background
            return store.lastGasAlerts(c, milesSinceFill: { nil })
        }
        XCTAssertEqual(offered(2), [])                             // it takes two checks to be sure
        let first = offered(2.6)
        XCTAssertEqual(first.count, 1)
        XCTAssertTrue(first[0].spoken.hasPrefix("Last gas for 63 miles: Station B"), first[0].spoken)
        // It stays on offer, under the same id, for the radio to say when it's quiet, past the station too.
        for m in [3.2, 5.0, 8.0, 12.0] { XCTAssertEqual(offered(m).map(\.id), first.map(\.id), "mile \(m)") }
        XCTAssertTrue(offered(12.6)[0].spoken.hasPrefix("No gas ahead for 57 miles"))
        XCTAssertEqual(offered(18), [])                            // after 14 minutes it's old news
        XCTAssertEqual(offered(25), [])
        let ctx = AheadContext(position: pt(2), heading: 90, speedMPH: 60, time: t0)
        XCTAssertNotNil(store.lastGas(ctx))
        store.settings.lastGasOn = false
        XCTAssertNil(store.lastGas(ctx))
    }
}

// MARK: - Hexagons and score

final class ChaseabilityTests: XCTestCase {
    /// The same numbers are checked in data/pipelines/places/tests/test_places.py.
    func testSameIdsAsThePipeline() {
        let pts = [(47.92, -97.03), (41.25, -96.0), (46.0, -103.9), (44.0, -100.0)].map { GeoPoint(lat: $0.0, lon: $0.1) }
        XCTAssertEqual(pts.map(HexGrid.cell), [1_993_145, 2_286_899, 1_747_074, 2_001_000])
        XCTAssertEqual(HexGrid.center(1_993_145).lat, 47.934017, accuracy: 1e-5)
        XCTAssertEqual(HexGrid.center(1_993_145).lon, -97.036712, accuracy: 1e-5)
    }

    func testDrivenLineFillsTheHexagonsBetween() {
        let c = HexGrid.cells(along: [pt(0), pt(20)])
        XCTAssertGreaterThanOrEqual(c.count, 8)
    }

    func testScoreAndExpressionAgree() {
        let s = ChaseScore(settings: .defaults, driven: [7], signal: [7: 50, 9: 100])
        let cases: [(parts: [ChasePart: Double], hex: Int)] = [
            ([.roads: 100, .grid: 90, .surface: 60, .trees: 98, .terrain: 95, .rivers: 100, .maintenance: 100], 7),
            ([.roads: 10, .trees: 100, .terrain: 100, .rivers: 100], 8),
            ([.roads: 70, .surface: 20, .trees: 40], 9),
            ([.roads: 100, .grid: 100, .surface: 100, .trees: 100, .terrain: 100, .rivers: 100, .maintenance: 100], 7),
        ]
        for c in cases {
            let props = Dictionary(uniqueKeysWithValues: c.parts.map { ($0.key.rawValue, $0.value) })
            XCTAssertEqual(eval(s.expression, props, c.hex), Double(s.score(parts: c.parts, hex: c.hex)!), accuracy: 0.51)
        }
        XCTAssertEqual(s.score(parts: cases[1].parts, hex: 8), 40)          // open and flat, but no roads
        XCTAssertNil(s.score(parts: [:], hex: 1))
    }

    /// Just enough of MapLibre's expressions to check ours.
    private func eval(_ e: JSONValue, _ p: [String: Double], _ id: Int) -> Double { value(e, p, id) ?? .nan }

    private func value(_ e: JSONValue, _ p: [String: Double], _ id: Int) -> Double? {
        if let d = e.doubleValue { return d }
        guard let a = e.arrayValue, let op = a[0].stringValue else { return nil }
        let rest = Array(a.dropFirst())
        func v(_ i: Int) -> Double? { value(rest[i], p, id) }
        switch op {
        case "+": return rest.reduce(0) { $0 + (value($1, p, id) ?? .nan) }
        case "*": return rest.reduce(1) { $0 * (value($1, p, id) ?? .nan) }
        case "/": return v(0)! / v(1)!
        case "min": return rest.compactMap { value($0, p, id) }.min()
        case "max": return rest.compactMap { value($0, p, id) }.max()
        case "id": return Double(id)
        case "get": return p[rest[0].stringValue!]
        case "has": return p[rest[0].stringValue!] == nil ? 0 : 1
        case "coalesce": return rest.lazy.compactMap { self.value($0, p, id) }.first
        case "case": return v(0)! == 1 ? v(1) : v(2)
        case "match":
            let x = v(0)!
            var i = 1
            while i + 1 < rest.count {
                let labels = rest[i].arrayValue ?? [rest[i]]
                if labels.contains(where: { $0.doubleValue == x }) { return v(i + 1) }
                i += 2
            }
            return v(rest.count - 1)
        default: XCTFail("expression \(op)"); return nil
        }
    }

    func testHexCardSaysNoData() {
        let f = MapFeature(properties: ["rd": 80, "dens": 1.7, "tr": 100, "trp": 0], featureID: "8", tap: start, styleLayerID: "places.chaseability.fill.nd")
        let c = PlaceCards.hexagon(f, score: ChaseScore(settings: .defaults))
        XCTAssertEqual(c.title, "Chaseability 88 of 100")
        XCTAssertEqual(c.rows.first { $0.label == ChasePart.signal.title }?.value, "No data")
        XCTAssertEqual(c.rows.first { $0.label == ChasePart.surface.title }?.value, "No data")
    }
}

// MARK: - Layers, cards, marks

final class PlacesLayerTests: XCTestCase {
    private func store(_ items: [PlaceItem], mine: MyPlacesStore = MyPlacesStore(url: nil)) throws -> PlacesStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString.prefix(4))-points.json")
        try JSONEncoder().encode(PlacesFile(state: "ND", dataVersion: "2026-12-23", items: items)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let s = PlacesStore(mine: mine)
        XCTAssertEqual(s.load([url]), [:])
        return s
    }

    private let items = [
        PlaceItem(kind: .gas, id: "open", point: pt(1), brand: "Cenex", hours: "24/7", pay: "likely", diesel: true),
        PlaceItem(kind: .gas, id: "closed", point: pt(2), name: "Joe's", hours: "Mo-Su 06:00-08:00"),
        PlaceItem(kind: .gas, id: "unknown", point: pt(3), name: "Co-op", canopyMapped: true),
        PlaceItem(kind: .garage, id: "low", point: pt(4), what: "Parking garage", clearanceFeet: 6.2),
        PlaceItem(kind: .garage, id: "high", point: pt(5), what: "Parking garage", clearanceFeet: 7.5),
        PlaceItem(kind: .carwash, id: "wash", point: pt(6), what: "Car wash"),
        PlaceItem(kind: .sturdy, id: "school", point: pt(7), what: "School", name: "Rugby High School"),
        PlaceItem(kind: .rest, id: "rest", point: pt(8), what: "Rest area"),
    ]
    private let noon = at("2026-12-23 12:00")

    private func ids(_ b: GeoJSONBuilder) -> [String] { b.features.compactMap { $0["properties"]?["pid"]?.stringValue } }

    func testGasFilters() throws {
        let s = try store(items)
        XCTAssertEqual(ids(GasLayer.geoJSON(s, now: noon)), ["open", "closed", "unknown"])
        s.settings.hideClosed = true
        XCTAssertEqual(ids(GasLayer.geoJSON(s, now: noon)), ["open", "unknown"])        // unknown hours stay
        s.settings = .defaults
        s.settings.only24h = true
        XCTAssertEqual(ids(GasLayer.geoJSON(s, now: noon)), ["open"])
        s.settings = .defaults
        s.settings.onlyPayAtPump = true
        XCTAssertEqual(ids(GasLayer.geoJSON(s, now: noon)), ["open"])
        s.mine.change { $0.stations["unknown"] = StationMark(tags: [.payAtPump], name: "Co-op", point: pt(3)) }
        XCTAssertEqual(ids(GasLayer.geoJSON(s, now: noon)), ["open", "unknown"])
    }

    func testCoverFiltersKeepUnknownClearance() throws {
        let s = try store(items)
        s.settings.hideTooLow = true
        XCTAssertEqual(ids(HailCoverLayer.geoJSON(s, now: noon)), ["open", "closed", "unknown", "high", "wash", "school"])
        s.settings.hiddenCover = ["gas"]
        XCTAssertEqual(ids(HailCoverLayer.geoJSON(s, now: noon)), ["high", "wash", "school"])
        s.settings.truckHeightInches = 96
        XCTAssertEqual(ids(HailCoverLayer.geoJSON(s, now: noon)), ["wash", "school"])
    }

    func testCardsSayUnknown() {
        let c = PlaceCards.gas(items[2], mark: nil, now: noon, you: MapYou())
        XCTAssertEqual(c.rows.map(\.value), ["Hours unknown", "Unknown", "Unknown"])
        let g = PlaceCards.cover(items[5], truckInches: 78, sturdy: (items[6], 1, 90), now: noon, you: MapYou())
        XCTAssertTrue(g.rows.contains(.init("Clearance", "Unknown. Check the sign before you drive in.")))
        XCTAssertTrue(g.rows.contains(.init("Tornado? Go inside", "Rugby High School, 1.0 mi E")))
        for i in items where i.kind?.isHailCover == true {
            XCTAssertTrue(PlaceCards.cover(i, truckInches: 78, sturdy: nil, now: noon).text?.contains("Never park under an overpass") == true)
        }
        XCTAssertTrue(PlaceCards.cover(items[3], truckInches: 78, sturdy: nil).rows.contains { $0.value.contains("TOO LOW") })
    }

    func testMarkBeatsTheData() {
        let m = StationMark(tags: [.closed, .insideOnly], name: "Cenex", point: start)
        let c = PlaceCards.gas(items[0], mark: m, now: noon, you: MapYou())
        XCTAssertTrue(c.rows.contains(.init("Your mark", "Closed for good")))
        XCTAssertTrue(c.rows.contains(.init("Pay at the pump", "No, pay inside (your mark)")))
        var t = StationMark(name: "x", point: start)
        t.toggle(.payAtPump); t.toggle(.insideOnly)
        XCTAssertEqual(t.tags, [.insideOnly])
    }

    func testStyleIsAccepted() throws {
        let file = OfflineLayerFile(module: "places", name: "places-nd.pmtiles", url: URL(fileURLWithPath: "/tmp/places-nd.pmtiles"), region: "ND")
        let roads = OfflineLayerFile(module: "roads", name: "roads-nd.pmtiles", url: URL(fileURLWithPath: "/tmp/roads-nd.pmtiles"), region: "ND")
        let env = MapEnvironment(files: ["places": [file], "roads": [roads]])
        let s = try store(items)
        let layers: [any MapLayerModule] = [GasLayer(store: s), HailCoverLayer(store: s), OverpassesLayer(), PullOffsLayer(store: s), ViewpointsLayer(store: s),
                                            ChaseabilityLayer(score: ChaseScore(settings: .defaults, driven: [5]))]
        XCTAssertEqual(Set(layers.map(\.info.id)), Set(PlacesInfo.layers.map(\.id)))
        for l in layers {
            let src = Set(l.sources(in: env).map(\.id)), style = l.styleLayers(in: env), images = Set(l.images.map(\.name))
            XCTAssertFalse(style.isEmpty)
            for x in style {
                XCTAssertTrue(x.id.hasPrefix(l.info.id), x.id)
                XCTAssertTrue(src.contains(x.source ?? ""), x.id)
            }
            XCTAssertTrue(images.allSatisfy { $0.hasPrefix(l.info.id) })
        }
        // Every icon the live data asks for exists.
        let have = Set(layers.flatMap { $0.images.map(\.name) })
        for b in [GasLayer.geoJSON(s), HailCoverLayer.geoJSON(s), PullOffsLayer.geoJSON(s)] {
            for f in b.features { XCTAssertTrue(have.contains(f["properties"]?["icon"]?.stringValue ?? ""), "\(f)") }
        }
        XCTAssertEqual(ModuleRegistry([PlacesInfo.manifest]).problems, [])
    }

    func testViewToward() {
        var v = [Int](repeating: 0, count: 16)
        v[12] = 25; v[11] = 25; v[13] = 25
        XCTAssertEqual(ViewSpot.toward(12, v), 25)
        XCTAssertEqual(ViewSpot.toward(8, v), 0)
        v[11] = 0; v[13] = 0
        XCTAssertEqual(ViewSpot.toward(12, v), 13)                            // a slot between trees
        let c = PlaceCards.viewpoint(ViewSpot(point: start, road: "CR 5", surface: "gravel", riseFeet: 60, miles: v), toward: 8, you: MapYou())
        XCTAssertEqual(c.title, "View blocked to the south")
        XCTAssertEqual(PlaceCards.viewpoint(ViewSpot(point: start, road: "", surface: "", riseFeet: 60, miles: v), toward: -1).title, "Good view to the west, 13 mi")
    }

    func testRoutesRoundTrip() {
        for r in [PlacesRoute.station("atp-shell-1 2&3"), .pullOff("A-1"), .newPullOff(GeoPoint(lat: 47.5, lon: -98.25), name: "View from CR 5 & Hill"), .whoToCall] {
            XCTAssertTrue(r.route.hasPrefix("places:"))
            XCTAssertEqual(PlacesRoute(routeID: String(r.route.dropFirst(7))), r)
        }
    }

    func testMyPlacesAreKeptAndExported() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mine-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = MyPlacesStore(url: url)
        XCTAssertTrue(s.change { $0.pullOffs.append(PullOff(id: "1", created: at("2026-06-01 18:00"), point: pt(3), note: "wide approach", photos: ["a.jpg"])) })
        XCTAssertEqual(MyPlacesStore(url: url).contents, s.contents)
        let e = s.export(app: "test")
        XCTAssertEqual(e.marks.first?.label, "Pull-off: Wide shoulder")
        XCTAssertNotNil(e.extras["places"]?["pullOffs"])
        // A damaged file is set aside, not lost.
        try Data("{oops".utf8).write(to: url)
        let bad = MyPlacesStore(url: url)
        XCTAssertNotNil(bad.setAside)
        XCTAssertEqual(try Data(contentsOf: bad.setAside!), Data("{oops".utf8))
        try? FileManager.default.removeItem(at: bad.setAside!)
    }

    func testOneBadMarkDoesntLoseTheRest() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mine-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = """
        {"stations": {"a": {"lat": 47, "lon": -98, "tags": ["closed", "somethingNew"]}, "b": {"note": "no position"}},
         "pullOffs": [{"lat": 47, "lon": -98, "kind": "somethingNew", "photos": ["p.jpg"]}, 7]}
        """
        try Data(text.utf8).write(to: url)
        let s = MyPlacesStore(url: url)
        XCTAssertEqual(s.contents.stations.mapValues(\.tags), ["a": [.closed]])
        XCTAssertEqual(s.contents.pullOffs.map(\.kind), [.other])
        XCTAssertTrue(s.problem?.hasPrefix("2 of your saved") == true)
        XCTAssertEqual(try Data(contentsOf: s.setAside!), Data(text.utf8))
        XCTAssertEqual(s.unusedPhotos(of: ["x.jpg"]), [])                 // they may belong to what couldn't be read
        try? FileManager.default.removeItem(at: s.setAside!)
        let fine = MyPlacesStore(url: nil)
        fine.change { $0.pullOffs = [PullOff(point: pt(0), photos: ["p.jpg"])] }
        XCTAssertNil(fine.problem)
        XCTAssertEqual(fine.unusedPhotos(of: ["p.jpg", "x.jpg"]), ["x.jpg"])
    }

    func testPublicHolidayHours() {
        let h = OpeningHours("Mo-Fr 08:00-17:00; PH off")!
        XCTAssertEqual(h.state(at: at("2026-12-25 12:00"), timeZone: central), .closed(opensIn: nil))     // a Friday
        XCTAssertTrue(h.state(at: at("2026-12-23 12:00"), timeZone: central).isOpen)
        XCTAssertFalse(h.state(at: at("2026-05-25 12:00"), timeZone: central).isOpen)                     // Memorial Day
        XCTAssertFalse(OpeningHours("24/7; PH off")!.state(at: at("2026-12-25 12:00"), timeZone: central).isOpen)
        XCTAssertEqual(OpeningHours("24/7; PH 10:00-14:00")!.state(at: at("2026-12-25 12:00"), timeZone: central), .open(closesIn: 120))
        for h in ["Mo-Su,PH 00:00-24:00", "PH,Mo-Su 00:00-24:00", "24/7; PH 00:00-24:00"] {
            XCTAssertTrue(OpeningHours(h)!.always, h)
            XCTAssertEqual(OpeningHours(h)!.state(at: at("2026-12-25 23:30"), timeZone: central), .open(closesIn: nil), h)
        }
        XCTAssertEqual(OpeningHours("24/7 closed")!.state(at: at("2026-12-23 12:00"), timeZone: central), .closed(opensIn: nil))
        XCTAssertTrue(OpeningHours("Mo-Fr 08:00-17:00")!.state(at: at("2026-12-25 12:00"), timeZone: central).isOpen)
    }

    func testRiverGapSaysWhatIsKnown() {
        func text(_ p: [String: JSONValue]) -> String? {
            let f = MapFeature(properties: p.merging(["rd": 80, "rvn": "Missouri River"]) { a, _ in a }, featureID: "8", tap: start, styleLayerID: "places.chaseability.fill.nd")
            return PlaceCards.hexagon(f, score: ChaseScore(settings: .defaults)).rows.first { $0.value.contains("Missouri") }?.value
        }
        XCTAssertTrue(text(["rv": 50, "rvg": 10])?.contains("about 10 mi between crossings") == true)
        XCTAssertTrue(text(["rv": 90, "rvg": 4, "rva": 1])?.contains("at least 4 mi") == true)
        XCTAssertTrue(text([:])?.contains("isn't known") == true)
    }

    func testARoofSaysItMayBePrivate() {
        let r = PlaceItem(kind: .roof, id: "r", point: start, name: nil, town: "Rugby", hours: nil)
        XCTAssertEqual(PlaceCards.cover(r, truckInches: 78, sturdy: nil).rows.first { $0.label == "Access" }?.value, "May be private or in use: not checked")
    }

    func testSettingsKeepDefaultsForNewFields() throws {
        var c = ChaseSettings.defaults
        c.modules["places"] = ["truckHeightInches": 84]
        let s = c.module(PlacesSettings.self)
        XCTAssertEqual(s.truckHeightInches, 84)
        XCTAssertEqual(s.lastGasMiles, 40)
        XCTAssertEqual(s.weights, ChasePart.defaultWeights)
    }
}

/// A preset turns off every layer that isn't in it, and driving alerts only work while their layer is on.
final class PresetAlertTests: XCTestCase {
    func testNoPresetTurnsOffASafetyAlert() {
        let layers: [any MapLayerModule] = [GasLayer()]
        for preset in MapPreset.all {
            var s = MapSettings()
            s.apply(preset, layers: layers.map(\.info), members: Dictionary(uniqueKeysWithValues: layers.map { ($0.info.id, $0.presets) }), profile: "p")
            for l in layers { XCTAssertTrue(s.isVisible(l.info, profile: "p"), "\(preset.title) turns off \(l.info.id)") }
        }
    }
}
