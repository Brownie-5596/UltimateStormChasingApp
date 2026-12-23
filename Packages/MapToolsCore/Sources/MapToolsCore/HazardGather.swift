import Foundation
import StormRadioCore

public extension RoadHazards {
    /// Asks every source at the same time and gives each one `timeout` seconds. A source that hasn't answered by then
    /// counts as "not checked" for every kind, and isn't waited for any longer, even if it can't be stopped.
    static func gather(from sources: [any RoadHazardProviding], near point: GeoPoint, miles: Double = 90, now: Date,
                       timeout: Double = 5) async -> RoadHazards {
        await withTaskGroup(of: (Int, RoadHazards).self) { group in
            for (i, source) in sources.enumerated() {
                group.addTask {
                    let h = await Deadline.within(seconds: timeout) { await source.roadHazards(near: point, miles: miles, now: now) }
                    return (i, h ?? .tooSlow)
                }
            }
            var all: [(Int, RoadHazards)] = []
            for await r in group { all.append(r) }
            var out = all.sorted { $0.0 < $1.0 }.reduce(RoadHazards.unknown) { $0.merged(with: $1.1) }
            out.area = .init(center: point, miles: miles)
            return out
        }
    }

    /// How far around you to ask for, to cover everywhere a drive of this long can go.
    static func reach(minutes: Double) -> Double { max(90, minutes / 60 * 80 + 10) }

    /// For a drive to a known place: the whole area between, with room to go around.
    static func gather(from sources: [any RoadHazardProviding], start: GeoPoint, end: GeoPoint, now: Date, timeout: Double = 5) async -> RoadHazards {
        await gather(from: sources, near: start, miles: max(90, Geo.distanceMiles(start, end) * 1.25 + 20), now: now, timeout: timeout)
    }

    /// What a source that didn't answer in time counts as.
    static let tooSlow = RoadHazards(checks: Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, .notChecked(why: "it took too long")) }))
}

/// Waits for something, but only so long.
public enum Deadline {
    /// The result, or nil when it isn't there in time. A task group can't do this: it always waits for all its tasks,
    /// also the ones that ignore being cancelled.
    public static func within<T: Sendable>(seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
        let once = Once<T>()
        return await withCheckedContinuation { c in
            once.start(c)
            let job = Task { once.finish(await work()) }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1e9))
                once.finish(nil)
                job.cancel()
            }
        }
    }

    /// Hands over the first answer and drops the later one.
    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<T?, Never>?

        func start(_ c: CheckedContinuation<T?, Never>) { lock.lock(); waiting = c; lock.unlock() }

        func finish(_ value: T?) {
            lock.lock()
            let c = waiting
            waiting = nil
            lock.unlock()
            c?.resume(returning: value)
        }
    }
}
