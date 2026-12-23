// swift-tools-version:5.9
import PackageDescription

// Writes the sample chase files with the app's own exporter, so the PC tools are tested against exactly what the app
// saves. Only needed when the app's export format changes:  swift run --package-path . MakeSample ..
let package = Package(
    name: "MakeSample",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../../../../../Packages/ChaseLogCore"),
        .package(path: "../../../../../Packages/ChaseKit"),
        .package(path: "../../../../../Packages/StormRadioCore"),
    ],
    targets: [
        .executableTarget(name: "MakeSample", dependencies: ["ChaseLogCore", "ChaseKit", "StormRadioCore"]),
    ]
)
