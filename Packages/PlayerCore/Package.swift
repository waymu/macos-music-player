// swift-tools-version: 6.2
import PackageDescription

/// The download targets aren't performance-critical (small strings, process plumbing): optimize them for size, since
/// they're linked into both the app and its XPC service (docs/design/youtube-download.md §7).
let downloadSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .unsafeFlags(["-Osize"], .when(configuration: .release)),
]

let package = Package(
    name: "PlayerCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PlayerCore", targets: ["PlayerCore"]),
        // YouTube downloads, split by who links what (each binary only carries what it uses; no GRDB, no UI):
        // shared by the app and the downloader XPC service (errors, progress, tool manifest, the XPC payloads),
        .library(name: "DownloadCore", targets: ["DownloadCore"]),
        // the XPC service only (process runner, tool store, yt-dlp client),
        .library(name: "DownloadService", targets: ["DownloadService"]),
        // the app only (links, yt-dlp info, metadata inference, file names, artwork).
        .library(name: "DownloadMetadata", targets: ["DownloadMetadata"]),
    ],
    dependencies: [
        // The only third-party dependency. Pinned exactly (not "from:") so every build path resolves the same
        // version, including Xcode builds of the generated project, which ignore this package's Package.resolved.
        // Update deliberately: bump here, run `swift package update`, run all tests, commit both files.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(name: "DownloadCore", swiftSettings: downloadSettings),
        .target(name: "DownloadService", dependencies: ["DownloadCore"], swiftSettings: downloadSettings),
        .target(name: "DownloadMetadata", swiftSettings: downloadSettings),
        .target(
            name: "PlayerCore",
            dependencies: ["DownloadCore", "DownloadMetadata", .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "DownloadCoreTests",
            dependencies: ["DownloadCore", "DownloadService", "DownloadMetadata"],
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
