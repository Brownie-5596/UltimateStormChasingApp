import SwiftUI
import MapLibre

/// The MapLibre map view in SwiftUI. All the work is in `MapController`.
struct MapLibreView: UIViewRepresentable {
    let controller: MapController

    func makeUIView(context: Context) -> MLNMapView {
        controller.mapView ?? controller.makeMapView()
    }

    func updateUIView(_ uiView: MLNMapView, context: Context) {}
}
