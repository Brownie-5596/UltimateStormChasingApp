import Foundation
import ChaseKit
import StormRadioCore

// MARK: - Backup targets

public struct RankedTarget: Hashable, Identifiable, Sendable {
    public var id: String { target.id }
    public var target: RegionPreset
    public var miles: Double
    public var roadMiles: Double
    public var minutes: Double
    public var bearing: Double
}

public enum BackupTargets {
    /// Ranks your saved targets by estimated drive time (straight line × road factor at an average speed).
    /// The routing module (spec 10) can replace the estimate with real drive times later.
    public static func rank(_ targets: [RegionPreset], from p: GeoPoint, roadFactor: Double = 1.3, averageMph: Double = 55)
        -> [RankedTarget] {
        targets.map { t in
            let miles = Geo.distanceMiles(p, t.point)
            let road = miles * max(1, roadFactor)
            return RankedTarget(target: t, miles: miles, roadMiles: road, minutes: road / max(10, averageMph) * 60,
                                bearing: Geo.bearing(from: p, to: t.point))
        }
        .sorted { $0.minutes < $1.minutes }
    }

    /// "2 h 15 min" / "45 min"
    public static func durationText(minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
}

// MARK: - Initiation timing (spec 15, through the background engine's `initiation-timing` feed)

public struct InitiationTimingItem: Codable, Hashable, Identifiable, Sendable {
    public struct ModelRun: Codable, Hashable, Sendable {
        public var model: String?
        public var run: String?
        /// When the run started (UTC). `run` is only its label, like "13Z".
        public var runTime: String?
        /// `storm`, `already`, `quiet` or `missing` (couldn't be read: never the same as quiet).
        public var status: String?
        public var ciTime40dBZ: String?
        public var uhTime: String?

        enum CodingKeys: String, CodingKey {
            case model, run, status
            case runTime = "run_time"
            case ciTime40dBZ = "ci_time_40dbz"
            case uhTime = "uh_time"
        }
    }

    /// The answer from the runs that decide it. `runs` is 0 when none could be used.
    public struct Forecast: Codable, Hashable, Sendable {
        public var storm: Bool?
        public var time: String?
        public var early: String?
        public var late: String?
        public var runsWithStorm: Int?
        public var runs: Int?

        enum CodingKeys: String, CodingKey {
            case storm, time, early, late, runs
            case runsWithStorm = "runs_with_storm"
        }
    }

    public var id: String { (target ?? "") + (generatedAt ?? "") }
    public var target: String?
    public var summary: String?
    public var generatedAt: String?
    /// A chart picture the engine publishes, if any.
    public var imageURL: String?
    public var models: [ModelRun]?
    public var forecast: Forecast?
    public var windowEnd: String?
    public var trendHours: Double?
    public var problems: [String]?
    /// Made from a past day's files, not today's.
    public var replay: Bool?

    enum CodingKeys: String, CodingKey {
        case target, summary, models, forecast, problems, replay
        case windowEnd = "window_end"
        case trendHours = "trend_hours"
        case generatedAt = "generated_at"
        case imageURL = "image_url"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // `target` may be a name or an object with a name.
        if let s = try? c.decodeIfPresent(String.self, forKey: .target) {
            target = s
        } else if let o = try? c.decodeIfPresent([String: JSONValue].self, forKey: .target), case .string(let n)? = o["name"] {
            target = n
        }
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        generatedAt = try? c.decodeIfPresent(String.self, forKey: .generatedAt)
        imageURL = try? c.decodeIfPresent(String.self, forKey: .imageURL)
        models = try? c.decodeIfPresent([ModelRun].self, forKey: .models)
        forecast = try? c.decodeIfPresent(Forecast.self, forKey: .forecast)
        windowEnd = try? c.decodeIfPresent(String.self, forKey: .windowEnd)
        trendHours = try? c.decodeIfPresent(Double.self, forKey: .trendHours)
        problems = try? c.decodeIfPresent([String].self, forKey: .problems)
        replay = try? c.decodeIfPresent(Bool.self, forKey: .replay)
    }

    public init(target: String?, summary: String?, generatedAt: String? = nil, imageURL: String? = nil, models: [ModelRun]? = nil) {
        self.target = target
        self.summary = summary
        self.generatedAt = generatedAt
        self.imageURL = imageURL
        self.models = models
    }

    public static let feedName = "initiation-timing"
}

// MARK: - Big-text readouts

/// One huge number for the big-text (driving) view.
public struct GlanceReadout: Hashable, Identifiable, Sendable {
    public enum Tone: String, Sendable { case normal, caution, danger, good }
    public var id: String
    public var label: String
    public var value: String
    public var detail: String?
    public var tone: Tone
}

public enum Glance {
    /// The few numbers that matter while driving, from whatever the wall has loaded.
    public static func readouts(ob: SurfaceOb?, obMiles: Double?, kinematics: KinematicSummary?, sbCAPE: Double?,
                                nearest: ProbSevere.Nearby?, sunset: Date?, now: Date = Date(),
                                lightningRemaining: TimeInterval = 0) -> [GlanceReadout] {
        var out: [GlanceReadout] = []
        if lightningRemaining > 0 {
            let m = Int(lightningRemaining) / 60, s = Int(lightningRemaining) % 60
            out.append(GlanceReadout(id: "lightning", label: "Lightning wait", value: String(format: "%d:%02d", m, s),
                                     detail: "Stay in the truck", tone: .danger))
        }
        if let n = nearest {
            let c = n.cell
            let tone: GlanceReadout.Tone = c.probTor >= 30 ? .danger : (c.probSevere >= 50 ? .caution : .normal)
            var detail = "\(Compass.abbreviation(for: n.bearing)) \(Int(n.miles.rounded())) mi"
            if let h = c.headingDegrees, let mph = c.speedMph { detail += " · moving \(Compass.abbreviation(for: h)) \(Int(mph.rounded()))" }
            out.append(GlanceReadout(id: "storm", label: "Top storm", value: "\(Int(c.probSevere))%",
                                     detail: detail + " · tor \(Int(c.probTor))%", tone: tone))
        }
        if let m = kinematics?.motion?.rightMover {
            out.append(GlanceReadout(id: "motion", label: "Storm motion (right mover)",
                                     value: "\(Compass.abbreviation(for: m.towardDirection)) \(Int((m.speed * Geo.mphPerKnot).rounded()))",
                                     detail: "toward, mph", tone: .normal))
        }
        if let ob, let t = ob.tempF {
            // An old report says so in every box that uses it.
            let old = SurfaceObs.isOld(ob, now: now) ? " · \(Int((now.timeIntervalSince(ob.time) / 3600).rounded())) h old" : ""
            var detail = ob.name
            if let d = obMiles { detail += " · \(Int(d.rounded())) mi" }
            detail += old
            out.append(GlanceReadout(id: "temp", label: "Temp / dew", value: "\(Int(t.rounded()))° / \(ob.dewF.map { "\(Int($0.rounded()))°" } ?? "–")",
                                     detail: detail, tone: .normal))
            if let w = ob.windMph, w < 1 {
                out.append(GlanceReadout(id: "wind", label: "Wind", value: "Calm", detail: old.isEmpty ? nil : String(old.dropFirst(3)), tone: .normal))
            } else if let w = ob.windMph {
                let g = ob.gustMph.map { " G\(Int($0.rounded()))" } ?? ""
                out.append(GlanceReadout(id: "wind", label: "Wind", value: "\(ob.windDirection.map { Compass.abbreviation(for: $0) + " " } ?? "")\(Int(w.rounded()))\(g)",
                                         detail: "mph" + old, tone: (ob.gustMph ?? 0) >= 50 ? .caution : .normal))
            }
            if let v = ob.visibilityMiles, v < 3 {
                out.append(GlanceReadout(id: "vis", label: "Visibility", value: v < 1 ? String(format: "%.2f", v) : String(format: "%.1f", v),
                                         detail: "miles" + old, tone: v < 0.5 ? .danger : .caution))
            }
        }
        if let cape = sbCAPE {
            out.append(GlanceReadout(id: "cape", label: "Surface CAPE", value: "\(Int(cape.rounded()))", detail: "J/kg",
                                     tone: cape >= 2000 ? .caution : .normal))
        }
        if let srh = kinematics?.srh01 {
            out.append(GlanceReadout(id: "srh", label: "0–1 km SRH", value: "\(Int(srh.rounded()))", detail: "m²/s²",
                                     tone: srh >= 200 ? .caution : .normal))
        }
        if let sunset, sunset > now, sunset.timeIntervalSince(now) < 6 * 3600 {
            let m = Int(sunset.timeIntervalSince(now) / 60)
            out.append(GlanceReadout(id: "sunset", label: "Sunset in", value: m >= 60 ? "\(m / 60):\(String(format: "%02d", m % 60))" : "\(m) min",
                                     detail: nil, tone: m < 30 ? .caution : .normal))
        }
        return out
    }
}
