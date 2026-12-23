// swift-tools-version:5.9
import PackageDescription

// Map hazards (spec 08). Winter half: 511 closures, advisories, conditions, crashes and cameras, black ice, blowing
// snow, whiteout escape and stuck drivers. Foundation only, so `swift test` runs on Linux; the screens and the
// downloads are in App/Features/MapHazards. Ground half: mud, low water, hydroplaning and deer.
let package = Package(
    name: "HazardsCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "HazardsCore", targets: ["HazardsCore"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
        .package(path: "../MapCore"),
        .package(path: "../LocalCore"),
        .package(path: "../RoadsCore"),
    ],
    targets: [
        .target(
            name: "HazardsCore",
            dependencies: [
                .product(name: "ChaseKit", package: "ChaseKit"),
                .product(name: "StormRadioCore", package: "StormRadioCore"),
                .product(name: "MapCore", package: "MapCore"),
                .product(name: "LocalCore", package: "LocalCore"),
                .product(name: "RoadsCore", package: "RoadsCore"),
            ],
            resources: [.copy("Resources/bridges.bin")]
        ),
        .testTarget(name: "HazardsCoreTests", dependencies: ["HazardsCore"], resources: [.copy("Fixtures")]),
    ]
)
