import Foundation
import StormRadioCore

/// Guesses paved vs. gravel from how much the iPad shakes while driving. A heuristic: the guesses are logged with
/// GPS and offered as suggested fixes, never used on their own.
///
/// Feed it vertical acceleration samples (in g, gravity removed, from the motion sensor at about 50 per second)
/// plus the current position and speed. Every `windowSeconds` it rates the roughness: the spread (standard
/// deviation) of the samples, divided by a speed factor because faster driving shakes more on any road.
public struct VibrationClassifier: Sendable {
    public struct Window: Hashable, Sendable {
        public var end: Date
        public var point: GeoPoint
        public var speedMPH: Double
        /// Speed-adjusted roughness (g).
        public var roughness: Double
        public var guess: RoadClass?
    }

    public var windowSeconds: Double
    /// 0.5 = fewer guesses (needs a clearer difference) … 2 = more.
    public var sensitivity: Double
    /// Below this roughness: paved. Above `gravelAbove`: gravel. In between: no guess.
    public var pavedBelow: Double
    public var gravelAbove: Double
    public var minMPH: Double, maxMPH: Double

    private var start: Date?
    private var n = 0
    private var mean = 0.0
    private var m2 = 0.0
    private var speedSum = 0.0, speedCount = 0

    public init(windowSeconds: Double = 4, sensitivity: Double = 1, pavedBelow: Double = 0.045, gravelAbove: Double = 0.10,
                minMPH: Double = 20, maxMPH: Double = 75) {
        self.windowSeconds = windowSeconds
        self.sensitivity = sensitivity
        self.pavedBelow = pavedBelow
        self.gravelAbove = gravelAbove
        self.minMPH = minMPH
        self.maxMPH = maxMPH
    }

    /// Adds one sample; returns a finished window every `windowSeconds`.
    public mutating func add(time: Date, verticalG: Double, point: GeoPoint, speedMPH: Double) -> Window? {
        if start == nil { start = time }
        n += 1
        let d = verticalG - mean
        mean += d / Double(n)
        m2 += d * (verticalG - mean)
        speedSum += speedMPH
        speedCount += 1
        guard let s = start, time.timeIntervalSince(s) >= windowSeconds else { return nil }
        let sd = n > 1 ? (m2 / Double(n - 1)).squareRoot() : 0
        let speed = speedSum / Double(max(1, speedCount))
        reset()
        let rough = Self.adjusted(sd, speedMPH: speed)
        return Window(end: time, point: point, speedMPH: speed, roughness: rough, guess: classify(rough, speedMPH: speed))
    }

    public mutating func reset() {
        start = nil
        n = 0
        mean = 0
        m2 = 0
        speedSum = 0
        speedCount = 0
    }

    /// Roughness normalized to 45 mph (shaking grows roughly with the square root of speed).
    public static func adjusted(_ sd: Double, speedMPH: Double) -> Double {
        sd / (max(10, speedMPH) / 45).squareRoot()
    }

    public func classify(_ roughness: Double, speedMPH: Double) -> RoadClass? {
        guard speedMPH >= minMPH, speedMPH <= maxMPH else { return nil }
        let s = max(0.25, min(4, sensitivity))
        // More sensitive = the two thresholds move toward each other.
        let mid = (pavedBelow + gravelAbove) / 2
        let half = (gravelAbove - pavedBelow) / 2 / s
        if roughness < mid - half { return .paved }
        if roughness > mid + half { return .gravel }
        return nil
    }
}

/// Joins windows into stretches of one guessed surface and turns long ones into suggested fixes.
public struct SurfaceStretcher: Sendable {
    public struct Stretch: Hashable, Sendable {
        public var guess: RoadClass
        public var points: [GeoPoint]
        public var miles: Double
        public var start: Date
        public var end: Date
        public var middle: GeoPoint { points[points.count / 2] }
    }

    /// Stretches shorter than this aren't suggested.
    public var minMiles: Double
    /// How many windows of another guess (or none) may interrupt a stretch.
    public var tolerance: Int

    private var current: Stretch?
    private var misses = 0

    public init(minMiles: Double = 0.4, tolerance: Int = 2) {
        self.minMiles = minMiles
        self.tolerance = tolerance
    }

    /// Adds a window; returns a finished stretch (long enough) when the guess changes.
    public mutating func add(_ w: VibrationClassifier.Window) -> Stretch? {
        guard let g = w.guess else { return miss() }
        if var c = current, c.guess == g {
            if let last = c.points.last { c.miles += Geo.distanceMiles(last, w.point) }
            c.points.append(w.point)
            c.end = w.end
            current = c
            misses = 0
            return nil
        }
        if current != nil, misses < tolerance {
            misses += 1
            return nil
        }
        let done = finish()
        current = Stretch(guess: g, points: [w.point], miles: 0, start: w.end, end: w.end)
        return done
    }

    /// Ends the current stretch (stopped driving).
    public mutating func finish() -> Stretch? {
        defer { current = nil; misses = 0 }
        guard let c = current, c.miles >= minMiles else { return nil }
        return c
    }

    private mutating func miss() -> Stretch? {
        guard current != nil else { return nil }
        misses += 1
        if misses > tolerance { return finish() }
        return nil
    }
}
