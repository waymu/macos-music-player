import Foundation
import Testing
@testable import DownloadCore
@testable import DownloadService
@testable import DownloadMetadata

@Suite("YTDLPErrorClassifier")
struct YTDLPErrorClassifierTests {
    /// Every sample is named `<expected kind>--<description>.txt`.
    @Test func classifiesEverySample() throws {
        let samples = try DownloadFixtures.stderrSamples()
        #expect(samples.count >= 25)
        for sample in samples {
            let expected = try #require(DownloadError.Kind(rawValue: String(sample.name.split(separator: "-", maxSplits: 1)[0])), "\(sample.name)")
            #expect(YTDLPErrorClassifier.classify(stderr: sample.text, exitStatus: 1) == expected, "\(sample.name)")
        }
    }

    @Test func everyYTDLPCaseHasASample() throws {
        let covered = Set(try DownloadFixtures.stderrSamples().compactMap { DownloadError.Kind(rawValue: String($0.name.split(separator: "-")[0])) })
        // Cases decided by the app (not by yt-dlp's output) don't need samples.
        let appDecided: Set<DownloadError.Kind> = [
            .invalidLink, .stalled, .folderUnavailable, .toolDamaged, .processingFailed, .serviceInterrupted, .setupFailed, .cancelled,
        ]
        #expect(Set(DownloadError.Kind.allCases).subtracting(appDecided).subtracting(covered).isEmpty)
    }

    @Test func headlineIsYTDLPsSentenceCleaned() {
        let stderr = "[youtube] x: Downloading webpage\nERROR: [youtube] dQw4w9WgXcQ: something odd happened; please report this issue on  https://github.com/yt-dlp/yt-dlp/issues?q= , filling out"
        #expect(YTDLPErrorClassifier.headline(stderr) == "Something odd happened")
        let error = YTDLPErrorClassifier.error(stderr: "ERROR: [youtube] dQw4w9WgXcQ: Weird new failure", exitStatus: 1, details: .init())
        #expect(error.kind == .unknown)
        #expect(error.title == "Weird new failure")
        #expect(!error.title.contains("ERROR"))
    }

    @Test func warningsAloneDontDecide() {
        let stderr = "WARNING: [youtube] Falling back\nERROR: [youtube] abc: Video unavailable. This video is private"
        #expect(YTDLPErrorClassifier.classify(stderr: stderr, exitStatus: 1) == .privateVideo)
        #expect(YTDLPErrorClassifier.classify(stderr: "", exitStatus: 1) == .unknown)
        #expect(YTDLPErrorClassifier.classify(stderr: "garbage \u{FFFD}\u{FFFD}", exitStatus: 2) == .unknown)
    }

    @Test func everyErrorHasTitleMessageAndCopyableDetails() {
        for kind in DownloadError.Kind.allCases where kind != .cancelled {
            let error = DownloadError(kind, details: .init(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", downloaderVersion: "2026.12.22",
                                                          arguments: ["-J"], exitStatus: 1, stderrTail: "ERROR: x"))
            #expect(!error.title.isEmpty && !error.message.isEmpty, "\(kind)")
            #expect(!error.title.hasPrefix("ERROR"), "\(kind)")
            #expect(error.details.text.contains("2026.12.22") && error.details.text.contains("ERROR: x"))
        }
        #expect(DownloadError.cancelled.isCancellation)
        #expect(DownloadError(.downloaderOutdated).recoveries == [.updateDownloader])
        #expect(DownloadError(.folderUnavailable).recoveries == [.chooseFolder])
    }

    @Test func roundTripsThroughJSON() throws {
        let error = DownloadError(.botCheck, detail: "x", details: .init(url: "u", stderrTail: "tail"))
        let decoded = try JSONDecoder().decode(DownloadError.self, from: JSONEncoder().encode(error))
        #expect(decoded == error)
    }
}

@Suite("ProgressParser")
struct ProgressParserTests {
    @Test func exactTotal() throws {
        let progress = try #require(ProgressParser.parse("[smp] 1048576 3774873 NA 524288.5 5"))
        #expect(progress.downloadedBytes == 1_048_576)
        #expect(progress.totalBytes == 3_774_873)
        #expect(!progress.isEstimate)
        #expect(progress.speed == 524_288.5)
        #expect(progress.eta == 5)
        #expect(abs((progress.fraction ?? 0) - 0.2778) < 0.001)
    }

    @Test func estimateOnly() throws {
        let progress = try #require(ProgressParser.parse("[smp] 1024 NA 4096.0 NA NA"))
        #expect(progress.totalBytes == 4096 && progress.isEstimate)
        #expect(progress.speed == nil && progress.eta == nil)
    }

    @Test func unknownSize() throws {
        let progress = try #require(ProgressParser.parse("[smp] 2048 NA NA 100 NA"))
        #expect(progress.totalBytes == nil && progress.fraction == nil)
    }

    @Test(arguments: [
        "", "[download] 10.0% of 3.60MiB", "[smp]", "[smp] NA NA NA NA NA", "[smp] abc 1 2 3 4", "[smp] 1 2 3",
        "[smp] -5 10 NA NA NA", "random garbage \u{FFFD}",
    ])
    func rejectsGarbage(line: String) {
        #expect(ProgressParser.parse(line) == nil)
    }

    @Test func clampsFraction() throws {
        let over = try #require(ProgressParser.parse("[smp] 5000 4000 NA NA NA"))
        #expect(over.fraction == 1)
        let inf = try #require(ProgressParser.parse("[smp] 10 100 NA inf 1e99"))
        #expect(inf.speed == nil && inf.eta == nil)
    }

    @Test func templateMatchesThePinnedFormat() {
        #expect(ProgressParser.template.hasPrefix("download:[smp] "))
        #expect(ProgressParser.template.contains("%(progress.total_bytes_estimate)s"))
    }
}

@Suite("FilenameSanitizer")
struct FilenameSanitizerTests {
    @Test(arguments: [
        ("Rick Astley", "Never Gonna Give You Up", "Rick Astley - Never Gonna Give You Up"),
        (nil, "Me at the zoo", "Me at the zoo"),
        ("AC/DC", "Back In Black", "AC-DC - Back In Black"),
        ("Artist", "Time: 10:00", "Artist - Time- 10-00"),
        ("  .Hidden", "Title...", "Hidden - Title"),
        ("A\u{0}B\u{7}", "T\nitle", "AB - T itle"),
        (nil, nil, "Untitled"),
        ("", "   ", "Untitled"),
        ("Cafe\u{301}", "Ébène", "Café - Ébène"),
    ])
    func sanitizes(artist: String?, title: String?, expected: String) {
        #expect(FilenameSanitizer.baseName(artist: artist, title: title) == expected)
    }

    @Test func truncatesToTwoHundredUTF8Bytes() {
        let name = FilenameSanitizer.baseName(artist: nil, title: String(repeating: "日本語", count: 40)) // 360 bytes
        #expect(name.utf8.count <= 200)
        #expect(name.utf8.count > 190)
        #expect(name.hasPrefix("日本語"))
        let emoji = FilenameSanitizer.baseName(artist: nil, title: String(repeating: "👨‍👩‍👧", count: 20))
        #expect(emoji.utf8.count <= 200)
        #expect(emoji.unicodeScalars.last != "\u{200D}") // never cut inside a character
    }

    @Test func collisionsGetANumberAndNeverOverwrite() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smp-sanitizer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = FilenameSanitizer.uniqueURL(in: folder, baseName: "Song")
        #expect(first.lastPathComponent == "Song.m4a")
        try Data().write(to: first)
        let second = FilenameSanitizer.uniqueURL(in: folder, baseName: "Song")
        #expect(second.lastPathComponent == "Song (2).m4a")
        try Data().write(to: second)
        #expect(FilenameSanitizer.uniqueURL(in: folder, baseName: "Song").lastPathComponent == "Song (3).m4a")
    }
}
