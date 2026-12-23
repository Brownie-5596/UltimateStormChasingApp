import XCTest
@testable import ChaseKit

@MainActor
final class FileRereadsTests: XCTestCase {
    private func wait(_ done: () -> Bool) async {
        for _ in 0..<1000 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    /// Six files finish downloading one after another while three modules ask to reread after each.
    func testOneAtATimeAfterTheDownloads() async {
        let r = FileRereads(longestWait: 60, look: 0.005)
        var left = 6, files = 0, now = 0, most = 0, read: [String] = [], had: [String: Int] = [:]
        r.downloading = { left > 0 }
        func ask() {
            for id in ["places", "hazards", "roads"] {
                r.request(id) {
                    XCTAssertEqual(left, 0)
                    now += 1; most = max(most, now)
                    let f = files
                    try? await Task.sleep(nanoseconds: 10_000_000)
                    had[id] = f; read.append(id); now -= 1
                }
            }
        }
        for _ in 0..<6 {
            files += 1; left -= 1
            ask()
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        await wait { read.count >= 3 && now == 0 }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(most, 1)
        XCTAssertLessThanOrEqual(read.count, 6)
        XCTAssertEqual(had, ["places": 6, "hazards": 6, "roads": 6])
    }

    /// A file that arrives during a reading is read right after it, and the newest set is the last one.
    func testAskedWhileReading() async {
        let r = FileRereads(look: 0.005)
        var files = 1, reading = false, had: [Int] = []
        func ask() { r.request("x") { reading = true; let f = files; try? await Task.sleep(nanoseconds: 60_000_000); had.append(f); reading = false } }
        ask()
        await wait { reading }
        files = 2; ask()
        files = 3; ask()
        await wait { had.count == 2 }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(had, [1, 3])
    }

    /// A download that never ends doesn't keep finished files out forever.
    func testSlowDownload() async {
        let r = FileRereads(longestWait: 0.05, look: 0.005)
        r.downloading = { true }
        var done = false
        r.request("x") { done = true }
        try? await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertFalse(done)
        await wait { done }
        XCTAssertTrue(done)
    }
}
