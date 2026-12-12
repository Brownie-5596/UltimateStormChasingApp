// swift-tools-version:5.9
import PackageDescription

// Dashboard tab (spec 11): the weather-wall panels, modes, big-text readouts and the night & photo section, as
// Linux-testable logic (parsers, sounding and hodograph math, sun / moon / Milky Way, sprite geometry). No UIKit,
// SwiftUI, MapKit or CoreLocation in here: `swift test` must run on Linux.
let package = Package(
    name: "DashboardCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "DashboardCore", targets: ["DashboardCore"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
    ],
    targets: [
        .target(name: "DashboardCore", dependencies: [
            .product(name: "ChaseKit", package: "ChaseKit"),
            .product(name: "StormRadioCore", package: "StormRadioCore"),
        ]),
        .testTarget(name: "DashboardCoreTests", dependencies: ["DashboardCore"], resources: [.copy("Fixtures")]),
    ]
)
