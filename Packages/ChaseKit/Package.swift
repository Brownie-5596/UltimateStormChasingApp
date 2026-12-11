// swift-tools-version:5.9
import PackageDescription

// Shared, Linux-testable building blocks for every module of the app (spec 00).
// No UIKit, SwiftUI, MapKit or MapLibre in here: `swift test` must run on Linux.
let package = Package(
    name: "ChaseKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "ChaseKit", targets: ["ChaseKit"]),
    ],
    dependencies: [
        .package(path: "../StormRadioCore"),
    ],
    targets: [
        .target(name: "ChaseKit", dependencies: [.product(name: "StormRadioCore", package: "StormRadioCore")]),
        .testTarget(
            name: "ChaseKitTests",
            dependencies: ["ChaseKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
