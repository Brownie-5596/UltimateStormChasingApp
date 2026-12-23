import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StormRadioCore
import HazardsCore
@testable import MapToolsCore

/// Today's real road reports put on a whole state's real roads, for reading by eye. Runs only where LIVE_ROADS lists
/// state files ("ND=a.json:NE=b.json"), so not in CI.
/// Keeps a copy of each answer in SAVE_FEEDS, to cut test samples from.
private struct Recorder: HazardFetching {
    let real = HazardFetcher()
    func fetch(_ url: URL, json body: Data?) async throws -> HazardReply {
        let r = try await real.fetch(url, json: body)
        if let dir = ProcessInfo.processInfo.environment["SAVE_FEEDS"] {
            let name = (url.host ?? "") + url.path.replacingOccurrences(of: "/", with: "_")
            try? r.data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        return r
    }
}

final class LiveRoadTests: XCTestCase {
    func testLiveReportsOnRealRoads() async throws {
        guard let list = ProcessInfo.processInfo.environment["LIVE_ROADS"] else { throw XCTSkip("no state files here") }
        let now = Date()
        for f in list.split(separator: ":") {
            let p = f.split(separator: "="), state = try XCTUnwrap(HazardState(rawValue: String(p[0])))
            let net = RoadNetwork([try RoadGraph(contentsOf: URL(fileURLWithPath: String(p[1])))])
            let roads: StateRoads
            do { roads = try await StateLoader(http: Recorder()).load(state, now: now) } catch { print("LIVE \(state) didn't load: \(error)"); continue }
            print("LIVE \(state) \(roads.reports.count) reports, backup \(roads.backup), missing \(roads.missing), undrawn \(roads.undrawn ?? [])")
            var items: [RoadHazards.Item] = [], lost = 0
            for r in roads.reports {
                guard let i = StateRoadHazards.item(r, old: nil, now: now) else { continue }
                items.append(i)
                let found = RoadConditions.roads(of: i, in: net)
                if !found.complete { lost += 1 }
                let want = r.lines.reduce(0.0) { $0 + zip($1, $1.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) } }
                let got = found.edges.reduce(0.0) { $0 + net.miles(edge: $1) }
                let odd = !found.complete || (r.areas.isEmpty && (found.edges.isEmpty || (want > 1 && (got * Double(r.lines.count) < want * 0.7 || got > want * 2.6))))
                if i.kind == .closures && i.effect != .mention || odd {
                    let names = Dictionary(grouping: found.edges) { net.name(edge: $0) }.mapValues { $0.reduce(0.0) { $0 + net.miles(edge: $1) } }
                        .sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) \(String(format: "%.2f", $0.value))" }
                    print("LIVE \(found.complete ? "  " : "??")\(odd ? "!" : " ") \(r.kind) key \(r.routeKey ?? "-") dir \(r.direction.map { "\(Int($0))" } ?? "-") lines \(r.lines.count) \(String(format: "%.2f", want)) mi → \(found.edges.count) pieces \(String(format: "%.2f", got)) mi \(names) | \(i.title.prefix(110))")
                }
            }
            let t = Date()
            _ = RoadConditions(network: net, hazards: RoadHazards(items: items), now: now)
            print("LIVE \(state) conditions with \(items.count) items: \(Int(Date().timeIntervalSince(t) * 1000)) ms, not placed: \(lost)")
        }
    }
}
