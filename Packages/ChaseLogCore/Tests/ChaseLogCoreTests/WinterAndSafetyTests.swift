import Foundation
import XCTest
import ChaseKit
import StormRadioCore
@testable import ChaseLogCore

final class WinterAndSafetyTests: XCTestCase {
    func testWindChillMatchesNWSChart() {
        // NWS chart: 0 °F with 15 mph = -19; -20 °F with 30 mph = -53; 30 °F with 5 mph = 25.
        XCTAssertEqual(WeatherMath.windChillF(tempF: 0, windMph: 15)!, -19, accuracy: 0.6)
        XCTAssertEqual(WeatherMath.windChillF(tempF: -20, windMph: 30)!, -53, accuracy: 0.6)
        XCTAssertEqual(WeatherMath.windChillF(tempF: 30, windMph: 5)!, 25, accuracy: 0.6)
        XCTAssertNil(WeatherMath.windChillF(tempF: 55, windMph: 20))
        XCTAssertNil(WeatherMath.windChillF(tempF: 10, windMph: 2))
        XCTAssertEqual(WeatherMath.feelsLikeColdF(tempF: 10, windMph: 2), 10)
    }

    func testFrostbiteBands() {
        XCTAssertEqual(FrostbiteRisk(windChillF: 20), .low)
        XCTAssertEqual(FrostbiteRisk(windChillF: 0), .moderate)            // -17.8 °C
        XCTAssertEqual(FrostbiteRisk(windChillF: -20), .high)              // -28.9 °C
        XCTAssertEqual(FrostbiteRisk(windChillF: -45), .veryHigh)          // -42.8 °C
        XCTAssertEqual(FrostbiteRisk(windChillF: -55), .severe)            // -48.3 °C
        XCTAssertEqual(FrostbiteRisk(windChillF: -70), .extreme)           // -56.7 °C
        let plan = OutsidePlan(windChillF: -45, windMph: 20, defaultMinutes: 20)
        XCTAssertEqual(plan.warmUpMinutes, 5)
        XCTAssertEqual(plan.headsUpMinutes, 2.5)
        let windy = OutsidePlan(windChillF: -25, windMph: 40, defaultMinutes: 20)
        XCTAssertEqual(windy.warmUpMinutes, 7.5)
        XCTAssertEqual(OutsidePlan(windChillF: 15, windMph: 10, defaultMinutes: 20).warmUpMinutes, 20)
    }

    func testDewpointHumidityHeatIndex() {
        XCTAssertEqual(WeatherMath.dewpointF(tempF: 80, humidity: 50)!, 59.7, accuracy: 0.5)
        XCTAssertEqual(WeatherMath.humidity(tempF: 80, dewpointF: 59.7)!, 50, accuracy: 1)
        // NWS heat index table: 90 °F at 60 % ≈ 100 °F.
        XCTAssertEqual(WeatherMath.heatIndexF(tempF: 90, humidity: 60)!, 100, accuracy: 1.5)
        XCTAssertNil(WeatherMath.heatIndexF(tempF: 70, humidity: 60))
        let k = KestrelReading(time: t0, tempF: 10, humidity: 70, windMph: 20).completed()
        XCTAssertNotNil(k.dewpointF)
        XCTAssertEqual(k.windChillF!, -9, accuracy: 1)
        XCTAssertNil(k.heatIndexF)
    }

    func testObservationParsing() throws {
        let ids = try ObservationParser.stations(try fixture("stations.json"))
        XCTAssertEqual(ids.first?.id, "KGFK")
        let o = try ObservationParser.observation(try fixture("obs_latest.json"), stationID: "KGFK")
        XCTAssertEqual(o.stationName, "Grand Forks International Airport")
        XCTAssertEqual(o.tempF!, -9.9, accuracy: 0.1)
        XCTAssertEqual(o.windMph!, 20.7, accuracy: 0.1)
        XCTAssertNil(o.gustMph)
        XCTAssertEqual(o.pressureInHg!, 30.59, accuracy: 0.01)
        XCTAssertEqual(o.windChillF!, -32.1, accuracy: 0.1)
        XCTAssertEqual(o.lat!, 47.95, accuracy: 0.001)
        XCTAssertNotNil(o.time)
    }

    func testFatigueStatusAndReminders() {
        let homes = [HomePlace(name: "Omaha", lat: 41.25, lon: -96.0)]
        // Three hours of driving with no stop, ending now.
        let start = t0
        let track = drive(from: start, lat: 42.5, lon: -99.0, minutes: 180, every: 60)
        let now = track.last!.time.addingTimeInterval(30)
        let s = Fatigue.status(chaseStart: start, wakeTime: start.addingTimeInterval(-14 * 3600), points: track, homes: homes, homeMph: 55, now: now)
        XCTAssertEqual(s.drivingHours, 3, accuracy: 0.05)
        XCTAssertTrue(s.moving)
        XCTAssertGreaterThan(s.minutesSinceStop, 170)
        XCTAssertEqual(s.awakeHours!, 17, accuracy: 0.05)
        XCTAssertNotNil(s.driveHome)
        var advisor = FatigueAdvisor()
        let due = advisor.due(s, settings: .defaults, now: now)
        XCTAssertEqual(due.count, 2)
        XCTAssertTrue(advisor.due(s, settings: .defaults, now: now.addingTimeInterval(60)).isEmpty)
        let text = Fatigue.homeCheckText(s)
        XCTAssertTrue(text.contains("Drive home to Omaha"), text)
        XCTAssertTrue(text.contains("You've been up 17 hours"), text)
    }

    func testHoursText() {
        XCTAssertEqual(Fatigue.hoursText(0.4), "25 minutes")
        XCTAssertEqual(Fatigue.hoursText(1.1), "1 hour")
        XCTAssertEqual(Fatigue.hoursText(4.4), "4 and a half hours")
        XCTAssertEqual(Fatigue.hoursText(15.9), "16 hours")
    }

    func testAutoChase() {
        var settings = ChaseLogSettings.defaults
        settings.homes = [HomePlace(name: "Base", lat: 47.9, lon: -97.0)]
        settings.autoStart = true
        let away = TrackPoint(time: t0, lat: 47.0, lon: -97.0)
        let home = TrackPoint(time: t0, lat: 47.9, lon: -97.01)
        XCTAssertEqual(AutoChase.decide(settings: settings, monitoring: true, profileName: "Chasing", last: away, openChase: nil, backHomeSince: nil, now: t0), .start)
        XCTAssertEqual(AutoChase.decide(settings: settings, monitoring: true, profileName: "Home", last: away, openChase: nil, backHomeSince: nil, now: t0), .none)
        XCTAssertEqual(AutoChase.decide(settings: settings, monitoring: false, profileName: "Chasing", last: away, openChase: nil, backHomeSince: nil, now: t0), .none)
        XCTAssertEqual(AutoChase.decide(settings: settings, monitoring: true, profileName: "Chasing", last: home, openChase: nil, backHomeSince: nil, now: t0), .none)
        let open = ChaseRecord(title: "x", start: t0.addingTimeInterval(-7200), autoStarted: true)
        let since = t0.addingTimeInterval(-30 * 60)
        XCTAssertEqual(AutoChase.decide(settings: settings, monitoring: true, profileName: "Chasing", last: home, openChase: open, backHomeSince: since, now: t0), .stop(at: since))
        XCTAssertEqual(AutoChase.decide(settings: settings, monitoring: true, profileName: "Chasing", last: home, openChase: open,
                                        backHomeSince: t0.addingTimeInterval(-60), now: t0), .none)
    }

    func testGearStatus() {
        let rope = GearItem(id: "rope", kind: .kineticRope, name: "Rope", inspectEveryPulls: 1, inspectEveryDays: 0, replaceAfterPulls: 3)
        let r1 = RecoveryRecord(start: t0, end: t0.addingTimeInterval(900), methods: [.kineticRope], gearUse: [GearUse(gearID: "rope", pulls: 2)], outcome: .freed)
        var s = GearStatus(gear: rope, recoveries: [r1], now: t0)
        XCTAssertEqual(s.totalPulls, 2)
        XCTAssertTrue(s.inspectDue)
        XCTAssertFalse(s.replaceDue)
        var inspected = rope
        inspected.lastInspected = t0.addingTimeInterval(1000)
        s = GearStatus(gear: inspected, recoveries: [r1], now: t0)
        XCTAssertEqual(s.pullsSinceInspection, 0)
        XCTAssertFalse(s.inspectDue)
        let r2 = RecoveryRecord(start: t0.addingTimeInterval(5000), gearUse: [GearUse(gearID: "rope", pulls: 1)])
        s = GearStatus(gear: inspected, recoveries: [r1, r2], now: t0)
        XCTAssertTrue(s.inspectDue)
        XCTAssertTrue(s.replaceDue)
        XCTAssertEqual(r1.durationSeconds(), 900)
    }

    func testRecoveryDecodesOldFiles() throws {
        let json = #"{"id":"a","start":"2026-01-15T12:00:00Z","vehicle":{"make":"Honda"},"methods":["digging","jetpack"]}"#
        let r = try JSONDecoder.chaseKit.decode(RecoveryRecord.self, from: Data(json.utf8))
        XCTAssertEqual(r.vehicle.make, "Honda")
        XCTAssertEqual(r.vehicle.kind, .car)
        XCTAssertEqual(r.methods, [.digging, .other])
        XCTAssertEqual(r.outcome, .other)
    }
}
