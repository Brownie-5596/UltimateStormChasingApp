// swift-tools-version:5.9
import PackageDescription

// Map tools (spec 10): offline routing on the downloaded road graph, escape check, intercept calculator, storm-side
// check, chaser traffic and cell signal, as Linux-testable logic. No UIKit, SwiftUI, MapKit, CoreLocation or MapLibre.
let package = Package(
    name: "MapToolsCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "MapToolsCore", targets: ["MapToolsCore"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
        .package(path: "../MapCore"),
        .package(path: "../HazardsCore"),
    ],
    targets: [
        .target(name: "MapToolsCore", dependencies: [
            .product(name: "ChaseKit", package: "ChaseKit"),
            .product(name: "StormRadioCore", package: "StormRadioCore"),
            .product(name: "MapCore", package: "MapCore"),
            .product(name: "HazardsCore", package: "HazardsCore"),
        ]),
        .testTarget(name: "MapToolsCoreTests", dependencies: ["MapToolsCore"], resources: [.copy("Fixtures")]),
    ]
)
