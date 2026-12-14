import Foundation
import ChaseKit

// State, county, country and NWS office lines for the whole U.S. (spec 23), from the bundled `borders.pmtiles`
// (built by Packages/MapCore/tools/borders/make_borders.py). Each kind of line is its own layer with its own switch,
// and its look (thickness, opacity, color, dashes, outline) comes from `BorderSettings` in Map settings.

/// How one kind of line looks. Reusable by any layer that draws lines (`styleLayers`), and by the app's line style
/// controls (thickness, opacity, color, dashes, outline).
public struct MapLineStyle: Codable, Hashable, Sendable {
    /// Width in points at the middle zooms (the map draws it a bit thinner zoomed out and thicker zoomed in).
    public var width: Double
    /// 0...1
    public var opacity: Double
    /// "#RRGGBB"
    public var color: String
    public var dashed: Bool
    /// A thin contrasting line under it (dark under a light line, light under a dark one) so it reads on any background.
    public var casing: Bool

    public init(width: Double, opacity: Double = 1, color: String = MapLineStyle.white, dashed: Bool = false, casing: Bool = true) {
        self.width = width
        self.opacity = opacity
        self.color = color
        self.dashed = dashed
        self.casing = casing
    }

    public static let white = "#FFFFFF"
    public static let black = "#000000"
    public static let yellow = "#FFD60A"
    public static let gray = "#8E8E93"

    /// The color choices shown as swatches (anything else comes from the color picker).
    public static let swatches: [(name: String, hex: String)] = [("White", white), ("Black", black), ("Yellow", yellow), ("Gray", gray)]

    /// Thickness slider range, in points.
    public static let widthRange: ClosedRange<Double> = 0.5...6

    /// "Thin", "Medium", "Bold", "Extra bold" for a width.
    public static func widthName(_ w: Double) -> String {
        switch w {
        case ..<1.25: return "Thin"
        case ..<2.25: return "Medium"
        case ..<3.75: return "Bold"
        default: return "Extra bold"
        }
    }

    /// One line describing the look: "Bold white, solid, with outline, 100%".
    public var summary: String {
        let name = MapLineStyle.swatches.first { $0.hex.caseInsensitiveCompare(color) == .orderedSame }?.name.lowercased() ?? "custom color"
        var parts = ["\(MapLineStyle.widthName(width)) \(name)", dashed ? "dashed" : "solid"]
        if casing { parts.append("with outline") }
        parts.append("\(Int((opacity * 100).rounded()))%")
        return parts.joined(separator: ", ")
    }

    // MARK: Colors

    /// Red, green, blue (0...1) of a "#RRGGBB" string (nil if it isn't one).
    public static func rgb(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s.prefix(6), radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// Relative brightness, 0 (black) to 1 (white).
    public static func luminance(_ hex: String) -> Double {
        guard let c = rgb(hex) else { return 0.5 }
        return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
    }

    public static func isLight(_ hex: String) -> Bool { luminance(hex) > 0.6 }

    /// The line color actually drawn and its outline color. On a light street map a light line wouldn't show, so it's
    /// drawn dark with a light outline (the reverse of imagery).
    public func colors(in env: MapEnvironment) -> (line: String, casing: String) {
        let line = MapLineStyle.rgb(color) == nil ? MapLineStyle.white : color
        if env.lightBackground && MapLineStyle.isLight(line) {
            return ("#2C2C2E", MapLineStyle.white)
        }
        return (line, MapLineStyle.isLight(line) ? MapLineStyle.black : MapLineStyle.white)
    }

    // MARK: Style layers

    /// Width over zoom: thinner zoomed out, thicker zoomed in.
    public func widthExpression(scale: Double, extra: Double = 0) -> JSONValue {
        ["interpolate", ["linear"], ["zoom"],
         3, .num(((width * 0.6) + extra) * scale), 7, .num((width + extra) * scale), 12, .num(((width * 1.4) + extra) * scale)]
    }

    /// The casing (always there, invisible when the outline is off, so switching it doesn't rebuild the map) and the
    /// line, ids `<id>.casing` and `<id>`.
    public func styleLayers(id: String, source: String, sourceLayer: String?, env: MapEnvironment, minzoom: Double = 0,
                            dash: [Double] = [1.5, 2.5]) -> [MapStyleLayer] {
        let c = colors(in: env)
        // Round caps solid or dashed (so switching dashes changes only paint, live): each dash grows by half a width
        // at both ends, so dash patterns are written short on, long off ([1.5, 2.5] looks like 2.5 on, 1.5 off).
        let layout: [String: JSONValue] = ["line-join": "round", "line-cap": "round"]
        var linePaint: [String: JSONValue] = [
            "line-color": .string(c.line),
            "line-opacity": .num(max(0, min(1, opacity))),
            "line-width": widthExpression(scale: env.scale),
        ]
        if dashed { linePaint["line-dasharray"] = .array(dash.map { .num($0) }) }
        let casingPaint: [String: JSONValue] = [
            "line-color": .string(c.casing),
            "line-opacity": .num(casing ? max(0, min(1, opacity)) * 0.55 : 0),
            "line-width": widthExpression(scale: env.scale, extra: 2.5),
        ]
        return [
            MapStyleLayer(id: "\(id).casing", kind: .line, source: source, sourceLayer: sourceLayer, minzoom: minzoom,
                          layout: layout, paint: casingPaint),
            MapStyleLayer(id: id, kind: .line, source: source, sourceLayer: sourceLayer, minzoom: minzoom,
                          layout: layout, paint: linePaint),
        ]
    }
}

/// The look of every kind of border (Map settings › `borders`).
public struct BorderSettings: Codable, Hashable, Sendable {
    public var states: MapLineStyle
    public var counties: MapLineStyle
    public var country: MapLineStyle
    public var cwa: MapLineStyle
    /// County lines show from this zoom (0 = always).
    public var countyMinZoom: Double

    public init(states: MapLineStyle = BorderSettings.defaultStates, counties: MapLineStyle = BorderSettings.defaultCounties,
                country: MapLineStyle = BorderSettings.defaultCountry, cwa: MapLineStyle = BorderSettings.defaultCWA,
                countyMinZoom: Double = 0) {
        self.states = states
        self.counties = counties
        self.country = country
        self.cwa = cwa
        self.countyMinZoom = countyMinZoom
    }

    public static let defaultStates = MapLineStyle(width: 2.5, opacity: 1, color: MapLineStyle.white, dashed: false, casing: true)
    public static let defaultCounties = MapLineStyle(width: 1, opacity: 0.6, color: MapLineStyle.white, dashed: false, casing: true)
    public static let defaultCountry = MapLineStyle(width: 3, opacity: 1, color: MapLineStyle.white, dashed: false, casing: true)
    public static let defaultCWA = MapLineStyle(width: 2, opacity: 0.9, color: "#64D2FF", dashed: true, casing: true)

    /// "Show county lines from zoom" choices (0 = always).
    public static let countyZoomChoices: [Double] = [0, 4, 5, 6, 7, 8]

    public static func zoomName(_ z: Double) -> String { z <= 0 ? "Always" : "Zoom \(Int(z)) and closer" }

    public func style(_ kind: BorderKind) -> MapLineStyle {
        switch kind {
        case .states: return states
        case .counties: return counties
        case .country: return country
        case .cwa: return cwa
        }
    }

    public mutating func setStyle(_ style: MapLineStyle, for kind: BorderKind) {
        switch kind {
        case .states: states = style
        case .counties: counties = style
        case .country: country = style
        case .cwa: cwa = style
        }
    }

    public static func defaultStyle(_ kind: BorderKind) -> MapLineStyle { BorderSettings().style(kind) }
}

/// The NWS alerts layers' look (Map settings › `alertLook`). Values are the warnings'; watches, advisories and
/// statements keep their lighter look in proportion.
public struct MapAlertLook: Codable, Hashable, Sendable {
    /// Fill opacity of warnings (0...0.8). Default 0.28.
    public var fillOpacity: Double
    /// Outline width of warnings in points. Default 2.5.
    public var outlineWidth: Double

    public init(fillOpacity: Double = MapAlertLook.defaultFill, outlineWidth: Double = MapAlertLook.defaultWidth) {
        self.fillOpacity = fillOpacity
        self.outlineWidth = outlineWidth
    }

    public static let defaultFill = 0.28
    public static let defaultWidth = 2.5
    public static let fillRange: ClosedRange<Double> = 0...0.8
    public static let widthRange: ClosedRange<Double> = 0.5...6

    /// Multiplies each category's default fill opacity.
    public var fillFactor: Double { max(0, fillOpacity) / MapAlertLook.defaultFill }
    /// Multiplies each alert's outline width.
    public var widthFactor: Double { max(0.1, outlineWidth) / MapAlertLook.defaultWidth }
}

/// The four kinds of border line.
public enum BorderKind: String, CaseIterable, Sendable, Identifiable {
    case states, counties, country, cwa

    public var id: String { rawValue }

    /// The layer id (switch in Layers › Borders).
    public var layerID: String {
        switch self {
        case .states: return MapEngineInfo.states
        case .counties: return MapEngineInfo.counties
        case .country: return MapEngineInfo.country
        case .cwa: return MapEngineInfo.cwa
        }
    }

    public var title: String { MapEngineInfo.layer(layerID).title }

    /// The vector layer in borders.pmtiles.
    public var sourceLayer: String { rawValue }

    /// Dash pattern in line widths (drawn with round caps: see `MapLineStyle.styleLayers`).
    var dash: [Double] {
        switch self {
        case .counties: return [2, 3]
        case .cwa: return [3, 3]
        case .states, .country: return [1.5, 2.5]
        }
    }

    /// The base map's own lines this layer replaces (hidden while it's on, so there are no double lines).
    public var replacesBase: Set<BaseLayerKind> {
        switch self {
        case .states: return [.stateBoundary]
        case .country: return [.countryBoundary]
        case .counties, .cwa: return []
        }
    }

    public static func of(layerID: String) -> BorderKind? { allCases.first { $0.layerID == layerID } }
}

/// One kind of border from the bundled border tiles: state lines, country lines or NWS office areas. County lines are
/// `CountyLinesLayer` (they also have cards and driving alerts) and draw the same way.
public struct BorderLayer: MapLayerModule {
    public let kind: BorderKind
    public init(_ kind: BorderKind) { self.kind = kind }

    public var info: MapLayerInfo { MapEngineInfo.layer(kind.layerID) }
    public var replacesBase: Set<BaseLayerKind> { kind.replacesBase }

    public var legend: [MapLegendItem] {
        let s = BorderSettings.defaultStyle(kind)
        switch kind {
        case .cwa: return [MapLegendItem("Edge of an N W S office's area", color: s.color, swatch: .dashed)]
        default: return []
        }
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { BorderTiles.sources(layerID: info.id) }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        var layers = BorderTiles.lineLayers(kind, env: env)
        if kind == .cwa {
            let c = env.borders.cwa.colors(in: env)
            layers.append(MapStyleLayer(id: "\(info.id).label", kind: .symbol, source: info.id, sourceLayer: "cwa_labels", minzoom: 5,
                                        layout: ["text-field": ["get", "wfo"], "text-font": MapFonts.bold, "text-size": .num(13 * env.scale),
                                                 "text-letter-spacing": 0.15],
                                        paint: ["text-color": .string(c.line), "text-opacity": 0.9,
                                                "text-halo-color": .string(c.casing), "text-halo-width": 1.2]))
        }
        return layers
    }
}

/// The bundled border tiles.
public enum BorderTiles {
    public static let attribution = "Borders: U.S. Census Bureau, N W S, Natural Earth"

    /// The border file as a source for one layer (each layer has its own source id; they all read the same file).
    public static func sources(layerID: String) -> [MapSource] {
        guard let url = MapResources.bordersURL else { return [] }
        return [.pmtiles(layerID, file: url, attribution: "U.S. Census Bureau, NWS, Natural Earth")]
    }

    /// Casing and line for one kind, with its look from settings.
    public static func lineLayers(_ kind: BorderKind, env: MapEnvironment) -> [MapStyleLayer] {
        let style = env.borders.style(kind)
        let minzoom = kind == .counties ? max(0, env.borders.countyMinZoom) : 0
        return style.styleLayers(id: "\(kind.layerID).line", source: kind.layerID, sourceLayer: kind.sourceLayer, env: env,
                                 minzoom: minzoom, dash: kind.dash)
    }
}
