import SwiftUI
import UIKit

// The app's own report and mark icons (spec 20), in App/Map/ChaseIcons.xcassets: names start with "uc."
// ("uc.funnel", "uc.wallcloud.rotating"). Everything else is an SF Symbol. Sources and preview:
// Packages/MapCore/tools/icons/. "uc.tornado" is a stable name for Apple's own `tornado` symbol (spec 24), so saved
// marks and reports keep working.

enum ChaseIcons {
    /// App icon names that show one of Apple's symbols instead of a drawing of our own.
    private static let appleSymbols = ["uc.tornado": "tornado"]

    /// The name to draw: Apple's symbol where the app uses one, else the name unchanged.
    static func resolved(_ name: String) -> String { appleSymbols[name] ?? name }

    /// True for icons drawn for this app (in the asset catalog), false for SF Symbols, "uc.tornado" included.
    static func isCustom(_ name: String) -> Bool { resolved(name).hasPrefix("uc.") }

    /// A tintable UIImage for either kind of icon.
    static func uiImage(_ name: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .bold) -> UIImage? {
        if isCustom(name) {
            guard let img = UIImage(named: name) else { return nil }
            let side = pointSize * 1.15
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
            return renderer.image { _ in img.draw(in: CGRect(x: 0, y: 0, width: side, height: side)) }
                .withRenderingMode(.alwaysTemplate)
        }
        return UIImage(systemName: resolved(name), withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    }
}

extension Image {
    /// An app icon ("uc.…") or an SF Symbol, both tintable.
    init(icon name: String) {
        if ChaseIcons.isCustom(name) {
            self = Image(name).renderingMode(.template)
        } else {
            self = Image(systemName: ChaseIcons.resolved(name))
        }
    }
}

/// `Label(title, systemImage:)` that also takes the app's own icons. Custom icons get a frame matching the text size.
struct IconLabel: View {
    let title: String
    let icon: String

    init(_ title: String, icon: String) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            IconImage(icon)
        }
    }
}

/// An icon sized like an SF Symbol at the current font (custom icons scale with Dynamic Type).
struct IconImage: View {
    let name: String
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 20

    init(_ name: String) { self.name = name }

    var body: some View {
        if ChaseIcons.isCustom(name) {
            Image(icon: name).resizable().scaledToFit().frame(width: side, height: side)
        } else {
            Image(systemName: ChaseIcons.resolved(name))
        }
    }
}
