import Foundation
import StormRadioCore
import MapToolsCore

/// The card's facts in words, in the order they're shown.
public enum CoreCard {
    public struct Section: Hashable, Sendable, Identifiable {
        public var id: String { title }
        public var title: String
        public var systemImage: String
        public var lines: [String]
    }

    public static func sections(_ s: CoreSituation) -> [Section] {
        [hail(s), core(s), rotation(s), windRain(s), way(s)]
    }

    static func hail(_ s: CoreSituation) -> Section {
        let c = s.storm
        var l = [c.mesh.map { "Largest hail (radar estimate): \(HailWords.estimate($0))." } ?? "Hail size isn't in the data."]
        if let t = s.trend, let d = t.hail {
            let m = Int(t.minutes.rounded())
            l.append(abs(d) < 0.13 ? "About the same as \(m) minutes ago." : "\(d > 0 ? "Up" : "Down") \(HailWords.inches(abs(d))) in \(m) minutes.")
        } else { l.append("Not enough earlier scans to see a trend.") }
        if let t = s.trend, let d = t.lateHail, abs(d) >= 0.13 { l.append("\(d > 0 ? "Up" : "Down") \(HailWords.inches(abs(d))) in the last \(Int(t.lateMinutes.rounded())) minutes.") }
        l.append(c.probHail.map { "\(Int($0.rounded()))% chance of severe hail (1 inch or bigger)." } ?? "Chance of severe hail not known.")
        let r = CoreVerdict.reports(s.reports ?? [], on: c, now: s.now).filter { $0.report.category == .hail }
        if s.reports == nil { l.append("Hail reports couldn't be checked.") }
        else if r.isEmpty { l.append("No hail reports from this storm in the last 45 minutes. That doesn't mean there was no hail.") }
        else { l += r.prefix(4).map { "\($0.text)." } }
        return Section(title: "Hail", systemImage: "cloud.hail", lines: l)
    }

    static func feet(_ km: Double) -> String {
        let ft = Int((km * 3280.84 / 500).rounded()) * 500
        return ft >= 1000 ? "\(ft / 1000),\(String(format: "%03d", ft % 1000)) ft" : "\(ft) ft"
    }

    static func core(_ s: CoreSituation) -> Section {
        let c = s.storm
        var l: [String] = []
        switch (c.echoTop50, c.top50AboveFreezing) {
        case (0?, _): l.append("No echo as strong as 50 dBZ in it.")
        case (let t?, let a?):
            l.append("The strongest part (50 dBZ) reaches \(feet(t)) above sea level, " + (a > 0 ? "\(feet(a)) above the freezing level." : "not above the freezing level."))
        case (let t?, nil): l.append("The strongest part (50 dBZ) reaches \(feet(t)) above sea level. The freezing level isn't known.")
        default: l.append("The core's height isn't in the data.")
        }
        l.append(c.vil.map { "Water and ice in it (VIL): \(Int($0.rounded())) kg/m²." } ?? "VIL isn't in the data.")
        switch s.trend?.core {
        case .growing?: l.append("Core growing.")
        case .collapsing?: l.append("Core collapsing: strong wind and hail may be reaching the ground.")
        case .steady?: l.append("Core steady.")
        case nil: l.append("Growing or collapsing: not known yet.")
        }
        return Section(title: "Core height", systemImage: "arrow.up.and.down", lines: l)
    }

    static func rotation(_ s: CoreSituation) -> Section {
        let c = s.storm
        var l = [c.probTor.map { "\(Int($0.rounded()))% chance of a tornado." } ?? "Chance of a tornado not known."]
        if let v = c.lowShear {
            var t = "Turning low in the storm: \(v >= CoreLimits.shear ? "strong" : v >= CoreLimits.someShear ? "moderate" : "weak")"
            if let d = s.trend?.shear { t += d >= 0.003 ? ", getting stronger" : d <= -0.003 ? ", getting weaker" : ", steady" }
            l.append(t + ".")
        } else { l.append("Low-level turning isn't in the data.") }
        if c.beamKft == nil { l.append("How low the radar can see here isn't in the data.") }
        if let b = c.beamKft, b >= CoreLimits.highBeam { l.append("Too far from the radar to see rotation near the ground.") }
        if s.warnings == nil { l.append("Tornado warnings couldn't be checked.") }
        return Section(title: "Rotation", systemImage: "tornado", lines: l)
    }

    /// Rain in inches an hour from the strongest echo (the N W S formula for thunderstorms, echo capped at 53 dBZ because
    /// hail makes it read too high).
    static func rain(_ dbz: Double) -> Double { pow(pow(10, min(dbz, 53) / 10) / 300, 1 / 1.4) / 25.4 }

    static func windRain(_ s: CoreSituation) -> Section {
        let c = s.storm
        var l = [c.probWind.map { "\(Int($0.rounded()))% chance of severe wind (58 mph or more)." } ?? "Chance of severe wind not known."]
        if let z = c.maxDBZ {
            let r = rain(z)
            l.append(r < 0.5 ? "Light to moderate rain." : "Heaviest rain: roughly \(r < 1 ? "half an inch to an inch" : "\(Int(r.rounded())) inches or more") an hour, guessed from the strongest echo.")
            if r >= 1 { l.append("Water can stand on the road. Tires can lose the road (hydroplane) from about 45 mph.") }
        } else { l.append("Rain rate not known.") }
        if s.warnings == nil { l.append("Flash flood warnings couldn't be checked.") }
        else if let d = s.drive, d.gaps.contains(where: { $0.contains("flooded roads") }) { l.append("Flooded roads weren't checked.") }
        return Section(title: "Wind and rain", systemImage: "wind", lines: l)
    }

    static func way(_ s: CoreSituation) -> Section {
        var l = [s.storm.tracked.motionText(now: s.now) + "."]
        guard let d = s.drive else {
            l.append(s.driveProblem ?? "The way through wasn't checked.")
            return Section(title: "Way through", systemImage: "road.lanes", lines: l)
        }
        let on = "\(d.road) going \(Compass.name(for: d.heading))"
        switch d.meeting {
        case .misses where d.stopsAt != nil:
            l.append("\(Spoken.capitalizeFirst(on)): it stops or turns off \(RouteWords.miles(d.stopsAt!.miles)) ahead, before reaching this core. Past there wasn't checked.")
        case .misses: l.append("\(Spoken.capitalizeFirst(on)): doesn't meet this core in the next half hour, if you both keep going.")
        case .inside: l.append("You're in it now, on \(on).")
        case .ahead: if let e = d.enter { l.append("\(Spoken.capitalizeFirst(on)): meets it in about \(RouteWords.minutes(e.seconds)), \(RouteWords.miles(e.miles)) ahead.") }
        }
        if d.meeting != .misses {
            if d.endsInCore { l.append("The road ends or turns off inside it.") }
            else if let m = d.minutesInside { l.append("About \(max(1, Int(m.rounded(.up)))) minutes inside at 40 mph or less. Longer if you slow down or stop.") }
            if d.meeting == .ahead, let side = d.side { l.append("\(side.title).") }
            let kinds = d.surfaces.filter { $0.value > 0.05 }.sorted { $0.value > $1.value }
            if !kinds.isEmpty { l.append("Road: " + kinds.map { "\($0.key.title.lowercased()) \(RouteWords.miles($0.value))" }.joined(separator: ", ") + ".") }
            l.append("Way out before it: \(d.before?.text ?? "none found that stays clear of the hook side and other storms").")
            l.append("Way out past it: \(d.after?.text ?? "none found that stays clear of the hook side and other storms").")
        }
        l += d.reported.map { "Reported on or near your road: \($0)." }
        l += d.gaps
        return Section(title: "Way through", systemImage: "road.lanes", lines: l)
    }
}
