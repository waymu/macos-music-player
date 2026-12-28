import Foundation

/// Locates the generated fixture folder (see `scripts/make-fixtures.sh`).
///
/// Override the location with the `SMP_FIXTURES` environment variable.
/// Tests depending on fixtures should use `.enabled(if: Fixtures.isAvailable)`.
enum Fixtures {
    static let root = URL(
        fileURLWithPath: ProcessInfo.processInfo.environment["SMP_FIXTURES"] ?? "/private/tmp/SimpleMusicPlayerFixtures",
        isDirectory: true
    )

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: root.appending(path: "Formats").path)
    }

    static func url(_ relativePath: String) -> URL {
        root.appending(path: relativePath)
    }

    /// One real file of each format the engine tests play.
    static let mp3 = url("Formats/tone.mp3")
    static let m4a = url("Formats/tone.m4a")
    static let flac = url("Formats/tone.flac")
    static let wav = url("Formats/tone.wav")
}
