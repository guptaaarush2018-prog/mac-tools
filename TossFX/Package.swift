// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TossFX",
    platforms: [.macOS(.v14)],
    targets: [
        // Plain logic with no UI, so it can be unit tested.
        .target(name: "TossCore"),
        .executableTarget(name: "TossFX", dependencies: ["TossCore"]),
        .testTarget(name: "TossCoreTests", dependencies: ["TossCore"]),
    ]
)
