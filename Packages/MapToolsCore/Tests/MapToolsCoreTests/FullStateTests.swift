import XCTest
import StormRadioCore
@testable import MapToolsCore

/// Times and memory on real state files. Runs only where ROUTING_FILES lists some ("a.json:b.json"), so not in CI.
final class FullStateTests: XCTestCase {
    private func memory() -> String {
        #if os(Linux)
        let s = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        return s.split(separator: "\n").filter { $0.hasPrefix("VmRSS") || $0.hasPrefix("VmHWM") }.map { $0.split(separator: " ").joined(separator: " ") }.joined(separator: ", ")
        #else
        return ""
        #endif
    }

    private func time<T>(_ what: String, _ f: () throws -> T) rethrows -> T {
        let t = Date()
        let r = try f()
        print("MEASURE \(what): \(Int(Date().timeIntervalSince(t) * 1000)) ms, \(memory())")
        return r
    }

    func testFullState() throws {
        guard let list = ProcessInfo.processInfo.environment["ROUTING_FILES"] else { throw XCTSkip("no state files here") }
        print("MEASURE start: \(memory())")
        let graphs = try list.split(separator: ":").map { f in try time("read \(f.split(separator: "/").last!)") { try RoadGraph(file: Data(contentsOf: URL(fileURLWithPath: String(f)))) } }
        let net = time("join") { RoadNetwork(graphs) }
        print("MEASURE nodes \(net.nodeCount) edges \(net.edgeCount)")
        let now = Grid.now
        let router = time("conditions") { Router(network: net, now: now) }
        let through = router.conditions.through.filter { $0 }.count
        print("MEASURE nodes with two ways out: \(through) of \(net.nodeCount)")
        // Towns, not anyone's address.
        let places: [(String, GeoPoint)] = [("Council Bluffs", .init(lat: 41.262, lon: -95.861)), ("Omaha", .init(lat: 41.257, lon: -95.995)),
                                            ("Ames", .init(lat: 42.027, lon: -93.62)), ("Atlantic IA", .init(lat: 41.404, lon: -95.014)),
                                            ("Grand Forks", .init(lat: 47.92, lon: -97.05)), ("East Grand Forks", .init(lat: 47.93, lon: -97.02)),
                                            ("Lincoln", .init(lat: 40.81, lon: -96.7)), ("Fargo", .init(lat: 46.877, lon: -96.79))]
        for (a, b) in [(0, 2), (1, 0), (4, 5), (4, 7), (1, 6), (3, 2)] where net.covers(places[a].1) && net.covers(places[b].1) {
            do {
                let r = try time("route \(places[a].0) to \(places[b].0)") { try router.route(from: places[a].1, to: places[b].1, depart: now) }
                print("MEASURE   \(Int(r.miles)) mi, \(Int(r.seconds / 60)) min, \(r.legs.filter { $0.miles > 2 }.map { "\($0.road) \(Int($0.miles))" }.joined(separator: ", ")) | \(r.cautions)")
            } catch { print("MEASURE   \(error)") }
        }
        for (name, p) in places where net.covers(p) {
            for toward in [45.0, 90, 200] {
                let from = Geo.destination(from: p, bearingDegrees: toward + 180, miles: 14)
                let s = TrackedStorm(id: "s", title: "t", source: .typed, points: [from], time: now, towardDegrees: toward, speedMPH: 40)
                let c = time("escape \(name) toward \(Int(toward))") { EscapeCheck.run(from: p, storm: s, router: router, now: now) }
                for o in c.options { print("MEASURE   \(o.side) \(Int(o.bearing))° \(Int(o.route.miles)) mi \(Int(o.route.seconds / 60)) min clear \(Int(o.clearMiles)): \(o.route.legs.filter { $0.miles > 1 }.map { "\($0.road) (\($0.surface)) \(Int($0.miles))" }.joined(separator: ", "))") }
                print("MEASURE   \(c.barriers) \(c.outcome == .noWayOut ? "NO WAY OUT" : "")")
                if toward == 45 {
                    let i = time("intercept \(name)") { InterceptPlan.run(from: p, storm: s, router: router, now: now) }
                    print("MEASURE   \(i.candidates.map { "\(Int($0.route.miles)) mi, wait \(Int($0.waitMinutes))" }) \(i.outcome == .candidates(i.candidates) ? "" : "\(i.outcome)")")
                }
            }
        }
    }
}
