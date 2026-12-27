import Foundation

/// Locates the generated fixture library (see `scripts/make-fixtures.sh`).
///
/// Override the location with the `SMP_FIXTURES` environment variable.
/// Tests depending on fixtures should use `.enabled(if: Fixtures.isAvailable)`.
enum Fixtures {
    static let root = URL(
        fileURLWithPath: ProcessInfo.processInfo.environment["SMP_FIXTURES"] ?? "/private/tmp/SimpleMusicPlayerFixtures",
        isDirectory: true
    )

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: root.appending(path: "Aurora Fields").path)
    }

    static func url(_ relativePath: String) -> URL {
        root.appending(path: relativePath)
    }

    // Well-known files
    static let mp3WithSyncedLyrics = url("Aurora Fields/Northern Lights (2019)/01 Morning Light.mp3")
    static let m4aWithPlainLyrics = url("Glass Harbor/Tidal/02 Paper Boats.m4a")
    static let flacMultiGenre = url("Mira Solano/Desert Bloom/Disc 2/02 Cactus Flower.flac")
    static let untaggedWav = url("Unsorted/voice memo 2024-03-02.wav")
    static let untaggedMp3 = url("Unsorted/untitled jam.mp3")
    static let nonAudio = url("Unsorted/notes.txt")
    /// Number of audio files in the fixture library.
    static let audioFileCount = 25

    /// Paths (relative to ``root``) of the library's files: not those in hidden folders like ".rowstates", which the
    /// scanner skips and the UI tests copy for themselves.
    static func libraryPaths() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: root.path)
            .filter { !$0.split(separator: "/").contains { $0.hasPrefix(".") } }
    }
}
