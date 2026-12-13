import Foundation
import SwiftUI
import RadioPlusShared
#if canImport(ActivityKit)
import ActivityKit

/// Spec 12: the radio's Live Activity (lock screen and Dynamic Island). Compiled into both the app and the widget
/// extension. Local updates only: the running app updates it; there is no push with a free Apple ID.
struct RadioActivityAttributes: ActivityAttributes {
    typealias ContentState = RadioLiveState
    /// The radio profile in use when it started ("Chase day").
    var profileName: String
}
#endif

/// Where the app and the widget share the radio snapshot, if the sideloader gave the app an App Group. Without one
/// the widget downloads its own short summary (alerts at your location and sunset).
enum RadioSharedContainer {
    static func url() -> URL? {
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) }
        for g in SharedGroup.candidates(fromProfile: profile) {
            if let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) { return u }
        }
        return nil
    }

    static func snapshotURL() -> URL? { url()?.appendingPathComponent(RadioSnapshot.fileName) }

    static func readSnapshot() -> RadioSnapshot? {
        guard let u = snapshotURL(), let d = try? Data(contentsOf: u) else { return nil }
        return RadioSnapshot.decode(d)
    }

    /// True when it was written.
    @discardableResult
    static func write(_ s: RadioSnapshot) -> Bool {
        guard let u = snapshotURL(), let d = s.encoded() else { return false }
        return (try? d.write(to: u, options: .atomic)) != nil
    }
}

extension Color {
    /// "#FF9500" → color (purple if it can't be read).
    init(radioHex hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { self = .purple; return }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    /// Dark text reads better on light colors (yellow, cyan...).
    static func radioPrefersDarkText(_ hex: String) -> Bool {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return false }
        let r = Double((v >> 16) & 0xFF), g = Double((v >> 8) & 0xFF), b = Double(v & 0xFF)
        return (0.299 * r + 0.587 * g + 0.114 * b) > 170
    }
}
