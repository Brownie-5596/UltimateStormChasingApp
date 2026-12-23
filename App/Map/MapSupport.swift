import SwiftUI
import UIKit
import ChaseKit
import StormRadioCore
import MapCore

extension UIColor {
    /// A color from MapCore's "#RRGGBB" (or "#RRGGBBAA") strings.
    convenience init(mapHex hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0
        let r, g, b, a: CGFloat
        if s.count == 8 {
            r = CGFloat((v >> 24) & 0xFF) / 255
            g = CGFloat((v >> 16) & 0xFF) / 255
            b = CGFloat((v >> 8) & 0xFF) / 255
            a = CGFloat(v & 0xFF) / 255
        } else {
            r = CGFloat((v >> 16) & 0xFF) / 255
            g = CGFloat((v >> 8) & 0xFF) / 255
            b = CGFloat(v & 0xFF) / 255
            a = 1
        }
        self.init(red: r, green: g, blue: b, alpha: a)
    }
}

extension Color {
    init(mapHex hex: String) { self.init(uiColor: UIColor(mapHex: hex)) }
}

/// Draws a layer's `MapImage` (an SF Symbol, optionally on a colored circle) for the map style.
enum MapImageRenderer {
    static func image(_ i: MapImage, scale: Double = 1) -> UIImage {
        let side = CGFloat(i.size * scale)
        let size = CGSize(width: side, height: side)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            if let bg = i.background {
                let path = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5))
                UIColor(mapHex: bg).setFill()
                path.fill()
                UIColor.white.setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }
            let pointSize = i.background == nil ? side * 0.85 : side * 0.5
            // The app's own icons ("uc.funnel") or an SF Symbol.
            guard let symbol = ChaseIcons.uiImage(i.systemName, pointSize: ChaseIcons.isCustom(i.systemName) ? pointSize * 1.1 : pointSize)?
                .withTintColor(UIColor(mapHex: i.color), renderingMode: .alwaysOriginal) else { return }
            // Wide symbols (Apple's tornado) shrink to fit instead of being cut off at the edges.
            let fit = min(1, side / max(symbol.size.width, symbol.size.height, 1))
            let s = CGSize(width: symbol.size.width * fit, height: symbol.size.height * fit)
            symbol.draw(in: CGRect(x: (side - s.width) / 2, y: (side - s.height) / 2, width: s.width, height: s.height))
        }
    }
}

/// API keys for map imagery, kept in the Keychain (never in settings or exports).
enum MapKeys {
    static func key(_ account: String) -> String? {
        guard let k = KeychainStore.get(account)?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty else { return nil }
        return k
    }

    static func has(_ account: String) -> Bool { key(account) != nil }

    /// Posted when a key is saved or removed (the map rebuilds its imagery).
    static let changed = Notification.Name("MapKeysChanged")

    static func set(_ value: String?, for account: String) {
        KeychainStore.set(value?.trimmingCharacters(in: .whitespacesAndNewlines), for: account)
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

/// Downloaded map files (PMTiles) in the offline store, with their headers.
enum MapOfflineFiles {
    private static var headerCache: [String: PMTilesHeader] = [:]

    /// Every downloaded `.pmtiles` file, by module folder.
    @MainActor
    static func all(_ store: OfflineStore) -> [String: [OfflineLayerFile]] {
        var out: [String: [OfflineLayerFile]] = [:]
        for item in store.items() where item.name.hasSuffix(".pmtiles") {
            let cacheKey = "\(item.url.path)|\(item.sizeBytes)|\(item.modified.timeIntervalSince1970)"
            let header: PMTilesHeader?
            if let h = headerCache[cacheKey] { header = h } else {
                header = try? PMTilesHeader(contentsOf: item.url)
                if let header { headerCache[cacheKey] = header }
            }
            guard let header, header.mapLibreCanRead else { continue }
            let region = item.meta?.region ?? regionFromName(item.name)
            out[item.module, default: []].append(OfflineLayerFile(module: item.module, name: item.name, url: item.url,
                                                                  region: region, header: header))
        }
        for k in out.keys { out[k]?.sort { $0.name < $1.name } }
        return out
    }

    /// "roads-nd.pmtiles" → "ND".
    static func regionFromName(_ name: String) -> String {
        let base = name.replacingOccurrences(of: ".pmtiles", with: "")
        return (base.split(separator: "-").last.map(String.init) ?? base).uppercased()
    }
}

extension GeoPoint {
    /// "46.877, -96.79" for display.
    var mapText: String { String(format: "%.4f, %.4f", lat, lon) }
}
