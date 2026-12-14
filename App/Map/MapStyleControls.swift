import SwiftUI
import UIKit
import ChaseKit
import MapCore

// Reusable controls for how a line looks on the map (spec 23): thickness with a live preview line, opacity, color,
// solid or dashed, and an outline for contrast. Layers › Borders and the N W S alert look use them; any other layer
// with a `MapLineStyle` (MapCore) can too: `LineStyleEditor(style: $binding)`.

/// A sample of a line style, drawn over a dark strip (like imagery) and a light strip (like the street map).
struct LinePreview: View {
    let style: MapLineStyle

    var body: some View {
        HStack(spacing: 0) {
            sample(env: MapEnvironment(overImagery: true), background: Color(red: 0.24, green: 0.27, blue: 0.18))
            sample(env: MapEnvironment(overImagery: false), background: Color(red: 0.93, green: 0.92, blue: 0.89))
        }
        .frame(height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Preview: \(style.summary)")
    }

    private func sample(env: MapEnvironment, background: Color) -> some View {
        let c = style.colors(in: env)
        return Canvas { ctx, size in
            var path = Path()
            path.move(to: CGPoint(x: 10, y: size.height / 2))
            path.addLine(to: CGPoint(x: size.width - 10, y: size.height / 2))
            let width = CGFloat(style.width)
            if style.casing {
                ctx.stroke(path, with: .color(Color(mapHex: c.casing).opacity(style.opacity * 0.55)),
                           style: StrokeStyle(lineWidth: width + 2.5, lineCap: .round))
            }
            // Round caps like the map: short dashes, long gaps.
            let dash: [CGFloat] = style.dashed ? [width * 1.5, width * 2.5] : []
            ctx.stroke(path, with: .color(Color(mapHex: c.line).opacity(style.opacity)),
                       style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
        }
        .background(background)
    }
}

/// Thickness from thin to bold, with a preview line under the slider.
struct ThicknessSlider: View {
    var title = "Thickness"
    @Binding var width: Double
    var range: ClosedRange<Double> = MapLineStyle.widthRange
    var color = "#FFFFFF"
    var dashed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(MapLineStyle.widthName(width)), \(String(format: "%.1f", width)) pt").foregroundStyle(.secondary)
            }
            Slider(value: $width, in: range, step: 0.25) {
                Text(title)
            } minimumValueLabel: {
                Text("Thin").font(.caption)
            } maximumValueLabel: {
                Text("Bold").font(.caption)
            }
            LinePreview(style: MapLineStyle(width: width, opacity: 1, color: color, dashed: dashed, casing: true))
                .frame(height: 28)
        }
        .padding(.vertical, 4)
    }
}

/// Opacity in percent.
struct OpacitySlider: View {
    var title = "Opacity"
    @Binding var opacity: Double
    var range: ClosedRange<Double> = 0.1...1

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((opacity * 100).rounded()))%").foregroundStyle(.secondary)
            }
            Slider(value: $opacity, in: range, step: 0.05) { Text(title) }
        }
        .padding(.vertical, 4)
    }
}

/// White, black, yellow, gray, or any color from the color picker.
struct LineColorChoice: View {
    var title = "Color"
    @Binding var hex: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            HStack(spacing: 14) {
                ForEach(MapLineStyle.swatches, id: \.hex) { swatch in
                    Button {
                        hex = swatch.hex
                    } label: {
                        VStack(spacing: 4) {
                            Circle()
                                .fill(Color(mapHex: swatch.hex))
                                .overlay(Circle().stroke(Color.secondary, lineWidth: 1))
                                .overlay(Circle().stroke(Color.accentColor, lineWidth: isChosen(swatch.hex) ? 3 : 0).padding(-4))
                                .frame(width: 36, height: 36)
                            Text(swatch.name).font(.caption)
                        }
                        .frame(minWidth: 48, minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.name)
                    .accessibilityAddTraits(isChosen(swatch.hex) ? .isSelected : [])
                }
                Spacer(minLength: 0)
                ColorPicker(selection: pickerColor, supportsOpacity: false) {
                    Text("Other").font(.caption)
                }
                .fixedSize()
            }
        }
        .padding(.vertical, 4)
    }

    private func isChosen(_ swatch: String) -> Bool { swatch.caseInsensitiveCompare(hex) == .orderedSame }

    private var pickerColor: Binding<Color> {
        Binding(get: { Color(mapHex: hex) }, set: { hex = $0.mapHexString })
    }
}

/// Solid or dashed.
struct DashChoice: View {
    @Binding var dashed: Bool

    var body: some View {
        Picker("Line", selection: $dashed) {
            Text("Solid").tag(false)
            Text("Dashed").tag(true)
        }
        .pickerStyle(.segmented)
    }
}

/// Every control for one line: preview, thickness, opacity, color, solid or dashed, outline.
struct LineStyleEditor: View {
    @Binding var style: MapLineStyle

    var body: some View {
        LinePreview(style: style)
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        ThicknessSlider(width: $style.width, color: style.color, dashed: style.dashed)
        OpacitySlider(opacity: $style.opacity)
        LineColorChoice(hex: $style.color)
        DashChoice(dashed: $style.dashed)
        Toggle(isOn: $style.casing) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Outline for contrast")
                Text("A thin dark edge under a light line (light under a dark one), so it shows over fields, forest and snow.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

extension Color {
    /// "#RRGGBB" of this color (for MapCore styles).
    var mapHexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
