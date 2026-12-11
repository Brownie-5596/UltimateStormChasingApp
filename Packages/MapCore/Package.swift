// swift-tools-version:5.9
import PackageDescription

// The map engine's logic (spec 01): style building, imagery list, the layer protocol other map modules use,
// the "ahead of me" helper, offline download planning and PMTiles headers.
// No UIKit, SwiftUI, MapKit or MapLibre in here: `swift test` must run on Linux. The drawing is in App/Map.
let package = Package(
    name: "MapCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "MapCore", targets: ["MapCore"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
    ],
    targets: [
        .target(
            name: "MapCore",
            dependencies: [
                .product(name: "ChaseKit", package: "ChaseKit"),
                .product(name: "StormRadioCore", package: "StormRadioCore"),
            ],
            resources: [.copy("MapResources")]
        ),
        .testTarget(
            name: "MapCoreTests",
            dependencies: ["MapCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
