import MapKit
import StormRadioCore

// Shared by every screen that uses MapKit (moved out of MapScreen.swift so the Map tab can be replaced on its own).
extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    init(_ c: CLLocationCoordinate2D) { self.init(lat: c.latitude, lon: c.longitude) }
}
