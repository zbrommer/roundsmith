// swift-tools-version: 6.0
import PackageDescription

// WorkoutCore: the workout model and the timer engine. Foundation only (no UI, storage or audio frameworks),
// so its tests run on Linux in CI.
let package = Package(
    name: "WorkoutCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "WorkoutCore", targets: ["WorkoutCore"]),
    ],
    targets: [
        .target(name: "WorkoutCore"),
        .testTarget(name: "WorkoutCoreTests", dependencies: ["WorkoutCore"]),
    ]
)
