import SwiftUI
import StormRadioCore
import DashboardCore

/// A Skew-T log-P diagram drawn from a sounding (temperature red, dewpoint green, the lifted parcel dashed).
struct SkewTView: View {
    let sounding: Sounding
    var parcel: ParcelResult?
    var showBarbs = true

    private let pBottom = 1050.0, pTop = 100.0
    private let tLeft = -40.0, tRight = 50.0

    var body: some View {
        Canvas { ctx, size in
            let barbW: CGFloat = showBarbs ? 34 : 0
            let plot = CGRect(x: 30, y: 6, width: max(10, size.width - 36 - barbW), height: max(10, size.height - 22))
            func y(_ p: Double) -> CGFloat {
                plot.minY + plot.height * CGFloat(log(pBottom / p) / log(pBottom / pTop)).clampedUnit.inverted
            }
            func x(_ t: Double, _ p: Double) -> CGFloat {
                // 45° skew: warmer to the right, leaning right with height.
                let base = plot.minX + plot.width * CGFloat((t - tLeft) / (tRight - tLeft))
                return base + (plot.maxY - y(p)) * 0.9
            }
            var clip = ctx
            clip.clip(to: Path(plot))

            // Isotherms every 10 °C (0 °C bold blue).
            for t in stride(from: -110.0, through: 50, by: 10) {
                var path = Path()
                path.move(to: CGPoint(x: x(t, pBottom), y: y(pBottom)))
                path.addLine(to: CGPoint(x: x(t, pTop), y: y(pTop)))
                clip.stroke(path, with: .color(t == 0 ? .blue.opacity(0.6) : .gray.opacity(0.25)), lineWidth: t == 0 ? 1.2 : 0.6)
            }
            // Dry adiabats (faint).
            for theta in stride(from: 250.0, through: 450, by: 20) {
                var path = Path()
                var first = true
                for p in stride(from: pBottom, through: pTop, by: -25) {
                    let pt = CGPoint(x: x(Thermo.temperature(thetaK: theta, pressure: p), p), y: y(p))
                    if first { path.move(to: pt); first = false } else { path.addLine(to: pt) }
                }
                clip.stroke(path, with: .color(.orange.opacity(0.15)), lineWidth: 0.6)
            }
            // Isobars with labels.
            for p in [1000.0, 850, 700, 500, 400, 300, 250, 200, 150, 100] {
                var path = Path()
                path.move(to: CGPoint(x: plot.minX, y: y(p)))
                path.addLine(to: CGPoint(x: plot.maxX, y: y(p)))
                ctx.stroke(path, with: .color(.gray.opacity(0.35)), lineWidth: 0.6)
                ctx.draw(Text("\(Int(p))").font(.system(size: 9)).foregroundColor(.secondary),
                         at: CGPoint(x: plot.minX - 15, y: y(p)))
            }

            func line(_ pts: [(Double, Double)], color: Color, width: CGFloat, dash: [CGFloat] = []) {
                var path = Path()
                for (i, pt) in pts.enumerated() {
                    let c = CGPoint(x: x(pt.1, pt.0), y: y(pt.0))
                    if i == 0 { path.move(to: c) } else { path.addLine(to: c) }
                }
                clip.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
            }
            let lv = sounding.levels.filter { $0.pressure >= pTop }
            if let parcel {
                line(parcel.path.map { ($0.pressure, $0.temperature) }, color: .orange, width: 1.6, dash: [5, 4])
            }
            line(lv.compactMap { l in l.dewpoint.map { (l.pressure, $0) } }, color: .green, width: 2.4)
            line(lv.compactMap { l in l.temperature.map { (l.pressure, $0) } }, color: .red, width: 2.4)

            // LCL / LFC / EL ticks.
            if let parcel {
                func tick(_ p: Double?, _ label: String) {
                    guard let p, p >= pTop else { return }
                    let yy = y(p)
                    var path = Path()
                    path.move(to: CGPoint(x: plot.maxX - 40, y: yy))
                    path.addLine(to: CGPoint(x: plot.maxX - 22, y: yy))
                    ctx.stroke(path, with: .color(.primary), lineWidth: 1.2)
                    ctx.draw(Text(label).font(.system(size: 9, weight: .semibold)), at: CGPoint(x: plot.maxX - 10, y: yy))
                }
                tick(parcel.lclPressure, "LCL")
                tick(parcel.lfcPressure, "LFC")
                tick(parcel.elPressure, "EL")
            }

            // Wind barbs down the right side (about every 50 hPa).
            if showBarbs {
                var lastP = 2000.0
                for l in lv where l.wind != nil && lastP - l.pressure >= 45 {
                    lastP = l.pressure
                    WindBarb.draw(in: &ctx, at: CGPoint(x: size.width - barbW / 2, y: y(l.pressure)), wind: l.wind!, length: 22)
                }
            }
            ctx.stroke(Path(plot), with: .color(.gray.opacity(0.5)), lineWidth: 0.8)
        }
        .accessibilityLabel("Skew-T diagram for \(sounding.title)")
    }
}

private extension CGFloat {
    var clampedUnit: CGFloat { Swift.min(1, Swift.max(0, self)) }
    var inverted: CGFloat { 1 - self }
}

/// Wind barbs (half barb 5 kt, full 10 kt, pennant 50 kt), pointing into the wind.
enum WindBarb {
    static func draw(in ctx: inout GraphicsContext, at c: CGPoint, wind: WindVector, length: CGFloat) {
        let speed = Int((wind.speed / 5).rounded()) * 5
        if speed < 3 {
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)), with: .color(.primary), lineWidth: 1)
            return
        }
        // Shaft points toward where the wind comes from.
        let a = wind.fromDirection * .pi / 180
        let dir = CGVector(dx: sin(a), dy: -cos(a))
        let tip = CGPoint(x: c.x + dir.dx * length, y: c.y + dir.dy * length)
        var path = Path()
        path.move(to: c)
        path.addLine(to: tip)
        // Barbs on the clockwise side of the shaft.
        let perp = CGVector(dx: -dir.dy, dy: dir.dx)
        var remaining = speed
        var pos: CGFloat = 0
        let step: CGFloat = 4
        while remaining >= 50 {
            let p0 = CGPoint(x: tip.x - dir.dx * pos, y: tip.y - dir.dy * pos)
            let p1 = CGPoint(x: p0.x + perp.dx * 9, y: p0.y + perp.dy * 9)
            let p2 = CGPoint(x: tip.x - dir.dx * (pos + step + 1), y: tip.y - dir.dy * (pos + step + 1))
            var flag = Path()
            flag.move(to: p0); flag.addLine(to: p1); flag.addLine(to: p2); flag.closeSubpath()
            ctx.fill(flag, with: .color(.primary))
            remaining -= 50
            pos += step + 2
        }
        while remaining >= 10 {
            let p0 = CGPoint(x: tip.x - dir.dx * pos, y: tip.y - dir.dy * pos)
            path.move(to: p0)
            path.addLine(to: CGPoint(x: p0.x + perp.dx * 9 + dir.dx * 3, y: p0.y + perp.dy * 9 + dir.dy * 3))
            remaining -= 10
            pos += step
        }
        if remaining >= 5 {
            if pos == 0 { pos = step }
            let p0 = CGPoint(x: tip.x - dir.dx * pos, y: tip.y - dir.dy * pos)
            path.move(to: p0)
            path.addLine(to: CGPoint(x: p0.x + perp.dx * 5 + dir.dx * 1.5, y: p0.y + perp.dy * 5 + dir.dy * 1.5))
        }
        ctx.stroke(path, with: .color(.primary), lineWidth: 1.2)
    }
}

/// A hodograph: the wind profile's (u, v) points colored by height, with Bunkers storm motions.
struct HodographView: View {
    let profile: WindProfile
    var motion: DashboardCore.StormMotion?
    /// A second profile drawn faintly (e.g. the model under the radar's).
    var compare: WindProfile? = nil

    struct Band {
        let top: Double
        let color: Color
        let label: String
    }

    static let bands: [Band] = [
        Band(top: 1000, color: .red, label: "0–1 km"), Band(top: 3000, color: .green, label: "1–3 km"),
        Band(top: 6000, color: .yellow, label: "3–6 km"), Band(top: 9000, color: .cyan, label: "6–9 km"),
        Band(top: 20000, color: .purple, label: "9+ km"),
    ]

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let maxSpeed = max(40, (profile.levels.map(\.wind.speed) + [motion?.rightMover.speed ?? 0]).max() ?? 40)
            let ringStep = maxSpeed > 80 ? 20.0 : 10.0
            let range = (maxSpeed / ringStep).rounded(.up) * ringStep
            let k = (side / 2 - 8) / CGFloat(range)
            func pt(_ w: WindVector) -> CGPoint { CGPoint(x: center.x + CGFloat(w.u) * k, y: center.y - CGFloat(w.v) * k) }

            for r in stride(from: ringStep, through: range, by: ringStep) {
                let rr = CGFloat(r) * k
                ctx.stroke(Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)),
                           with: .color(.gray.opacity(0.3)), lineWidth: 0.7)
                ctx.draw(Text("\(Int(r))").font(.system(size: 9)).foregroundColor(.secondary),
                         at: CGPoint(x: center.x + rr - 8, y: center.y + 7))
            }
            var axes = Path()
            axes.move(to: CGPoint(x: center.x - side / 2, y: center.y)); axes.addLine(to: CGPoint(x: center.x + side / 2, y: center.y))
            axes.move(to: CGPoint(x: center.x, y: center.y - side / 2)); axes.addLine(to: CGPoint(x: center.x, y: center.y + side / 2))
            ctx.stroke(axes, with: .color(.gray.opacity(0.3)), lineWidth: 0.7)

            if let compare {
                var path = Path()
                for (i, l) in compare.levels.filter({ $0.heightAGL <= 9000 }).enumerated() {
                    if i == 0 { path.move(to: pt(l.wind)) } else { path.addLine(to: pt(l.wind)) }
                }
                ctx.stroke(path, with: .color(.gray.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }

            let lv = profile.levels.filter { $0.heightAGL <= 12000 }
            if lv.count > 1 {
                for i in 1..<lv.count {
                    let color = Self.bands.first { lv[i - 1].heightAGL < $0.top }?.color ?? .purple
                    var seg = Path()
                    seg.move(to: pt(lv[i - 1].wind))
                    seg.addLine(to: pt(lv[i].wind))
                    ctx.stroke(seg, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }
            if let motion {
                func dot(_ w: WindVector, _ label: String, _ color: Color) {
                    let p = pt(w)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(color))
                    ctx.draw(Text(label).font(.system(size: 10, weight: .bold)), at: CGPoint(x: p.x + 14, y: p.y - 8))
                }
                dot(motion.meanWind, "MW", .gray)
                dot(motion.leftMover, "LM", .blue)
                dot(motion.rightMover, "RM", .red)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Hodograph")
    }
}

/// The colour key under a hodograph.
struct HodographKey: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(HodographView.bands.prefix(4)), id: \.label) { b in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(b.color).frame(width: 14, height: 4)
                    Text(b.label).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
