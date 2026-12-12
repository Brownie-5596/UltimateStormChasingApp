import Foundation

/// Parcel thermodynamics (Bolton 1980 and the pseudo-adiabat), enough for CAPE / CIN / LCL / LFC / EL at a glance.
/// Temperatures in °C unless named `...K`; pressure hPa; heights m.
public enum Thermo {
    static let rd = 287.04          // J/(kg K)
    static let cpd = 1005.7
    static let lv = 2.501e6
    static let eps = 0.62197
    static let kappa = 0.2857
    static let zeroC = 273.15

    /// Saturation vapor pressure (hPa) over water.
    public static func vaporPressure(_ tC: Double) -> Double { 6.112 * exp(17.67 * tC / (tC + 243.5)) }

    /// Mixing ratio (kg/kg) for a vapor pressure at a pressure.
    public static func mixingRatio(vapor e: Double, pressure p: Double) -> Double { eps * e / max(p - e, 1e-6) }

    /// Saturation mixing ratio (kg/kg).
    public static func saturationMixingRatio(_ tC: Double, pressure p: Double) -> Double {
        mixingRatio(vapor: vaporPressure(tC), pressure: p)
    }

    /// Dewpoint (°C) for a mixing ratio (kg/kg) at a pressure.
    public static func dewpoint(mixingRatio w: Double, pressure p: Double) -> Double {
        let e = max(w * p / (eps + w), 1e-6)
        let l = log(e / 6.112)
        return 243.5 * l / (17.67 - l)
    }

    public static func potentialTemperatureK(_ tC: Double, pressure p: Double) -> Double {
        (tC + zeroC) * pow(1000 / p, kappa)
    }

    /// Temperature (°C) on a dry adiabat with potential temperature θ (K).
    public static func temperature(thetaK: Double, pressure p: Double) -> Double {
        thetaK * pow(p / 1000, kappa) - zeroC
    }

    public static func virtualTemperatureK(_ tC: Double, mixingRatio w: Double) -> Double {
        (tC + zeroC) * (1 + w / eps) / (1 + w)
    }

    /// LCL (Bolton eq. 15): temperature (°C) and pressure (hPa).
    public static func lcl(temperature tC: Double, dewpoint tdC: Double, pressure p: Double) -> (temperature: Double, pressure: Double) {
        let t = tC + zeroC, td = min(tdC, tC) + zeroC
        let tl = 1 / (1 / (td - 56) + log(t / td) / 800) + 56
        let pl = p * pow(tl / t, 1 / kappa)
        return (tl - zeroC, pl)
    }

    /// Equivalent potential temperature (K), Bolton eq. 43.
    public static func thetaE(temperature tC: Double, dewpoint tdC: Double, pressure p: Double) -> Double {
        let r = saturationMixingRatio(tdC, pressure: p) * 1000   // g/kg
        let t = tC + zeroC
        let tl = lcl(temperature: tC, dewpoint: tdC, pressure: p).temperature + zeroC
        return t * pow(1000 / p, 0.2854 * (1 - 0.00028 * r)) * exp((3.376 / tl - 0.00254) * r * (1 + 0.00081 * r))
    }

    /// Lifts a saturated parcel along the pseudo-adiabat from (t, p0) to p1 (RK4, ≤ 5 hPa steps).
    public static func moistLapse(temperature tC: Double, from p0: Double, to p1: Double) -> Double {
        func dtdp(_ tK: Double, _ p: Double) -> Double {
            let rs = saturationMixingRatio(tK - zeroC, pressure: p)
            return (rd * tK + lv * rs) / p / (cpd + lv * lv * rs * eps / (rd * tK * tK))
        }
        guard p0 != p1 else { return tC }
        let n = max(1, Int((abs(p1 - p0) / 5).rounded(.up)))
        let h = (p1 - p0) / Double(n)
        var t = tC + zeroC, p = p0
        for _ in 0..<n {
            let k1 = dtdp(t, p)
            let k2 = dtdp(t + h / 2 * k1, p + h / 2)
            let k3 = dtdp(t + h / 2 * k2, p + h / 2)
            let k4 = dtdp(t + h * k3, p + h)
            t += h / 6 * (k1 + 2 * k2 + 2 * k3 + k4)
            p += h
        }
        return t - zeroC
    }
}

/// Which parcel was lifted.
public enum ParcelKind: String, Codable, CaseIterable, Sendable {
    case surface = "SB", mixedLayer = "ML", mostUnstable = "MU"

    public var title: String {
        switch self {
        case .surface: return "Surface-based"
        case .mixedLayer: return "Mixed-layer"
        case .mostUnstable: return "Most-unstable"
        }
    }
}

/// The result of lifting one parcel.
public struct ParcelResult: Codable, Hashable, Sendable {
    public var kind: ParcelKind
    public var startPressure: Double
    public var startTemperature: Double
    public var startDewpoint: Double
    public var cape: Double
    /// Negative (J/kg), 0 when there is no cap.
    public var cin: Double
    public var lclPressure: Double
    /// m above ground
    public var lclHeight: Double
    public var lfcPressure: Double?
    public var lfcHeight: Double?
    public var elPressure: Double?
    public var elHeight: Double?
    /// Parcel temperature (°C) at each pressure, for drawing.
    public var path: [ParcelPoint]
    /// CAPE in the lowest 3 km.
    public var cape3km: Double
}

public struct ParcelPoint: Codable, Hashable, Sendable {
    public var pressure: Double
    public var temperature: Double
}

/// Indices for a sounding.
public struct SoundingIndices: Hashable, Sendable {
    public var parcels: [ParcelResult]
    /// °C/km
    public var lapseRate03km: Double?
    public var lapseRate700500: Double?
    /// m above ground
    public var freezingLevel: Double?
    /// inches
    public var precipitableWater: Double?

    public func parcel(_ k: ParcelKind) -> ParcelResult? { parcels.first { $0.kind == k } }
}

public enum ParcelMath {
    /// Fine environment samples every `step` hPa (linear in ln p).
    struct EnvSample {
        var p: Double
        var z: Double
        var t: Double
        var td: Double
    }

    static func resample(_ s: Sounding, from top: Double = 100, step: Double = 5) -> [EnvSample] {
        let lv = s.thermoLevels
        guard lv.count >= 2, let p0 = lv.first?.pressure, let pLast = lv.last?.pressure else { return [] }
        var ps: [Double] = [p0]
        var q = (p0 / step).rounded(.down) * step
        if q >= p0 { q -= step }
        while q >= max(top, pLast) { ps.append(q); q -= step }
        var out: [EnvSample] = []
        var j = 0
        for p in ps {
            while j < lv.count - 2 && lv[j + 1].pressure >= p { j += 1 }
            let a = lv[j], b = lv[j + 1]
            let f: Double = a.pressure == b.pressure ? 0 : (log(a.pressure) - log(p)) / (log(a.pressure) - log(b.pressure))
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * f }
            out.append(EnvSample(p: p, z: mix(a.height, b.height), t: mix(a.temperature!, b.temperature!),
                                 td: mix(a.dewpoint!, b.dewpoint!)))
        }
        return out
    }

    /// Height (m MSL) at a pressure, from the samples.
    static func height(at p: Double, in env: [EnvSample]) -> Double? {
        guard let first = env.first else { return nil }
        if p >= first.p { return first.z }
        for i in 1..<env.count where env[i].p <= p {
            let a = env[i - 1], b = env[i]
            let f = (log(a.p) - log(p)) / (log(a.p) - log(b.p))
            return a.z + (b.z - a.z) * f
        }
        return nil
    }

    public static func indices(_ s: Sounding) -> SoundingIndices {
        let env = resample(s)
        var parcels: [ParcelResult] = []
        if let sfc = env.first {
            if let r = lift(.surface, t: sfc.t, td: sfc.td, p: sfc.p, env: env) { parcels.append(r) }
            // Mixed layer: mean θ and mixing ratio of the lowest 100 hPa, lifted from the surface.
            let ml = env.filter { $0.p >= sfc.p - 100 }
            if !ml.isEmpty {
                let theta = ml.map { Thermo.potentialTemperatureK($0.t, pressure: $0.p) }.reduce(0, +) / Double(ml.count)
                let w = ml.map { Thermo.saturationMixingRatio($0.td, pressure: $0.p) }.reduce(0, +) / Double(ml.count)
                let t = Thermo.temperature(thetaK: theta, pressure: sfc.p)
                let td = min(t, Thermo.dewpoint(mixingRatio: w, pressure: sfc.p))
                if let r = lift(.mixedLayer, t: t, td: td, p: sfc.p, env: env) { parcels.append(r) }
            }
            // Most unstable: highest θe in the lowest 300 hPa.
            let low = env.filter { $0.p >= sfc.p - 300 }
            if let mu = low.max(by: { Thermo.thetaE(temperature: $0.t, dewpoint: $0.td, pressure: $0.p)
                                      < Thermo.thetaE(temperature: $1.t, dewpoint: $1.td, pressure: $1.p) }),
               let r = lift(.mostUnstable, t: mu.t, td: mu.td, p: mu.p, env: env) {
                parcels.append(r)
            }
        }
        let zs = s.surfaceHeight
        func tAt(_ zAGL: Double) -> Double? {
            let z = zs + zAGL
            guard let i = env.firstIndex(where: { $0.z >= z }), i > 0 else { return nil }
            let a = env[i - 1], b = env[i]
            return a.t + (b.t - a.t) * (z - a.z) / max(b.z - a.z, 1e-6)
        }
        var lr03: Double?
        if let t0 = env.first?.t, let t3 = tAt(3000) { lr03 = (t0 - t3) / 3 }
        var lr75: Double?
        if let a = env.first(where: { $0.p <= 700 }), let b = env.first(where: { $0.p <= 500 }), b.z > a.z {
            lr75 = (a.t - b.t) / ((b.z - a.z) / 1000)
        }
        var frz: Double?
        if let sfc = env.first {
            if sfc.t <= 0 { frz = 0 } else if let i = env.firstIndex(where: { $0.t <= 0 }), i > 0 {
                let a = env[i - 1], b = env[i]
                frz = a.z + (b.z - a.z) * (a.t / (a.t - b.t)) - zs
            }
        }
        // Precipitable water: ∫ w dp / g, to 300 hPa.
        var pw = 0.0
        let moist = env.filter { $0.p >= 300 }
        if moist.count > 1 {
            for i in 1..<moist.count {
                let w1 = Thermo.saturationMixingRatio(moist[i - 1].td, pressure: moist[i - 1].p)
                let w2 = Thermo.saturationMixingRatio(moist[i].td, pressure: moist[i].p)
                pw += (w1 + w2) / 2 * (moist[i - 1].p - moist[i].p) * 100 / 9.81   // kg/m² = mm
            }
        }
        return SoundingIndices(parcels: parcels, lapseRate03km: lr03, lapseRate700500: lr75, freezingLevel: frz,
                               precipitableWater: moist.count > 1 ? pw / 25.4 : nil)
    }

    /// Lifts one parcel through the environment.
    static func lift(_ kind: ParcelKind, t: Double, td: Double, p: Double, env: [EnvSample]) -> ParcelResult? {
        let column = env.filter { $0.p <= p }
        guard column.count >= 3, let zs = env.first?.z else { return nil }
        let lcl = Thermo.lcl(temperature: t, dewpoint: td, pressure: p)
        let theta = Thermo.potentialTemperatureK(t, pressure: p)
        let w0 = Thermo.saturationMixingRatio(td, pressure: p)
        var path: [ParcelPoint] = []
        var buoy: [(p: Double, z: Double, b: Double)] = []
        var moistT: Double?
        var lastP = lcl.pressure
        for e in column {
            let tp: Double
            let wp: Double
            if e.p >= lcl.pressure {
                tp = Thermo.temperature(thetaK: theta, pressure: e.p)
                wp = w0
            } else {
                let start = moistT ?? lcl.temperature
                tp = Thermo.moistLapse(temperature: start, from: lastP, to: e.p)
                moistT = tp
                lastP = e.p
                wp = Thermo.saturationMixingRatio(tp, pressure: e.p)
            }
            path.append(ParcelPoint(pressure: e.p, temperature: tp))
            let tvp = Thermo.virtualTemperatureK(tp, mixingRatio: wp)
            let tve = Thermo.virtualTemperatureK(e.t, mixingRatio: Thermo.saturationMixingRatio(e.td, pressure: e.p))
            buoy.append((e.p, e.z, tvp - tve))
        }
        // LFC: first level at or above the LCL where the parcel turns warmer; EL: where it turns colder for the last time.
        let lfcIndex = buoy.firstIndex { $0.p <= lcl.pressure + 0.01 && $0.b > 0 }
        var elIndex: Int?
        if let lfc = lfcIndex {
            for i in stride(from: buoy.count - 1, to: lfc, by: -1) where buoy[i - 1].b > 0 && buoy[i].b <= 0 { elIndex = i; break }
            if elIndex == nil, buoy.last!.b > 0 { elIndex = buoy.count - 1 }
        }
        var cape = 0.0, cin = 0.0, cape3 = 0.0
        if buoy.count > 1 {
            for i in 1..<buoy.count {
                let a = buoy[i - 1], b = buoy[i]
                let area = Thermo.rd * (a.b + b.b) / 2 * log(a.p / b.p)
                if let lfc = lfcIndex, let el = elIndex, i > lfc, i <= el {
                    if area > 0 { cape += area; if b.z - zs <= 3000 { cape3 += area } }
                } else if let lfc = lfcIndex, i <= lfc, area < 0 {
                    cin += area
                }
            }
        }
        let lclZ = height(at: lcl.pressure, in: env).map { $0 - zs } ?? 0
        let lfcP = lfcIndex.map { buoy[$0].p }
        let elP = elIndex.map { buoy[$0].p }
        return ParcelResult(kind: kind, startPressure: p, startTemperature: t, startDewpoint: td,
                            cape: cape, cin: lfcIndex == nil ? 0 : cin,
                            lclPressure: lcl.pressure, lclHeight: max(0, lclZ),
                            lfcPressure: lfcP, lfcHeight: lfcP.flatMap { height(at: $0, in: env) }.map { max(0, $0 - zs) },
                            elPressure: elP, elHeight: elP.flatMap { height(at: $0, in: env) }.map { $0 - zs },
                            path: path, cape3km: cape3)
    }
}
