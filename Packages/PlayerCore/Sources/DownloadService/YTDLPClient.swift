import DownloadCore
import Foundation
import os

/// How yt-dlp is run: arguments and environment (brief §5). Every flag was checked against the pinned version's
/// `--help` (docs/design/youtube-download.md §2.5).
public struct YTDLPInvocation: Sendable {
    public var ytdlp: URL
    public var runtime: URL
    public var runtimeName: String
    /// yt-dlp's cache (`--cache-dir`).
    public var cacheFolder: URL
    public var home: URL
    public var temporaryFolder: URL

    public init(ytdlp: URL, runtime: URL, runtimeName: String = PinnedRuntime.current.ytdlpName, cacheFolder: URL, home: URL, temporaryFolder: URL) {
        self.ytdlp = ytdlp; self.runtime = runtime; self.runtimeName = runtimeName
        self.cacheFolder = cacheFolder; self.home = home; self.temporaryFolder = temporaryFolder
    }

    /// The audio this app saves: YouTube's AAC stream, never transcoded.
    public static let formatSelector = "bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]"

    public var commonArguments: [String] {
        [
            "--ignore-config", "--no-plugin-dirs", "--color", "never",
            "--no-js-runtimes", "--js-runtimes", "\(runtimeName):\(runtime.path)",
            "--cache-dir", cacheFolder.path,
            "--socket-timeout", "30", "--retries", "10", "--fragment-retries", "10", "--extractor-retries", "3",
            "--no-mtime",
        ]
    }

    public func infoArguments(url: String, playlist: Bool) -> [String] {
        commonArguments + ["-J", playlist ? "--flat-playlist" : "--no-playlist", "--", url]
    }

    public func downloadArguments(infoJSON: URL, staging: URL) -> [String] {
        commonArguments + [
            "--load-info-json", infoJSON.path,
            "-f", Self.formatSelector, "--fixup", "never", "--no-playlist",
            "-o", staging.appending(path: "%(id)s.%(ext)s").path,
            "--newline", "--progress-template", ProgressParser.template,
            // At most two progress lines a second: each one is an XPC message and a UI update.
            "--progress-delta", "0.5",
        ]
    }

    /// A minimal, predictable environment: English messages keep error classification stable.
    public var environment: [String: String] {
        [
            "PATH": "/usr/bin:/bin",
            "HOME": home.path,
            "TMPDIR": temporaryFolder.path,
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "PYTHONIOENCODING": "utf-8",
            "PYTHONDONTWRITEBYTECODE": "1",
            "NO_COLOR": "1",
        ]
    }

    /// Arguments for the details text, with local paths shortened to their last component.
    public static func sanitized(_ arguments: [String]) -> [String] {
        arguments.map { argument in
            if argument.hasPrefix("/") { return "…/" + (argument.split(separator: "/").last.map(String.init) ?? "") }
            if let colon = argument.firstIndex(of: ":"), argument[argument.index(after: colon)...].hasPrefix("/") {
                return argument[...colon] + "…/" + (argument.split(separator: "/").last.map(String.init) ?? "")
            }
            return argument
        }
    }
}

/// Runs yt-dlp for the downloader service and turns failures into ``DownloadError``s.
public struct YTDLPClient: Sendable {
    public let invocation: YTDLPInvocation
    public let downloaderVersion: String?
    public let runtimeVersion: String?

    public static let infoTimeout: Duration = .seconds(60)
    public static let playlistInfoTimeout: Duration = .seconds(120)
    public static let stallTimeout: Duration = .seconds(60)

    public init(invocation: YTDLPInvocation, downloaderVersion: String?, runtimeVersion: String?) {
        self.invocation = invocation
        self.downloaderVersion = downloaderVersion
        self.runtimeVersion = runtimeVersion
    }

    /// `yt-dlp -J` output for a video (or a flat playlist).
    public func fetchInfo(url: String, playlist: Bool) async throws(DownloadError) -> Data {
        let arguments = invocation.infoArguments(url: url, playlist: playlist)
        let result = try await run(arguments, url: url, timeout: playlist ? Self.playlistInfoTimeout : Self.infoTimeout, stdoutLimit: 64 << 20)
        guard !result.stdoutTruncated, (try? JSONSerialization.jsonObject(with: result.stdout)) != nil else {
            throw DownloadError(.unknown, title: String(localized: "The Video Info Couldn’t Be Read"), details: details(arguments, url: url, result: result))
        }
        return result.stdout
    }

    /// Downloads the AAC stream described by `infoJSON` into `staging` and returns the file.
    public func download(infoJSON: Data, staging: URL, url: String?, onProgress: @escaping @Sendable (DownloadProgress) -> Void) async throws(DownloadError) -> URL {
        let infoFile = staging.appending(path: "info.json")
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try infoJSON.write(to: infoFile)
        } catch {
            throw DownloadError(diskFull(error) ? .diskFull : .unknown, details: DownloadError.Details(url: url, note: error.localizedDescription))
        }
        let arguments = invocation.downloadArguments(infoJSON: infoFile, staging: staging)
        let result = try await run(arguments, url: url, stallTimeout: Self.stallTimeout) { stream, line in
            if stream == .stdout, let progress = ProgressParser.parse(line) { onProgress(progress) }
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let audio = files.filter { ["m4a", "mp4", "aac"].contains($0.pathExtension.lowercased()) }
        guard let file = audio.first else {
            throw DownloadError(.processingFailed, detail: String(localized: "The downloaded file is missing."), details: details(arguments, url: url, result: result))
        }
        return file
    }

    private func run(
        _ arguments: [String], url: String?, timeout: Duration? = nil, stallTimeout: Duration? = nil, stdoutLimit: Int = 0,
        onLine: (@Sendable (ProcessRunner.Stream, String) -> Void)? = nil
    ) async throws(DownloadError) -> ProcessRunner.Result {
        let configuration = ProcessRunner.Configuration(
            executable: invocation.ytdlp, arguments: arguments, environment: invocation.environment,
            currentDirectory: invocation.temporaryFolder, timeout: timeout, stallTimeout: stallTimeout, stdoutLimit: stdoutLimit
        )
        let kind = arguments.contains("-J") ? "info" : "download"
        let video = Self.videoID(in: url ?? arguments.last ?? "")
        downloadLog.notice("yt-dlp \(kind, privacy: .public) started (video \(video, privacy: .public), yt-dlp \(downloaderVersion ?? "?", privacy: .public))")
        let result: ProcessRunner.Result
        do {
            result = try await ProcessRunner.run(configuration, onLine: onLine)
        } catch {
            downloadLog.error("yt-dlp couldn't be started: \(error.message, privacy: .public) (\(error.code, privacy: .public))")
            throw DownloadError(.toolDamaged, details: DownloadError.Details(
                url: url, downloaderVersion: downloaderVersion, runtimeVersion: runtimeVersion,
                arguments: YTDLPInvocation.sanitized(arguments), note: "Launch failed: \(error.message) (\(error.code))"
            ))
        }
        downloadLog.notice("yt-dlp \(kind, privacy: .public) ended: \(String(describing: result.ending), privacy: .public) after \(result.duration.timeInterval, format: .fixed(precision: 1), privacy: .public) s")
        let failure = classify(result, arguments: arguments, url: url)
        if let failure, !failure.isCancellation {
            downloadLog.error("yt-dlp \(kind, privacy: .public) failed: \(failure.kind.rawValue, privacy: .public), exit \(result.exitStatus.map(String.init) ?? "-", privacy: .public), \(YTDLPErrorClassifier.headline(result.stderrText) ?? "no message", privacy: .public)")
        }
        if let failure { throw failure }
        return result
    }

    /// The error for a run that didn't succeed, or `nil` for a successful one.
    private func classify(_ result: ProcessRunner.Result, arguments: [String], url: String?) -> DownloadError? {
        switch result.ending {
        case .exited(0): return nil
        case .cancelled: return DownloadError.cancelled
        case .stalled: return DownloadError(.stalled, details: details(arguments, url: url, result: result))
        case .timedOut:
            // A timed-out info fetch is almost always the network (or YouTube not answering).
            return DownloadError(.network, detail: String(localized: "YouTube didn’t answer within a minute."), details: details(arguments, url: url, result: result))
        case .signaled(let signal) where signal == SIGKILL && result.duration < Self.quickKill:
            // Killed right away and not by us: a damaged binary, or one the system refused to run (code signing).
            return DownloadError(.toolDamaged, details: details(arguments, url: url, result: result))
        case .signaled(let signal) where signal == SIGKILL || signal == SIGTERM:
            return DownloadError(.serviceInterrupted, details: details(arguments, url: url, result: result))
        case .signaled, .exited:
            return YTDLPErrorClassifier.error(stderr: result.stderrText, exitStatus: result.exitStatus, details: details(arguments, url: url, result: result))
        }
    }

    /// A SIGKILL this soon after launch (that we didn't send) means the binary itself is the problem.
    static let quickKill: Duration = .seconds(5)

    /// The 11-character video id in a link (for logs; links themselves stay private).
    static func videoID(in text: String) -> String {
        guard let range = text.range(of: #"(?<=[=/])[A-Za-z0-9_-]{11}(?![A-Za-z0-9_-])"#, options: .regularExpression) else { return "-" }
        return String(text[range])
    }

    private func details(_ arguments: [String], url: String?, result: ProcessRunner.Result) -> DownloadError.Details {
        var note: String?
        if case .signaled(let signal) = result.ending { note = "Ended by signal \(signal)" }
        return DownloadError.Details(
            url: url, downloaderVersion: downloaderVersion, runtimeVersion: runtimeVersion,
            arguments: YTDLPInvocation.sanitized(arguments), exitStatus: result.exitStatus,
            stderrTail: result.stderrTail.suffix(60).joined(separator: "\n"), note: note
        )
    }

    private func diskFull(_ error: any Error) -> Bool {
        let nsError = error as NSError
        return (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOSPC))
    }
}

