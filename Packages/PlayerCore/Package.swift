// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PlayerCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PlayerCore", targets: ["PlayerCore"]),
        // The downloader's pure logic, shared by the app and its downloader XPC service (no GRDB, no UI).
        .library(name: "DownloadCore", targets: ["DownloadCore"]),
    ],
    dependencies: [
        // The only third-party dependency. Pinned exactly (not "from:") so every build path resolves the same
        // version, including Xcode builds of the generated project, which ignore this package's Package.resolved.
        // Update deliberately: bump here, run `swift package update`, run all tests, commit both files.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(
            name: "DownloadCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .target(
            name: "PlayerCore",
            dependencies: ["DownloadCore", .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "DownloadCoreTests",
            dependencies: ["DownloadCore"],
            resources: [.copy("Fixtures")],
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
