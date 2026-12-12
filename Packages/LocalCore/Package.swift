// swift-tools-version:5.9
import PackageDescription

// Feed › Local (spec 04): local reports (ranking, merging, muting, replay, map layer), who-to-call and the report
// formatter. Foundation only, so `swift test` runs on Linux.
let package = Package(
    name: "LocalCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "LocalCore", targets: ["LocalCore"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
        .package(path: "../MapCore"),
    ],
    targets: [
        .target(
            name: "LocalCore",
            dependencies: [
                .product(name: "ChaseKit", package: "ChaseKit"),
                .product(name: "StormRadioCore", package: "StormRadioCore"),
                .product(name: "MapCore", package: "MapCore"),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "LocalCoreTests", dependencies: ["LocalCore"]),
    ]
)
