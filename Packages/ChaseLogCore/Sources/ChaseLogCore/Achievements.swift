import Foundation

/// Fun milestones (spec 06). Worked out from the log every time, so editing a chase updates them.
public struct Achievement: Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var detail: String
    public var systemImage: String
    /// When you earned it (nil = not yet).
    public var unlockedAt: Date?
    /// 0…1 toward it, for the ones with a count.
    public var progress: Double?
    /// "3,450 of 10,000 miles".
    public var progressText: String?

    public var unlocked: Bool { unlockedAt != nil }
}

public enum Achievements {
    /// Everything about the log needed to work out the achievements.
    public struct Input: Sendable {
        public var chases: [ChaseRecord]
        public var marks: [ChaseMark]
        public var recoveries: [RecoveryRecord]
        public var timeZone: TimeZone

        public init(chases: [ChaseRecord], marks: [ChaseMark], recoveries: [RecoveryRecord], timeZone: TimeZone = .current) {
            self.chases = chases
            self.marks = marks
            self.recoveries = recoveries
            self.timeZone = timeZone
        }
    }

    public static func evaluate(_ input: Input, now: Date = Date()) -> [Achievement] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = input.timeZone
        let chases = input.chases.sorted { $0.start < $1.start }
        let marks = input.marks.sorted { $0.time < $1.time }
        let thisYear = cal.component(.year, from: now)
        var out: [Achievement] = []

        func first<T>(_ items: [T], _ date: (T) -> Date, where test: (T) -> Bool) -> Date? {
            items.first(where: test).map(date)
        }
        func markLabeled(_ labels: [String], year: Int? = nil) -> Date? {
            marks.first { m in
                guard let l = m.label?.lowercased(), labels.contains(l) else { return false }
                return year.map { cal.component(.year, from: m.time) == $0 } ?? true
            }?.time
        }
        func chaseTagged(_ tags: [String]) -> Date? {
            chases.first { c in c.tags.contains { tags.contains($0.lowercased()) } }?.start
        }
        func earliest(_ dates: Date?...) -> Date? { dates.compactMap { $0 }.min() }

        // Tornado of the year (this year and every year in the log).
        var years = Set(chases.map { cal.component(.year, from: $0.start) })
        years.formUnion(marks.map { cal.component(.year, from: $0.time) })
        years.insert(thisYear)
        for y in years.sorted(by: >) {
            let byChase = chases.first { $0.tornadoCount > 0 && cal.component(.year, from: $0.start) == y }?.start
            let date = earliest(byChase, markLabeled(["tornado"], year: y))
            if date != nil || y == thisYear {
                out.append(Achievement(id: "tornado-\(y)", title: "First tornado of \(y)", detail: "Log a tornado (count or a tornado mark).",
                                       systemImage: "tornado", unlockedAt: date))
            }
        }
        out.append(Achievement(id: "tornado-first", title: "First tornado ever", detail: "Your first logged tornado.", systemImage: "tornado.circle",
                               unlockedAt: earliest(first(chases, \.start) { $0.tornadoCount > 0 }, markLabeled(["tornado"]))))
        let totalTornadoes = chases.map(\.tornadoCount).reduce(0, +)
        out.append(counted(id: "tornado-10", title: "Ten tornadoes", detail: "Ten tornadoes logged in all.", image: "tornado",
                           value: Double(totalTornadoes), goal: 10, unit: "tornadoes",
                           date: dateReaching(10, chases.map { ($0.start, Double($0.tornadoCount)) })))

        let hail = chases.compactMap { c in c.largestHailInches.map { (c.start, $0) } }
        out.append(Achievement(id: "hail-2", title: "Two-inch hail", detail: "Measure hail 2 inches or bigger.", systemImage: "cloud.hail.fill",
                               unlockedAt: hail.first { $0.1 >= 2 }?.0))
        out.append(Achievement(id: "hail-baseball", title: "Baseball hail", detail: "Measure hail 2.75 inches or bigger.", systemImage: "baseball.fill",
                               unlockedAt: hail.first { $0.1 >= 2.75 }?.0))
        out.append(Achievement(id: "sprite", title: "First sprite", detail: "Mark a sprite.", systemImage: "sparkles",
                               unlockedAt: markLabeled(["sprite", "sprites"])))
        out.append(Achievement(id: "ground-blizzard", title: "First ground blizzard", detail: "Mark a ground blizzard (or tag a chase with it).",
                               systemImage: "wind.snow", unlockedAt: earliest(markLabeled(["ground blizzard"]), chaseTagged(["ground blizzard"]))))
        out.append(Achievement(id: "lightning-25", title: "Bolt collector", detail: "25 lightning marks.", systemImage: "bolt.fill",
                               unlockedAt: nth(25, marks.filter { $0.label?.lowercased() == "lightning" }.map(\.time)),
                               progress: min(1, Double(marks.filter { $0.label?.lowercased() == "lightning" }.count) / 25),
                               progressText: "\(marks.filter { $0.label?.lowercased() == "lightning" }.count) of 25 marks"))

        // Miles
        let miles = chases.map { ($0.start, $0.summary?.miles ?? 0) }
        let totalMiles = miles.map(\.1).reduce(0, +)
        for goal in [1_000.0, 10_000, 25_000] {
            out.append(counted(id: "miles-\(Int(goal))", title: "\(Fmt.thousands(goal)) chase miles",
                               detail: "Drive \(Fmt.thousands(goal)) miles on chases.", image: "road.lanes",
                               value: totalMiles, goal: goal, unit: "miles", date: dateReaching(goal, miles)))
        }
        out.append(Achievement(id: "long-day", title: "Long haul", detail: "500 miles in one chase.", systemImage: "speedometer",
                               unlockedAt: chases.first { ($0.summary?.miles ?? 0) >= 500 }?.start))

        // Warnings
        let insides = chases.flatMap { c in (c.summary?.warningsInside ?? []).map { (c, $0) } }
        out.append(Achievement(id: "tor-warning", title: "Inside a tornado warning", detail: "Be inside a tornado warning polygon on a chase.",
                               systemImage: "exclamationmark.triangle.fill",
                               unlockedAt: insides.filter { $0.1.event == "Tornado Warning" }.map(\.1.firstInside).min()))
        out.append(Achievement(id: "blizzard-warning", title: "Into the white", detail: "Be inside a blizzard warning on a chase.", systemImage: "snowflake",
                               unlockedAt: insides.filter { $0.1.event == "Blizzard Warning" }.map(\.1.firstInside).min()))

        // States and chases
        let statesByYear = Dictionary(grouping: chases) { cal.component(.year, from: $0.start) }
        var fiveStates: Date?
        for (_, list) in statesByYear {
            var seen = Set<String>()
            for c in list.sorted(by: { $0.start < $1.start }) {
                seen.formUnion(c.summary?.states ?? [])
                if seen.count >= 5 { fiveStates = min(fiveStates ?? c.start, c.start); break }
            }
        }
        out.append(Achievement(id: "five-states", title: "Five-state season", detail: "Chase in 5 states in one year.", systemImage: "map",
                               unlockedAt: fiveStates))
        let thisYearChases = chases.filter { cal.component(.year, from: $0.start) == thisYear }
        out.append(counted(id: "chases-10-\(thisYear)", title: "Ten chases in \(thisYear)", detail: "Log 10 chases this year.", image: "flag.checkered",
                           value: Double(thisYearChases.count), goal: 10, unit: "chases",
                           date: thisYearChases.count >= 10 ? thisYearChases[9].start : nil))
        out.append(Achievement(id: "night-owl", title: "Night owl", detail: "Finish a chase after 2 AM.", systemImage: "moon.stars",
                               unlockedAt: chases.first { c in
                                   guard let e = c.end else { return false }
                                   let h = cal.component(.hour, from: e)
                                   return h >= 2 && h < 6 && e.timeIntervalSince(c.start) > 3 * 3600
                               }?.start))
        out.append(Achievement(id: "winter-chase", title: "Winter chaser", detail: "Chase in December, January or February.", systemImage: "snowflake.circle",
                               unlockedAt: chases.first { [12, 1, 2].contains(cal.component(.month, from: $0.start)) }?.start))
        out.append(Achievement(id: "journal", title: "Forecaster's notebook", detail: "Fill in the decision journal for 5 chases.", systemImage: "book.closed",
                               unlockedAt: nth(5, chases.filter { !$0.journal.isEmpty }.map(\.start)),
                               progress: min(1, Double(chases.filter { !$0.journal.isEmpty }.count) / 5),
                               progressText: "\(chases.filter { !$0.journal.isEmpty }.count) of 5 chases"))
        let kestrel = chases.flatMap(\.kestrel).map(\.time).sorted()
        out.append(counted(id: "kestrel-25", title: "Kestrel nerd", detail: "25 Kestrel readings.", image: "thermometer.medium",
                           value: Double(kestrel.count), goal: 25, unit: "readings", date: nth(25, kestrel)))
        out.append(counted(id: "marks-100", title: "Mark it!", detail: "100 marks.", image: "mappin.and.ellipse",
                           value: Double(marks.count), goal: 100, unit: "marks", date: nth(100, marks.map(\.time))))

        // Recoveries
        let freed = input.recoveries.filter { $0.outcome == .freed }.sorted { $0.start < $1.start }
        out.append(Achievement(id: "recovery-1", title: "Good Samaritan", detail: "Free a stuck driver.", systemImage: "hand.thumbsup",
                               unlockedAt: freed.first?.start))
        out.append(counted(id: "recovery-10", title: "Snow angel", detail: "Free 10 stuck drivers.", image: "car.2",
                           value: Double(freed.count), goal: 10, unit: "recoveries", date: nth(10, freed.map(\.start))))
        return out
    }

    static func counted(id: String, title: String, detail: String, image: String, value: Double, goal: Double, unit: String, date: Date?) -> Achievement {
        Achievement(id: id, title: title, detail: detail, systemImage: image, unlockedAt: value >= goal ? date : nil,
                    progress: min(1, value / goal),
                    progressText: "\(Fmt.thousands(min(value, goal))) of \(Fmt.thousands(goal)) \(unit)")
    }

    /// The date of the nth item (1-based) in date order.
    static func nth(_ n: Int, _ dates: [Date]) -> Date? {
        let s = dates.sorted()
        return s.count >= n ? s[n - 1] : nil
    }

    /// When a running total first reached `goal`.
    static func dateReaching(_ goal: Double, _ items: [(Date, Double)]) -> Date? {
        var total = 0.0
        for (d, v) in items.sorted(by: { $0.0 < $1.0 }) {
            total += v
            if total >= goal { return d }
        }
        return nil
    }
}
