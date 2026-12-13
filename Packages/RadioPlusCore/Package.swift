// swift-tools-version:5.9
import PackageDescription

// Spec 12 (Radio additions): new announcement types (storm-track ETAs, ground blizzard, first storm, close lightning,
// driving alerts, fatigue, urgent local reports), quiet hours, and the data behind the widget and Live Activity, as
// Linux-testable logic. No UIKit, SwiftUI, WidgetKit, ActivityKit or CoreLocation in here: `swift test` runs on Linux.
//
// Two products:
// - RadioPlusShared: the small snapshot types the widget extension also reads (Foundation only, no dependencies).
// - RadioPlusCore: everything else (depends on the radio engine, ChaseKit and DashboardCore's ProbSevere parser).
let package = Package(
    name: "RadioPlusCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "RadioPlusCore", targets: ["RadioPlusCore"]),
        .library(name: "RadioPlusShared", targets: ["RadioPlusShared"]),
    ],
    dependencies: [
        .package(path: "../ChaseKit"),
        .package(path: "../StormRadioCore"),
        .package(path: "../DashboardCore"),
    ],
    targets: [
        .target(name: "RadioPlusShared"),
        .target(name: "RadioPlusCore", dependencies: [
            "RadioPlusShared",
            .product(name: "ChaseKit", package: "ChaseKit"),
            .product(name: "StormRadioCore", package: "StormRadioCore"),
            .product(name: "DashboardCore", package: "DashboardCore"),
        ]),
        .testTarget(name: "RadioPlusCoreTests", dependencies: ["RadioPlusCore", "RadioPlusShared"], resources: [.copy("Fixtures")]),
    ]
)
