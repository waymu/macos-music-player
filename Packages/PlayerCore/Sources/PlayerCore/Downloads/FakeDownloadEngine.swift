import AVFoundation
import DownloadCore
import DownloadMetadata
import Foundation

// Test-only (unit tests, UI tests with -SMPFakeDownloader): not part of Release builds.
#if DEBUG

/// A deterministic, offline ``DownloadEngine`` for tests and UI tests (`-SMPFakeDownloader <scenario>`).
///
/// It returns canned info (built like yt-dlp's `-J` output) and "downloads" a few seconds of real AAC audio
/// generated with AVFoundation, so the remux → tag → save pipeline runs for real.
public final class FakeDownloadEngine: DownloadEngine, @unchecked Sendable {
    // Safe: mutable state (`installed`, `checks`) is only touched under `lock`.
    public enum Scenario: String, Sendable, CaseIterable {
        /// Already set up; every link succeeds.
        case success
        /// Not set up yet: the sheet shows Set Up first.
        case setup
        /// Info fetching fails as a private video.
        case privateVideo = "private"
        /// The download fails with YouTube's bot check.
        case botCheck = "bot"
        /// Downloads progress slowly (about 10 s), for cancel tests.
        case slow
        /// The first download fails as "needs an update"; after Update Downloader it succeeds.
        case outdated
    }

    public let scenario: Scenario
    /// Seconds of audio in a "downloaded" song.
    public let duration: Double
    private let lock = NSLock()
    private var installed: Bool
    private var updated = false
    /// `.outdated`: YouTube "changed" after the app's own update check, so only an update after a failed download
    /// helps (the Update Downloader recovery), not the routine check on first use.
    private var failedOutdated = false

    public init(scenario: Scenario, duration: Double = 3) {
        self.scenario = scenario
        self.duration = duration
        installed = scenario != .setup
    }

    public func status() async -> ToolStatus {
        let installed = lock.withLock { self.installed }
        guard installed else { return .notInstalled }
        return ToolStatus(downloaderVersion: lock.withLock { updated } ? "2026.12.24" : "2026.12.22", runtimeName: "QuickJS-NG",
                          runtimeVersion: "0.19.0", sizeBytes: 39_300_000)
    }

    public func install(channel: UpdateChannel, version: String?, force: Bool, progress: @escaping @Sendable (InstallProgress) -> Void) async throws(DownloadError) -> ToolStatus {
        for step in 1...10 {
            try await pause(0.08)
            progress(InstallProgress(completedBytes: Int64(step) * 3_930_000, totalBytes: 39_300_000))
        }
        lock.withLock { installed = true }
        return await status()
    }

    public func checkForUpdate(channel: UpdateChannel, install: Bool) async throws(DownloadError) -> UpdateCheck {
        if install { lock.withLock { if scenario != .outdated || failedOutdated { updated = true } } }
        return UpdateCheck(latestVersion: "2026.12.24", installedVersion: install ? "2026.12.24" : "2026.12.22", didInstall: install)
    }

    public func removeTools() async throws(DownloadError) -> ToolStatus {
        lock.withLock { installed = false }
        return .notInstalled
    }

    public func fetchInfo(jobID: String, url: String, playlist: Bool) async throws(DownloadError) -> Data {
        try await pause(0.3)
        if scenario == .privateVideo {
            throw YTDLPErrorClassifier.error(
                stderr: "ERROR: [youtube] \(Self.videoID(url)): Private video. Sign in if you've been granted access to this video",
                exitStatus: 1, details: .init(url: url, downloaderVersion: "2026.12.22", exitStatus: 1,
                                              stderrTail: "ERROR: [youtube] \(Self.videoID(url)): Private video. Sign in if you've been granted access to this video"))
        }
        let info: [String: Any] = playlist ? Self.playlistInfo(url) : Self.videoInfo(id: Self.videoID(url), duration: duration)
        return (try? JSONSerialization.data(withJSONObject: info)) ?? Data()
    }

    public func download(jobID: String, infoJSON: Data, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws(DownloadError) -> FileHandle {
        let total: Int64 = 3_600_000
        let steps = scenario == .slow ? 100 : 5
        for step in 1...steps {
            try await pause(scenario == .slow ? 0.1 : 0.05)
            progress(DownloadProgress(downloadedBytes: total * Int64(step) / Int64(steps), totalBytes: total, speed: 1_000_000, eta: steps - step))
        }
        if scenario == .botCheck {
            let line = "ERROR: [youtube] dQw4w9WgXcQ: Sign in to confirm you’re not a bot. Use --cookies-from-browser or --cookies for the authentication."
            throw YTDLPErrorClassifier.error(stderr: line, exitStatus: 1, details: .init(downloaderVersion: "2026.12.22", exitStatus: 1, stderrTail: line))
        }
        if scenario == .outdated, !lock.withLock({ updated }) {
            lock.withLock { failedOutdated = true }
            let line = "ERROR: [youtube] dQw4w9WgXcQ: Signature solving failed: Some formats may be missing. Please report this issue on  https://github.com/yt-dlp/yt-dlp/issues?q="
            throw YTDLPErrorClassifier.error(stderr: line, exitStatus: 1, details: .init(downloaderVersion: "2026.12.22", exitStatus: 1, stderrTail: line))
        }
        do {
            let file = FileManager.default.temporaryDirectory.appending(path: "smp-fake-\(UUID().uuidString).m4a")
            try Self.writeTone(to: file, seconds: duration)
            let handle = try FileHandle(forReadingFrom: file)
            try? FileManager.default.removeItem(at: file) // the open handle keeps the data
            return handle
        } catch {
            throw DownloadError(.processingFailed, details: .init(note: "Fake audio: \(error)"))
        }
    }

    private func pause(_ seconds: Double) async throws(DownloadError) {
        do { try await Task.sleep(for: .seconds(seconds)) } catch { throw .cancelled }
    }

    // MARK: Canned data

    static func videoID(_ url: String) -> String {
        YouTubeLink(url)?.videoID ?? "dQw4w9WgXcQ"
    }

    static func videoInfo(id: String, duration: Double) -> [String: Any] {
        [
            "_type": "video", "id": id, "title": "Test Artist - Test Song (Official Video)", "channel": "Test Artist",
            "uploader": "Test Artist", "duration": duration, "webpage_url": "https://www.youtube.com/watch?v=\(id)",
            "live_status": "not_live",
            "formats": [["format_id": "140", "ext": "m4a", "acodec": "mp4a.40.2", "vcodec": "none", "abr": 129.5, "filesize": 3_600_000]],
            "thumbnails": [] as [Any],
        ]
    }

    static func playlistInfo(_ url: String) -> [String: Any] {
        let ids = ["aaaaaaaaaa1", "aaaaaaaaaa2", "aaaaaaaaaa3"]
        return [
            "_type": "playlist", "id": "OLAK5uy_fakeAlbumForUITests0000000000000", "title": "Album - Test Album",
            "entries": ids.enumerated().map { index, id in
                ["_type": "url", "id": id, "title": "Song \(index + 1)", "duration": 3, "channel": "Test Artist - Topic",
                 "url": "https://music.youtube.com/watch?v=\(id)"] as [String: Any]
            },
            "thumbnails": [] as [Any],
        ]
    }

    /// Writes `seconds` of a quiet 440 Hz tone as AAC in an MP4 container.
    static func writeTone(to url: URL, seconds: Double) throws {
        let sampleRate = 44_100.0
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { throw CocoaError(.featureUnsupported) }
        let frames = AVAudioFrameCount(sampleRate * seconds)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let channels = buffer.floatChannelData else {
            throw CocoaError(.featureUnsupported)
        }
        buffer.frameLength = frames
        for frame in 0..<Int(frames) {
            let value = Float(sin(2 * Double.pi * 440 * Double(frame) / sampleRate) * 0.1)
            channels[0][frame] = value
            channels[1][frame] = value
        }
        try file.write(from: buffer)
    }
}
#endif
