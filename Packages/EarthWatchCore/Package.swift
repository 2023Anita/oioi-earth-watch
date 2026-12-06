// swift-tools-version:5.10
// EarthWatchCore — pure Swift logic for OiOi Earth Watch (no Apple UI frameworks).
// Builds and tests on Linux (swift build / swift test) and is linked into the iOS app target.
import PackageDescription

let package = Package(
    name: "EarthWatchCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "EarthWatchCore", targets: ["EarthWatchCore"]),
    ],
    targets: [
        .target(name: "EarthWatchCore"),
        .testTarget(
            name: "EarthWatchCoreTests",
            dependencies: ["EarthWatchCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
