// swift-tools-version:5.9
import PackageDescription

// Spec 06 (Chase tab): the chase log, marks, timers, recovery log, guides and achievements, as Linux-testable logic.
// No UIKit, SwiftUI, MapKit or CoreLocation in here: `swift test` must run on Linux.
let package = Package(
    name: "ChaseLogCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "ChaseLogCore", targets: ["ChaseLogCore"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
        .package(path: "../MapCore"),
    ],
    targets: [
        .target(name: "ChaseLogCore", dependencies: [
            .product(name: "ChaseKit", package: "ChaseKit"),
            .product(name: "StormRadioCore", package: "StormRadioCore"),
            .product(name: "MapCore", package: "MapCore"),
        ]),
        .testTarget(name: "ChaseLogCoreTests", dependencies: ["ChaseLogCore"], resources: [.copy("Fixtures")]),
    ]
)
