import SwiftUI

/// The Map tab. THE SEAM for spec 01: replace `MapScreen()` (Storm Radio's Apple Maps screen, App/Views/MapScreen.swift)
/// with the MapLibre map. Nothing else in the app refers to `MapScreen`.
struct MapTab: View {
    var body: some View {
        MapScreen()
    }
}
