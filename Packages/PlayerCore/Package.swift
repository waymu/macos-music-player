// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PlayerCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PlayerCore", targets: ["PlayerCore"]),
    ],
    // No third-party dependencies (v2 brief).
    targets: [
        .target(
            name: "PlayerCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "PlayerCoreTests",
            dependencies: ["PlayerCore"],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
