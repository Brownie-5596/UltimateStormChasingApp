// swift-tools-version:5.9
import PackageDescription

// Core check (spec 27): what radar thinks is inside a storm's core, the reasons not to drive into it, and the core
// sample log, as Linux-testable logic. No UIKit, SwiftUI, MapKit, CoreLocation or MapLibre.
let package = Package(
    name: "CoreCheckCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "CoreCheckCore", targets: ["CoreCheckCore"]),
    ],
    dependencies: [
        .package(path: "../StormRadioCore"),
        .package(path: "../ChaseKit"),
        .package(path: "../MapCore"),
        .package(path: "../MapToolsCore"),
    ],
    targets: [
        .target(name: "CoreCheckCore", dependencies: ["StormRadioCore", "ChaseKit", "MapCore", "MapToolsCore"]),
        .testTarget(name: "CoreCheckCoreTests", dependencies: ["CoreCheckCore", "StormRadioCore", "ChaseKit", "MapCore", "MapToolsCore"],
                    resources: [.copy("Fixtures")]),
    ]
)
