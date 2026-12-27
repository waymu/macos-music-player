import Darwin
import DownloadCore
import DownloadMetadata
import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// Live run through the real downloader XPC service and the real network (brief §8 "live manual run"). Hosted in the
/// sandboxed app, so it exercises the real sandbox, the embedded service, setup, yt-dlp, remux and tagging.
///
/// Off by default and never in CI: `TEST_RUNNER_SMP_LIVE=1 xcodebuild … -only-testing:SimpleMusicPlayerTests/LiveDownloadTests`.
/// Results go to `$TMPDIR/SMPLive` in the app's container (listed in `live-report.txt` there). With `SMP_LIVE_QUICK=1`
/// (CI's informational job, `scripts/ci-test.sh live`) only setup and two songs run.
@MainActor
@Suite("Live downloads", .serialized, .enabled(if: ProcessInfo.processInfo.environment["SMP_LIVE"] == "1"))
struct LiveDownloadTests {
    let engine = XPCDownloadEngine()
    nonisolated static let isQuick = ProcessInfo.processInfo.environment["SMP_LIVE_QUICK"] == "1"
    nonisolated static let quickLinks: Set<String> = ["https://www.youtube.com/watch?v=dQw4w9WgXcQ", "https://www.youtube.com/watch?v=jNQXAC9IVRw"]
    static let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "SMPLive", directoryHint: .isDirectory)
    static let staging = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "SMPLiveStaging", directoryHint: .isDirectory)

    private var pipeline: DownloadPipeline {
        DownloadPipeline(engine: engine, stagingRoot: Self.staging, fetchArtwork: DownloadsModel.fetchArtwork)
    }

    private func report(_ line: String) {
        let file = Self.folder.appending(path: "live-report.txt")
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let text = "\(Date.now.formatted(.iso8601)) \(line)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: file)
        }
    }

    @Test func a_setUpOrUseInstalledComponents() async throws {
        var status = await engine.status()
        if !status.isInstalled {
            let started = ContinuousClock.now
            status = try await engine.install(channel: .nightly, version: nil, force: false) { _ in }
            report("setup: installed in \(ContinuousClock.now - started): yt-dlp \(status.downloaderVersion ?? "?"), \(status.runtimeName) \(status.runtimeVersion ?? "?"), \(status.sizeBytes) bytes")
        }
        #expect(status.isInstalled)
        report("status: yt-dlp \(status.downloaderVersion ?? "?"), \(status.runtimeName) \(status.runtimeVersion ?? "?"), \(status.sizeBytes) bytes")
    }

    /// The brief's live list (§8): a YT Music song, an official video, a topic upload, a youtu.be link with si=, and
    /// "Me at the zoo" as the non-music case. (The album playlist runs in its own test.)
    @Test(arguments: [
        "https://music.youtube.com/watch?v=raBobo3GZYA&si=live",
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/watch?v=lYBUbBu4W08",
        "https://youtu.be/hTWKbfoikeg?si=liveTest123",
        "https://www.youtube.com/watch?v=jNQXAC9IVRw",
    ])
    func b_downloadsATaggedSong(link: String) async throws {
        if Self.isQuick, !Self.quickLinks.contains(link) { return }
        let parsed = try #require(YouTubeLink(link))
        let url = try #require(parsed.videoURL?.absoluteString)
        let started = ContinuousClock.now
        let infoJSON = try await engine.fetchInfo(jobID: UUID().uuidString, url: url, playlist: false)
        let info = try VideoInfo.decode(infoJSON)
        let tags = MetadataInference.infer(from: info, music: parsed.isMusic)
        let infoTime = ContinuousClock.now - started
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let request = DownloadRequest(url: url, isMusicLink: parsed.isMusic, infoJSON: infoJSON, infoFetchedAt: .now,
                                      tags: DownloadTags(tags), fetchesArtwork: true, destination: .url(Self.folder))
        let saved = try await pipeline.run(request) { _ in }
        let metadata = try await MetadataReader().read(saved)
        report("ok \(link) → \(saved.lastPathComponent) | title=\(metadata.title ?? "-") artist=\(metadata.artist ?? "-") album=\(metadata.album ?? "-") year=\(metadata.year.map(String.init) ?? "-") art=\(metadata.hasArtwork) dur=\(Int(metadata.duration))s info=\(infoTime) total=\(ContinuousClock.now - started)")
        #expect(metadata.title == tags.title)
        #expect(metadata.comment == YouTubeLink.sourceURL(videoID: parsed.videoID ?? "", music: parsed.isMusic))
        #expect(abs(metadata.duration - (info.duration ?? 0)) <= 1)
        #expect(metadata.hasArtwork)
        // Get Info edits round-trip on the saved file.
        try await TagWriter().write(TagEdit(album: "Live Edit Check"), to: saved)
        #expect(try await MetadataReader().read(saved).album == "Live Edit Check")
        try await TagWriter().write(TagEdit(album: .some(tags.album)), to: saved)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: Self.staging.path)) ?? []).isEmpty)
        try await Task.sleep(for: .seconds(5)) // polite pacing on a shared IP
    }

    @Test(.enabled(if: !LiveDownloadTests.isQuick)) func c_albumPlaylist() async throws {
        let link = try #require(YouTubeLink("https://music.youtube.com/browse/MPREb_dcYZhAh5urI"))
        let data = try await engine.fetchInfo(jobID: UUID().uuidString, url: try #require(link.playlistURL?.absoluteString), playlist: true)
        let summary = PlaylistSummary(try VideoInfo.decode(data))
        #expect(summary.isAlbum && summary.items.count >= 3)
        report("album: \(summary.album ?? "-") by \(summary.albumArtist ?? "-"), \(summary.items.count) items")
        for item in summary.items.prefix(3) {
            let request = DownloadRequest(
                url: YouTubeLink.sourceURL(videoID: item.id, music: true), isMusicLink: true,
                tags: DownloadTags(album: summary.album, albumArtist: summary.albumArtist, trackNumber: item.position),
                infersItemTags: true, fetchesArtwork: true, destination: .url(Self.folder)
            )
            let saved = try await pipeline.run(request) { _ in }
            let metadata = try await MetadataReader().read(saved)
            report("album item \(item.position) → \(saved.lastPathComponent) | title=\(metadata.title ?? "-") track=\(metadata.trackNumber ?? 0) album=\(metadata.album ?? "-")")
            #expect(metadata.trackNumber == item.position)
            #expect(metadata.album == summary.album)
            try await Task.sleep(for: .seconds(5))
        }
    }

    @Test(.enabled(if: !LiveDownloadTests.isQuick)) func d_errorCases() async throws {
        // Removed / nonexistent video.
        do {
            _ = try await engine.fetchInfo(jobID: UUID().uuidString, url: "https://www.youtube.com/watch?v=aaaaaaaaaaa", playlist: false)
            Issue.record("expected unavailable")
        } catch {
            report("error removed: \(error.kind.rawValue) — \(error.title)")
            #expect(error.kind == .unavailable)
        }
        // Invalid link (client-side).
        #expect(YouTubeLink("https://www.youtube.com/@somechannel") == nil)
        // Destination folder deleted before saving.
        let gone = Self.folder.appending(path: "deleted-\(UUID().uuidString)")
        let request = DownloadRequest(url: "https://www.youtube.com/watch?v=jNQXAC9IVRw", isMusicLink: false,
                                      tags: DownloadTags(title: "Zoo"), destination: .url(gone))
        do {
            _ = try await pipeline.run(request) { _ in }
            Issue.record("expected folderUnavailable")
        } catch {
            report("error folder deleted: \(error.kind.rawValue) — \(error.title)")
            #expect(error.kind == .folderUnavailable)
        }
    }

    @Test(.enabled(if: !LiveDownloadTests.isQuick)) func e_cancelMidDownload() async throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let request = DownloadRequest(url: "https://www.youtube.com/watch?v=fJ9rUzIMcZQ", isMusicLink: false,
                                      tags: DownloadTags(title: "Cancel Me"), destination: .url(Self.folder))
        let pipeline = self.pipeline
        let downloading = Flag()
        let task = Task { try await pipeline.run(request) { phase in if case .downloading(.some) = phase { downloading.set() } } }
        for _ in 0..<600 where !downloading.isSet { try await Task.sleep(for: .milliseconds(100)) }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("expected cancellation")
        } catch let error as DownloadError {
            report("cancel mid-download: \(error.kind.rawValue) (was downloading: \(downloading.isSet))")
            #expect(error.isCancellation)
        }
        #expect(!FileManager.default.fileExists(atPath: Self.folder.appending(path: "Cancel Me.m4a").path))
    }

    /// Install an old yt-dlp (before --js-runtimes existed): downloads fail as "needs an update"; updating fixes it.
    @Test(.enabled(if: !LiveDownloadTests.isQuick)) func f_outdatedDownloaderThenUpdate() async throws {
        let old = try await engine.install(channel: .stable, version: "2025.10.22", force: false) { _ in }
        report("forced old downloader: \(old.downloaderVersion ?? "?")")
        do {
            _ = try await engine.fetchInfo(jobID: UUID().uuidString, url: "https://www.youtube.com/watch?v=jNQXAC9IVRw", playlist: false)
            Issue.record("expected the old downloader to fail")
        } catch {
            report("old downloader error: \(error.kind.rawValue) — \(error.title) | \(error.details.stderrTail.suffix(200))")
            #expect(error.kind == .downloaderOutdated)
            #expect(error.recoveries == [.updateDownloader])
        }
        let check = try await engine.checkForUpdate(channel: .nightly, install: true)
        report("update: latest \(check.latestVersion), installed \(check.installedVersion ?? "?"), didInstall \(check.didInstall)")
        #expect(check.didInstall)
        let info = try await engine.fetchInfo(jobID: UUID().uuidString, url: "https://www.youtube.com/watch?v=jNQXAC9IVRw", playlist: false)
        #expect(try VideoInfo.decode(info).id == "jNQXAC9IVRw")
        report("after update: info OK")
    }
}

/// A thread-safe one-way flag.
nonisolated final class Flag: @unchecked Sendable {
    // Safe: `value` is only touched under `lock`.
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
