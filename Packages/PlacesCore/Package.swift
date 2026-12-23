// swift-tools-version:5.9
import PackageDescription

// Map places (spec 09): gas and the last-gas warning, hail cover, pull-off spots, viewpoints and the chaseability map.
// Foundation only, so `swift test` runs on Linux; the screens are in App/Features/MapPlaces.
let package = Package(
    name: "PlacesCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "PlacesCore", targets: ["PlacesCore"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
        .package(path: "../MapCore"),
        .package(path: "../RoadsCore"),
    ],
    targets: [
        .target(
            name: "PlacesCore",
            dependencies: [
                .product(name: "ChaseKit", package: "ChaseKit"),
                .product(name: "StormRadioCore", package: "StormRadioCore"),
                .product(name: "MapCore", package: "MapCore"),
                .product(name: "RoadsCore", package: "RoadsCore"),
            ]
        ),
        .testTarget(name: "PlacesCoreTests", dependencies: ["PlacesCore"]),
    ]
)
