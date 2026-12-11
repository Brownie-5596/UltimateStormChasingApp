import SwiftUI

/// The Map tab (spec 01): the MapLibre map with imagery, the vector base map and every module's layers.
/// Storm Radio's old Apple Maps screen (App/Views/MapScreen.swift) is no longer shown.
struct MapTab: View {
    var body: some View {
        ChaseMapScreen()
    }
}
