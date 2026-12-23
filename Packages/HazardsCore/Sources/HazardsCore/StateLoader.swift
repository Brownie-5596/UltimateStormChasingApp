import Foundation
import StormRadioCore

/// Downloads one state's road reports. Each state stands alone: an error here only affects that state.
public struct StateLoader: Sendable {
    let http: HazardFetching

    public init(http: HazardFetching) { self.http = http }

    /// The new reports, or an error if the closures couldn't be read from any source.
    public func load(_ state: HazardState, now: Date = Date()) async throws -> StateRoads {
        do {
            switch state {
            case .nd: return try await northDakota(now)
            case .sd: return try await southDakota(now)
            case .mn: return try await minnesota(now)
            case .ne, .ia, .ks: return try await castleRock(state, now)
            }
        } catch {
            guard !(error is CancellationError), !Task.isCancelled else { throw error }
            // No connection at all: the backup won't answer either.
            if let e = error as? URLError, e.code == .notConnectedToInternet { throw error }
            guard let b = try? await midwest(state) else { throw error }
            return StateRoads(state: state, reports: b.reports, checked: now, sourceTime: b.read, backup: true)
        }
    }

    private func midwest(_ s: HazardState) async throws -> (reports: [RoadReport], read: Date?) {
        guard let url = MidwestConditions.url(s) else { throw HazardFeedError.notTheFeed("The backup") }
        return try MidwestConditions.parse(try await http.fetch(url).data, state: s)
    }

    private func northDakota(_ now: Date) async throws -> StateRoads {
        async let roads = http.fetch(NorthDakota.url("roads"))
        async let alerts = http.fetch(NorthDakota.url("alerts"))
        async let areas = http.fetch(NorthDakota.url("travelalerts"))
        // The road file carries the closures, so it has to load.
        let r = try await roads
        var reports = try NorthDakota.roads(r.data)
        var missing: [String] = []
        var closedStops: [GeoPoint] = [], undrawn: [String] = []
        do {
            let a = try await alerts
            reports += try NorthDakota.alerts(a.data, now: now, roads: reports)
            closedStops = (try? NorthDakota.closedRestAreas(a.data, now: now)) ?? []
        } catch { missing.append("the crash and closure alerts") }
        do {
            let t = try await areas
            reports += try NorthDakota.travelAlerts(t.data)
            undrawn = try NorthDakota.undrawn(t.data)
        } catch { missing.append("the no-travel areas") }
        // The road file is only rewritten when someone changes a report; its own time is what the status shows.
        return StateRoads(state: .nd, reports: reports, checked: now, sourceTime: r.modified, missing: missing, undrawn: undrawn, closedStops: closedStops)
    }

    private func southDakota(_ now: Date) async throws -> StateRoads {
        async let segments = http.fetch(SouthDakota.segmentsURL)
        async let conditions = http.fetch(SouthDakota.conditionsURL)
        async let lines = http.fetch(SouthDakota.eventLinesURL)
        async let areas = http.fetch(SouthDakota.areasURL)
        let c = try await conditions
        var reports = try SouthDakota.conditions(segments: try await segments.data, conditions: c.data, updated: c.modified)
        var missing: [String] = []
        // Every one of these is rewritten every few minutes, so the oldest one tells how old the closures are.
        var written = [c.modified]
        var details: [Data] = [], undrawn: [String] = []
        await withTaskGroup(of: HazardReply?.self) { group in
            for k in SouthDakota.eventKinds { group.addTask { try? await http.fetch(SouthDakota.iconsURL(k)) } }
            for await d in group { if let d { details.append(d.data); written.append(d.modified) } }
        }
        if details.count < SouthDakota.eventKinds.count { missing.append("some of the event list") }
        do {
            let l = try await lines
            reports += try SouthDakota.events(lines: l.data, details: details)
            written.append(l.modified)
        } catch { missing.append("the closure list") }
        do {
            let a = try await areas
            let found = try SouthDakota.areas(a.data)
            reports += found.reports
            undrawn = found.undrawn
            written.append(a.modified)
        } catch { missing.append("the county no travel list") }
        return StateRoads(state: .sd, reports: reports, checked: now, sourceTime: written.compactMap { $0 }.min(), missing: missing, undrawn: undrawn)
    }

    private func minnesota(_ now: Date) async throws -> StateRoads {
        async let conditions = midwest(.mn)
        var reports = try Minnesota.events(try await http.fetch(Minnesota.eventsURL).data)
        // There's always some closure or crash in Minnesota. A wrong request also gets an empty list and no error.
        var missing = reports.isEmpty ? ["the closure list"] : []
        do {
            let c = try await conditions
            reports += c.reports
            // Closed for weather is only in this list, so an old copy counts as missing.
            if let read = c.read, now.timeIntervalSince(read) > 3600 { missing.append("a recent surface conditions list") }
        } catch { missing.append("the surface conditions") }
        return StateRoads(state: .mn, reports: reports, checked: now, missing: missing)
    }

    private func castleRock(_ s: HazardState, _ now: Date) async throws -> StateRoads {
        let r = try await http.fetch(CastleRock.url(s)!, json: CastleRock.request(s, layers: CastleRock.roadLayers))
        let (reports, partial) = try CastleRock.roads(r.data, state: s, now: now)
        return StateRoads(state: s, reports: reports, checked: now, missing: partial ? ["part of the list"] : [])
    }
}
