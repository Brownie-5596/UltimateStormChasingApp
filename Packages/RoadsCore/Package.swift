// swift-tools-version:5.9
import PackageDescription

// Map roads (spec 03): road surface, speeds, intersections, railroads, bridges, rivers, driven roads, corrections,
// surface detection and the roads driving alerts. Foundation only, so `swift test` runs on Linux; the screens and
// the motion sensor are in App/Features/MapRoads.
let package = Package(
    name: "RoadsCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "RoadsCore", targets: ["RoadsCore"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
        .package(path: "../MapCore"),
    ],
    targets: [
        .target(
            name: "RoadsCore",
            dependencies: [
                .product(name: "ChaseKit", package: "ChaseKit"),
                .product(name: "StormRadioCore", package: "StormRadioCore"),
                .product(name: "MapCore", package: "MapCore"),
            ]
        ),
        .testTarget(name: "RoadsCoreTests", dependencies: ["RoadsCore"]),
    ]
)
