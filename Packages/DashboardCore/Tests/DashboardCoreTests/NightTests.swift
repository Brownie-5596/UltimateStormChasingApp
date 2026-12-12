import XCTest
@testable import DashboardCore
import StormRadioCore
import ChaseKit

let omaha = GeoPoint(lat: 41.257, lon: -95.934)
let grandForks = GeoPoint(lat: 47.925, lon: -97.033)

final class AstroTests: XCTestCase {
    func testSunAtSolsticeNoon() {
        let s = Astro.sun(utc("2026-06-21T18:23:00Z"), at: omaha)
        XCTAssertEqual(s.altitude, 90 - 41.257 + 23.44, accuracy: 1.5)
        XCTAssertEqual(s.azimuth, 180, accuracy: 10)
        let morning = Astro.sun(utc("2026-06-21T13:00:00Z"), at: omaha)
        XCTAssertLessThan(morning.azimuth, 110)          // east-northeast in the morning
        XCTAssertLessThan(Astro.sun(utc("2026-06-21T07:00:00Z"), at: omaha).altitude, -10)
    }

    func testMoonPhases() {
        let full = Astro.moon(utc("2024-04-23T23:49:00Z"), at: omaha)
        XCTAssertGreaterThan(full.illumination, 0.98)
        XCTAssertEqual(full.phaseName, "Full moon")
        let new = Astro.moon(utc("2024-04-08T18:21:00Z"), at: omaha)
        XCTAssertLessThan(new.illumination, 0.02)
        XCTAssertEqual(new.phaseName, "New moon")
        // The eclipse: the moon was near the sun, high in the sky at midday.
        XCTAssertGreaterThan(new.position.altitude, 40)
    }

    func testMoonRiseSet() {
        let rs = Astro.moonRiseSet(from: utc("2024-04-23T17:00:00Z"), at: omaha)
        // Full moon: rises around sunset (~01:00Z) and sets around sunrise.
        let rise = try! XCTUnwrap(rs.rise)
        XCTAssertEqual(rise.timeIntervalSince(utc("2024-04-24T01:00:00Z")) / 3600, 0, accuracy: 1.5)
        XCTAssertNotNil(rs.set)
    }

    func testCrossings() {
        let c = Astro.crossings(from: utc("2026-06-21T12:00:00Z"), to: utc("2026-06-22T12:00:00Z"), threshold: -0.833) {
            Astro.sun($0, at: omaha).altitude
        }
        let set = try! XCTUnwrap(c.first { !$0.rising }?.time)
        let noaa = SunTimes.day(utc("2026-06-21T18:00:00Z"), at: omaha, timeZone: TimeZone(identifier: "America/Chicago")!).sunset!
        XCTAssertEqual(set.timeIntervalSince(noaa), 0, accuracy: 300)
    }

    func testGalacticCenterLimits() {
        // At Grand Forks the core never gets above ~13°.
        var maxAlt = -90.0
        var t = utc("2026-07-10T00:00:00Z")
        for _ in 0..<(24 * 12) {
            maxAlt = max(maxAlt, Astro.galacticCenter(t, at: grandForks).altitude)
            t = t.addingTimeInterval(300)
        }
        XCTAssertEqual(maxAlt, 90 - 47.925 - 29.008, accuracy: 0.7)
    }

    func testMilkyWayPlan() throws {
        // Find a dark-moon night in July 2026 at Omaha, then expect a window.
        var day = utc("2026-07-01T17:00:00Z")
        var picked: MilkyWayNight?
        for _ in 0..<31 {
            let plan = MilkyWay.plan(night: day, at: omaha)
            if plan.moonIllumination < 0.1 { picked = plan; break }
            day = day.addingTimeInterval(86_400)
        }
        let plan = try XCTUnwrap(picked)
        XCTAssertNotNil(plan.dark)
        XCTAssertNotNil(plan.dawn)
        XCTAssertFalse(plan.windows.isEmpty)
        XCTAssertEqual(try XCTUnwrap(plan.coreMaxAltitude), plan.latitudeLimit, accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(plan.bestAzimuth), 180, accuracy: 30)   // the core sits low in the south
        XCTAssertEqual(plan.verdict, "Good window tonight.")

        let winter = MilkyWay.plan(night: utc("2026-12-12T18:00:00Z"), at: omaha)
        XCTAssertTrue(winter.windows.isEmpty)
        XCTAssertNotEqual(winter.verdict, "Good window tonight.")
    }
}

final class SpriteTests: XCTestCase {
    func testElevationTable() {
        // From the research table (spherical Earth, no refraction).
        XCTAssertEqual(SpriteFinder.elevationAngle(distanceKm: 100, heightKm: 50), 26.0, accuracy: 0.1)
        XCTAssertEqual(SpriteFinder.elevationAngle(distanceKm: 100, heightKm: 70), 34.4, accuracy: 0.1)
        XCTAssertEqual(SpriteFinder.elevationAngle(distanceKm: 300, heightKm: 70), 11.7, accuracy: 0.1)
        XCTAssertEqual(SpriteFinder.elevationAngle(distanceKm: 500, heightKm: 90), 7.9, accuracy: 0.1)
    }

    func cell(_ id: String, at p: GeoPoint, flashes: Double) -> ProbSevereCell {
        ProbSevereCell(id: id, probSevere: 60, probTor: 5, probHail: 40, probWind: 40, mesh: 1, flashRate: flashes,
                       flashDensity: nil, mlCAPE: nil, srh01: nil, ebShear: nil, outline: [p, p, p], center: p, motion: nil)
    }

    func testTargets() {
        let you = grandForks
        let mcs1 = Geo.destination(from: you, bearingDegrees: 200, miles: 180)
        let mcs2 = Geo.destination(from: mcs1, bearingDegrees: 90, miles: 20)
        let lone = Geo.destination(from: you, bearingDegrees: 300, miles: 150)
        let tooClose = Geo.destination(from: you, bearingDegrees: 90, miles: 30)
        let dark = SpriteConditions(sunAltitude: -25, moon: MoonInfo(position: SkyPosition(azimuth: 0, altitude: -10),
                                                                    illumination: 0.5, phase: 0.5))
        let t = SpriteFinder.targets(cells: [cell("a", at: mcs1, flashes: 20), cell("b", at: mcs2, flashes: 15),
                                             cell("c", at: lone, flashes: 2), cell("d", at: tooClose, flashes: 40)],
                                     from: you, conditions: dark)
        XCTAssertEqual(t.count, 2)
        XCTAssertEqual(t[0].complex.cells.count, 2)            // the two close cells join into one system
        XCTAssertEqual(t[0].complex.flashRate, 35)
        XCTAssertEqual(t[0].bearing, 197, accuracy: 3)   // lightning-weighted center
        XCTAssertGreaterThan(t[0].aimMid, t[0].aimLow)
        XCTAssertGreaterThan(t[0].aimLow, t[0].anvilTop)
        XCTAssertGreaterThan(t[0].score, t[1].score)
        XCTAssertTrue(t[1].notes.contains("Not much lightning yet"))

        let dusk = SpriteConditions(sunAltitude: -3, moon: dark.moon)
        XCTAssertLessThan(SpriteFinder.targets(cells: [cell("a", at: mcs1, flashes: 20)], from: you, conditions: dusk)[0].score,
                          t[0].score)
        XCTAssertTrue(dark.summary.hasPrefix("Fully dark"))
    }

    func testSightline() {
        let pts = SpriteFinder.sightline(from: grandForks, to: omaha, count: 5)
        XCTAssertEqual(pts.count, 5)
        XCTAssertLessThan(pts[0].lat, grandForks.lat)
        XCTAssertGreaterThan(pts[4].lat, omaha.lat)
        XCTAssertEqual(SpriteFinder.sightline(temperaturesK: [270, 268, 265]), .clear)
        XCTAssertEqual(SpriteFinder.sightline(temperaturesK: [270, 255, 265]), .partly)
        XCTAssertEqual(SpriteFinder.sightline(temperaturesK: [220, 230, 265]), .blocked)
        XCTAssertEqual(SpriteFinder.sightline(temperaturesK: []), .unknown)
    }
}

final class LightAndSkyTests: XCTestCase {
    func testStructureLight() {
        // Evening sun in the west, storm moving northeast.
        let plan = StructureLightPlanner.plan(sun: SkyPosition(azimuth: 280, altitude: 8), stormBearing: 270, stormHeading: 45)
        XCTAssertEqual(plan.litSide, 280)
        XCTAssertEqual(plan.lookToward, 100)
        XCTAssertTrue(plan.goldenHour)
        XCTAssertEqual(plan.current, "backlit")
        XCTAssertEqual(try XCTUnwrap(plan.updraftSide), 155)
        XCTAssertTrue(plan.advice.first!.contains("west"))

        let front = StructureLightPlanner.plan(sun: SkyPosition(azimuth: 250, altitude: 30), stormBearing: 80, stormHeading: 250)
        XCTAssertEqual(front.current, "front-lit")
        XCTAssertTrue(front.advice.contains { $0.contains("escape route") })   // sunny side = path

        let night = StructureLightPlanner.plan(sun: SkyPosition(azimuth: 320, altitude: -20), stormBearing: nil, stormHeading: nil)
        XCTAssertNil(night.current)
        XCTAssertTrue(night.advice[0].contains("sun is down"))
    }

    func testPostStormSky() {
        // Sun low in the west, storm 20 mi east moving away east, 30 minutes to sunset.
        let h = PostStormSky.hints(sun: SkyPosition(azimuth: 270, altitude: 12), minutesToSunset: 30, stormBearing: 90,
                                   stormMiles: 20, stormHeading: 80, strongStorm: true)
        XCTAssertEqual(Set(h.map(\.kind)), [.rainbow, .mammatus, .sunsetLight])
        let rainbow = try! XCTUnwrap(h.first { $0.kind == .rainbow })
        XCTAssertEqual(rainbow.likelihoodText, "Likely")
        XCTAssertEqual(try XCTUnwrap(rainbow.lookUp), 30, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(rainbow.lookToward), 90, accuracy: 0.01)
        // Midday, storm toward the sun: nothing.
        let none = PostStormSky.hints(sun: SkyPosition(azimuth: 180, altitude: 60), minutesToSunset: 400, stormBearing: 180,
                                      stormMiles: 80, stormHeading: 0, strongStorm: false)
        XCTAssertTrue(none.isEmpty)
    }

    func testLightningSafety() {
        XCTAssertEqual(LightningSafety.miles(flashToBangSeconds: 5), 1.07, accuracy: 0.01)
        XCTAssertTrue(LightningSafety.isClose(miles: 6))
        let now = utc("2026-06-01T20:00:00Z")
        XCTAssertEqual(LightningSafety.remaining(since: now.addingTimeInterval(-600), minutes: 30, now: now), 1200)
        XCTAssertEqual(LightningSafety.remaining(since: now.addingTimeInterval(-3600), minutes: 30, now: now), 0)
        XCTAssertEqual(LightningSafety.status(since: now.addingTimeInterval(-600), minutes: 30, now: now), "Stay in the truck: 20:00 left")
        XCTAssertEqual(LightningSafety.status(since: nil, now: now), "No close strikes logged")
        XCTAssertEqual(LightningSafety.status(since: now.addingTimeInterval(-3600), now: now), "Safe to go back out")
    }
}

final class ModuleTests: XCTestCase {
    func testManifestReplacesPlaceholder() {
        let placeholder = ModuleManifest(id: "foundation", name: "Foundation", sections: [
            ModuleSection(id: "dashboard.products", tab: .dashboard, title: "Products", systemImage: "doc", order: 0),
            ModuleSection(id: "dashboard.panels", tab: .dashboard, title: "Panels", systemImage: "x", order: 100, isPlaceholder: true),
        ])
        let reg = ModuleRegistry([placeholder, DashboardInfo.manifest])
        let s = reg.sections(for: .dashboard)
        XCTAssertEqual(s.map(\.id), ["dashboard.products", "dashboard.panels", "dashboard.night"])
        XCTAssertEqual(s[1].title, "Weather wall")
        XCTAssertFalse(s[1].isPlaceholder)
        XCTAssertTrue(reg.problems.isEmpty, "\(reg.problems)")
    }

    func testSettingsMergeOntoDefaults() throws {
        var chase = ChaseSettings()
        XCTAssertEqual(chase.module(DashboardSettings.self), DashboardSettings.defaults)
        chase.modules["dashboard"] = .object(["mode": .string("winter"), "regionID": .string("omaha"), "someFutureField": .int(3)])
        let s = chase.module(DashboardSettings.self)
        XCTAssertEqual(s.mode, .winter)
        XCTAssertEqual(s.preset?.name, "Omaha")
        XCTAssertEqual(s.lightningMinutes, 30)
        XCTAssertEqual(s.presets.count, 2)
        var changed = s
        changed.targets = [RegionPreset(id: "t1", name: "Target", lat: 44, lon: -99)]
        chase.setModule(changed)
        XCTAssertEqual(chase.module(DashboardSettings.self).targets.first?.name, "Target")
        // A broken value falls back to the defaults instead of failing.
        chase.modules["dashboard"] = .object(["mode": .string("nonsense")])
        XCTAssertEqual(chase.module(DashboardSettings.self).mode, .auto)
    }

    func testBackupTargets() {
        let t = [RegionPreset(id: "far", name: "Far", lat: 44.0, lon: -100.0),
                 RegionPreset(id: "near", name: "Near", lat: 46.9, lon: -96.8)]
        let r = BackupTargets.rank(t, from: grandForks, roadFactor: 1.3, averageMph: 60)
        XCTAssertEqual(r.map(\.target.id), ["near", "far"])
        XCTAssertEqual(r[0].roadMiles, r[0].miles * 1.3, accuracy: 1e-9)
        XCTAssertEqual(r[0].minutes, r[0].roadMiles, accuracy: 1e-9)      // 60 mph = 1 mile a minute
        XCTAssertEqual(BackupTargets.durationText(minutes: 135), "2 h 15 min")
        XCTAssertEqual(BackupTargets.durationText(minutes: 44.6), "45 min")
    }

    func testInitiationItemIsLenient() throws {
        let json = #"""
        [{"target": {"name": "Norfolk box"}, "summary": "Models start storms 21–23Z, trending later", "generated_at": "2026-06-01T15:00:00Z",
          "models": [{"model": "HRRR", "run": "12Z", "ci_time_40dbz": "2026-06-01T21:00:00Z", "extra": 1}]},
         {"summary": "only a summary"}]
        """#
        let items = try JSONDecoder().decode([InitiationTimingItem].self, from: Data(json.utf8))
        XCTAssertEqual(items[0].target, "Norfolk box")
        XCTAssertEqual(items[0].models?.first?.ciTime40dBZ, "2026-06-01T21:00:00Z")
        XCTAssertNil(items[1].target)
        XCTAssertEqual(items[1].summary, "only a summary")
    }

    func testGlanceReadouts() {
        let ob = SurfaceOb(station: "GFK", name: "Grand Forks", network: "ND_ASOS", point: grandForks, time: Date(),
                           tempF: 72, dewF: 65, windKnots: 20, gustKnots: 45, windDirection: 180, visibilityMiles: 0.4,
                           pressureMb: nil, weather: nil)
        let now = utc("2026-06-01T20:00:00Z")
        let r = Glance.readouts(ob: ob, obMiles: 3, kinematics: nil, sbCAPE: 2500, nearest: nil,
                                sunset: now.addingTimeInterval(45 * 60), now: now, lightningRemaining: 125)
        XCTAssertEqual(r.first?.id, "lightning")
        XCTAssertEqual(r.first?.value, "2:05")
        XCTAssertEqual(r.first { $0.id == "temp" }?.value, "72° / 65°")
        XCTAssertEqual(r.first { $0.id == "wind" }?.value, "S 23 G52")
        XCTAssertEqual(r.first { $0.id == "vis" }?.tone, .danger)
        XCTAssertEqual(r.first { $0.id == "sunset" }?.value, "45 min")
        XCTAssertEqual(r.first { $0.id == "cape" }?.tone, .caution)
    }
}
