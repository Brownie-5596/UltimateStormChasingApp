import XCTest
import StormRadioCore
@testable import CoreCheckCore

/// The core message between everything else on the radio, in simulated time. `SpeechCenter` only builds for the iPad, so its
/// queue rules are copied here (`enqueue`, `playNext`, `interruptCurrent`, `finishCurrent`); the place in the queue and when a
/// message may start are the real code. Set RADIO_STREAMS for more streams.
final class RadioQueueTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
    }
    private struct Line: Equatable { var t: Double, what: String, id: String }

    private struct Radio {
        /// The rules before the core check.
        var before = false
        var enabled = true, resume = true, least = 7, gap = 2
        var computing = 3.0
        var queue: [Announcement] = [], current: Announcement?, ends = 0.0, gapEnds: Double?
        var log: [Line] = []
        var talks: [String: CoreTalk] = [:], ready: [(t: Double, a: Announcement)] = [], age: [Double] = [], gaveUp = 0, spokenShort = 0, startsOf: [String: Int] = [:]

        static func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }

        mutating func insert(_ a: Announcement) {
            if before { queue.insert(a, at: queue.firstIndex { $0.priority < a.priority } ?? queue.endIndex) } else { queue.insert(a, at: Announcement.place(of: a, in: queue)) }
        }
        mutating func interrupt(_ t: Double, requeue: Bool) {
            guard let c = current else { return }
            gapEnds = nil
            log.append(Line(t: t, what: "cut", id: c.id))
            current = nil
            if requeue, !before, c.givesWay { insert(c) } else if requeue { queue.insert(c, at: 0) }
        }
        mutating func playNext(_ t: Double) {
            guard current == nil, !queue.isEmpty else { return }
            let a = queue.removeFirst()
            var length = Double(a.spokenText.count)
            if var k = talks[a.id] {
                let step = k.start(Self.date(t)), short = k.madeShort
                if step == .say { age.append(t - k.made.timeIntervalSince1970); startsOf[a.id, default: 0] += 1; if short { length = 7; spokenShort += 1 } }
                talks[a.id] = k
                if step == .refresh { ready.append((t + computing, a)); playNext(t); return }
                if step == .giveUp {
                    gaveUp += 1
                    // The watch sees it's still dangerous and starts a new message.
                    let at = max(t + 1, k.first.timeIntervalSince1970 + CoreTalk.lasts)
                    talks[a.id] = CoreTalk(now: Self.date(at)); startsOf[a.id] = 0
                    ready.append((at, a)); playNext(t); return
                }
            }
            current = a
            ends = t + length
            log.append(Line(t: t, what: "start", id: a.id))
        }
        mutating func run(to t: Double) {
            while true {
                let a = current != nil ? ends : .infinity, b = gapEnds ?? .infinity, k = ready.indices.min { ready[$0].t < ready[$1].t }, c = k.map { ready[$0].t } ?? .infinity
                let next = min(a, b, c)
                guard next <= t else { return }
                if next == a, let cur = current {
                    log.append(Line(t: a, what: "end", id: cur.id)); current = nil; gapEnds = a + 0.6
                } else if next == b { gapEnds = nil; playNext(b) } else if let k {
                    let x = ready.remove(at: k)
                    talks[x.a.id]?.refreshed(Self.date(x.t))
                    add(x.a, x.t)
                }
            }
        }
        var stops = 0
        mutating func stopAll(_ t: Double) { run(to: t); stops += 1; queue = []; interrupt(t, requeue: false) }
        mutating func skip(_ t: Double) { run(to: t); if current?.givesWay ?? true { stops += 1 }; interrupt(t, requeue: false); playNext(t) }
        mutating func add(_ a: Announcement, _ t: Double) {
            if let k = talks[a.id], !k.isWanted(stops: stops, on: true, snoozed: false) { talks[a.id] = nil; return }
            func over(_ c: Announcement) -> Bool { enabled && a.canInterrupt && a.priority >= least && a.priority >= c.priority + gap }
            if before { if let c = current, over(c) { interrupt(t, requeue: resume) } } else if let c = current, c.givesWay ? !a.givesWay : over(c) { interrupt(t, requeue: c.givesWay || resume) }
            insert(a)
            if current == nil, before || !(a.givesWay && queue.contains { !$0.givesWay }) { playNext(t) }
        }
        mutating func enqueue(_ a: Announcement, at t: Double) {
            run(to: t)
            if a.givesWay { talks[a.id] = CoreTalk(now: Self.date(t), stops: stops) }
            add(a, t)
        }
    }

    private func item(_ id: String, _ c: AnnouncementCategory, _ p: Int, _ seconds: Int, _ cuts: Bool = false, core: Bool = false) -> Announcement {
        Announcement(id: id, date: Radio.date(0), category: c, title: "", spokenText: String(repeating: "x", count: seconds), priority: p, canInterrupt: cuts, kind: core ? Announcement.coreCheckKind : nil)
    }

    /// With and without core messages, everything else starts, is cut off and ends at the same times.
    func testNothingElseNotices() {
        var dice = Dice(s: 55), others = 0, nines = 0, cores = 0, changed = 0
        let streams = ProcessInfo.processInfo.environment["RADIO_STREAMS"].flatMap(Int.init) ?? 1500
        for n in 0..<streams {
            var a = Radio(), b = Radio()
            a.enabled = Int.random(in: 0..<8, using: &dice) > 0; a.resume = Bool.random(using: &dice); a.least = Int.random(in: 3...10, using: &dice); a.gap = Int.random(in: 0...3, using: &dice)
            a.computing = Double.random(in: 0...14, using: &dice)
            if n % 2 == 0 { a.enabled = true; a.resume = true; a.least = 7; a.gap = 2 }
            b.enabled = a.enabled; b.resume = a.resume; b.least = a.least; b.gap = a.gap; b.before = true
            var t = 0.0
            for i in 0..<30 {
                t += Double.random(in: 0...60, using: &dice)
                let x: Announcement
                if Int.random(in: 0..<4, using: &dice) == 0 { x = item("C\(i)", .stormTrack, 7, 18, core: true); cores += 1 } else {
                    x = item("\(i)", AnnouncementCategory.allCases.randomElement(using: &dice)!, Int.random(in: 1...10, using: &dice), Int.random(in: 1...40, using: &dice), Bool.random(using: &dice))
                    others += 1; if x.priority == 9 { nines += 1 }
                }
                a.enqueue(x, at: t)
                if !x.givesWay { b.enqueue(x, at: t) }
            }
            a.run(to: 1e6); b.run(to: 1e6)
            let rest = a.log.filter { !$0.id.hasPrefix("C") }
            if rest != b.log, let k = zip(rest, b.log).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
                changed += 1
                XCTFail("stream \(n): \(b.log[max(0, k - 2)...min(b.log.count - 1, k + 1)].map { "\($0.what) \($0.id) \($0.t)" }) became \(a.log.filter { abs($0.t - b.log[k].t) < 60 }.map { "\($0.what) \($0.id) \($0.t)" })")
            }
            XCTAssertEqual(rest.count, b.log.count)
            XCTAssertLessThanOrEqual(a.age.max() ?? 0, CoreTalk.fresh)
            // Every core message is heard to the end once the radio calms down.
            for id in a.talks.keys { XCTAssertEqual(a.log.filter { $0.id == id && $0.what == "end" }.count, 1, "stream \(n) \(id)") }
        }
        print("QUEUE \(streams) streams, \(others) other messages (\(nines) at priority 9), \(cores) core messages. Streams where anything else changed: \(changed)")
    }

    /// The reviewer's example, and hours without a break.
    func testBusyDay() {
        var r = Radio()
        r.enqueue(item("CORE", .stormTrack, 7, 25, core: true), at: 0)
        r.enqueue(item("report", .report, 8, 10), at: 5)
        r.enqueue(item("severe", .warning, 7, 20, true), at: 20)
        r.enqueue(item("tornado", .warning, 9, 20, true), at: 22)
        r.run(to: 1000)
        XCTAssertEqual(r.log.first { $0.id == "tornado" }?.t, 22)
        XCTAssertEqual(r.log.last?.id, "CORE")

        // A long reading: the core message waits, then starts with new numbers.
        r = Radio()
        r.enqueue(item("discussion", .afd, 5, 240), at: 0)
        r.enqueue(item("CORE", .stormTrack, 7, 18, core: true), at: 10)
        r.run(to: 1000)
        XCTAssertEqual(r.age.count, 1)
        XCTAssertEqual(r.age[0], 0, accuracy: 0.001)
        XCTAssertEqual(r.log.first { $0.id == "CORE" }?.t ?? 0, 243.6, accuracy: 0.01)

        for every in [30.0, 45, 60, 120] {
            var dice = Dice(s: 7), waits: [Double] = [], starts = 0, most = 0, gave = 0, never = 0
            for _ in 0..<60 {
                var again = Radio(), k = 0
                again.computing = 6
                var u = 0.0, put = false
                while u < 4 * 3600 {
                    u += -log(Double.random(in: 1e-9..<1, using: &dice)) * every
                    if u > 3600, !put { again.enqueue(item("CORE", .stormTrack, 7, 18, core: true), at: 3600); put = true }
                    k += 1
                    again.enqueue(item("w\(k)", .warning, [5, 6, 7, 9].randomElement(using: &dice)!, Int.random(in: 10...30, using: &dice), true), at: u)
                }
                if let e = again.log.first(where: { $0.id == "CORE" && $0.what == "end" }) { waits.append(e.t - 3600) } else { never += 1 }
                let s = again.log.filter { $0.id == "CORE" && $0.what == "start" }
                starts += s.count; gave += again.gaveUp
                for x in s { most = max(most, s.filter { $0.t >= x.t && $0.t < x.t + 600 }.count) }
            }
            waits.sort()
            print("BUSY a message every \(Int(every)) s on average: heard to the end \(waits.count) of 60, half within \(Int(waits[waits.count / 2])) s, longest \(Int(waits.last!)) s; starts each \(Double(starts) / 60), at most \(most) in 10 minutes; gave up \(gave); never \(never)")
            XCTAssertEqual(never, 0)
            XCTAssertLessThanOrEqual(most, 2 * CoreTalk.most)
        }
    }

    func testStopAlwaysWins() {
        let k = CoreTalk(now: Radio.date(0), stops: 3)
        XCTAssertTrue(k.isWanted(stops: 3, on: true, snoozed: false))
        XCTAssertFalse(k.isWanted(stops: 4, on: true, snoozed: false))
        XCTAssertFalse(k.isWanted(stops: 3, on: false, snoozed: false))
        XCTAssertFalse(k.isWanted(stops: 3, on: true, snoozed: true))
        // Every half second of: speaking, cut off, waiting, being worked out again (50.6 to 53.6), speaking again.
        for i in 0..<150 {
            let t = Double(i) / 2 + 0.01
            for stop in [true, false] {
                var r = Radio()
                r.enqueue(item("CORE", .stormTrack, 7, 18, core: true), at: 0)
                // Stopped before the warning comes in: that one is still said.
                if t > 30 { r.enqueue(item("warning", .warning, 9, 40, true), at: 10) } else { r.run(to: 1) }
                r.run(to: t)
                let other = r.current?.givesWay == false
                if stop { r.stopAll(t) } else { r.skip(t) }
                r.enqueue(item("later", .warning, 9, 5, true), at: 200)
                r.run(to: 1000)
                let core = r.log.contains { $0.id == "CORE" && $0.what == "start" && $0.t >= t }
                // A Skip for the warning isn't one for the core message behind it.
                XCTAssertEqual(core, !stop && other, "\(stop ? "stop" : "skip") at \(t)")
                XCTAssertTrue(r.log.contains { $0.id == "later" && $0.what == "end" }, "the next message is still said")
            }
        }
    }

    func testTalk() {
        func t(_ s: Double) -> Date { Radio.date(s) }
        var a = CoreTalk(now: t(0))
        XCTAssertEqual(a.start(t(5)), .say)
        XCTAssertEqual(a.start(t(20)), .refresh, "an old distance is never said")
        a.refreshed(t(24)); XCTAssertEqual(a.start(t(24)), .say)
        XCTAssertEqual(a.start(t(25)), .refresh, "cut off twice: without the way out")
        XCTAssertTrue(a.short)
        a.refreshed(t(30)); XCTAssertEqual(a.start(t(31)), .say)
        XCTAssertEqual(a.start(t(601)), .giveUp)
        // No numbers in it.
        var f = CoreTalk(now: t(0), fixed: true)
        for i in 0..<CoreTalk.most { XCTAssertEqual(f.start(t(Double(i) * 60)), .say) }
        XCTAssertEqual(f.start(t(400)), .giveUp)
    }
}
