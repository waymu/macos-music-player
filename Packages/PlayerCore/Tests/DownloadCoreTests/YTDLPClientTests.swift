import Darwin
import Foundation
import Synchronization
import Testing
@testable import DownloadCore
@testable import DownloadService
@testable import DownloadMetadata

/// yt-dlp replaced by a script (injected by path) that replays recorded output, so the client's argument handling,
/// progress parsing, failure classification and cancellation are tested without network.
@Suite("YTDLPClient with a fake yt-dlp")
struct YTDLPClientTests {
    @Test func fetchInfoReturnsTheJSON() async throws {
        let fake = try FakeYTDLP(scenario: "info")
        defer { fake.remove() }
        let data = try await fake.client.fetchInfo(url: "https://www.youtube.com/watch?v=raBobo3GZYA", playlist: false)
        #expect(try VideoInfo.decode(data).track == "Whenever You Need Somebody")
        let arguments = try fake.recordedArguments()
        #expect(arguments.contains("-J") && arguments.contains("--no-playlist") && arguments.contains("--ignore-config"))
        #expect(arguments.contains("quickjs:\(fake.runtime.path)"))
        #expect(arguments.last == "https://www.youtube.com/watch?v=raBobo3GZYA")
        #expect(arguments[arguments.count - 2] == "--") // a link can never be taken for an option
    }

    @Test func downloadReportsProgressAndReturnsTheFile() async throws {
        let fake = try FakeYTDLP(scenario: "download")
        defer { fake.remove() }
        let progress = ProgressLog()
        let staging = fake.root.appending(path: "staging")
        let file = try await fake.client.download(infoJSON: Data(#"{"id":"raBobo3GZYA"}"#.utf8), staging: staging, url: nil) { progress.add($0) }
        #expect(file.lastPathComponent == "raBobo3GZYA.m4a")
        #expect(try Data(contentsOf: file) == Data("AUDIO".utf8))
        #expect(progress.values.map(\.downloadedBytes) == [1024, 2048, 4096])
        #expect(progress.values.last?.fraction == 1)
        let arguments = try fake.recordedArguments()
        #expect(arguments.contains("--load-info-json") && arguments.contains("--fixup") && arguments.contains(YTDLPInvocation.formatSelector))
        #expect(arguments.contains("--progress-delta")) // progress lines are rate-limited
    }

    @Test(arguments: [
        ("privateVideo--source-private.txt", DownloadError.Kind.privateVideo),
        ("botCheck--source-sign-in-not-a-bot.txt", .botCheck),
        ("unavailable--real-nonexistent-id.txt", .unavailable),
        ("network--real-dns-failure.txt", .network),
        ("downloaderOutdated--source-unable-to-extract.txt", .downloaderOutdated),
        ("noCompatibleFormat--real-no-flac.txt", .noCompatibleFormat),
        ("rateLimited--source-429.txt", .rateLimited),
        ("unsupportedLink--real-terms-page.txt", .unsupportedLink),
        ("diskFull--source-enospc.txt", .diskFull),
    ])
    func failuresAreClassified(sample: String, kind: DownloadError.Kind) async throws {
        let fake = try FakeYTDLP(scenario: "fail", stderrSample: sample)
        defer { fake.remove() }
        do {
            _ = try await fake.client.fetchInfo(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", playlist: false)
            Issue.record("expected a failure")
        } catch {
            #expect(error.kind == kind)
            #expect(error.details.exitStatus == 1)
            #expect(error.details.downloaderVersion == "2026.12.22.232701")
            #expect(!error.details.stderrTail.isEmpty)
            #expect(!error.details.arguments.contains { $0.hasPrefix(fake.root.path) }) // paths shortened
        }
    }

    @Test func cancelMidDownloadLeavesNoProcesses() async throws {
        let fake = try FakeYTDLP(scenario: "hang")
        defer { fake.remove() }
        let staging = fake.root.appending(path: "staging")
        let task = Task { try await fake.client.download(infoJSON: Data("{}".utf8), staging: staging, url: nil) { _ in } }
        let pids = try await waitForPIDs(fake.root.appending(path: "pids"), count: 2)
        task.cancel()
        await #expect(throws: DownloadError.cancelled) { try await task.value }
        for pid in pids { #expect(await processIsGone(pid), "pid \(pid) survived") }
    }

    @Test func aToolKilledAtLaunchIsDamagedNotInterrupted() async throws {
        let fake = try FakeYTDLP(scenario: "selfkill")
        defer { fake.remove() }
        do {
            _ = try await fake.client.fetchInfo(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", playlist: false)
            Issue.record("expected a failure")
        } catch {
            #expect(error.kind == .toolDamaged)
        }
    }

    @Test func videoIDsForLogs() {
        #expect(YTDLPClient.videoID(in: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") == "dQw4w9WgXcQ")
        #expect(YTDLPClient.videoID(in: "/tmp/staging/info.json") == "-")
    }

    @Test func stallIsReported() async throws {
        let fake = try FakeYTDLP(scenario: "stall")
        defer { fake.remove() }
        let client = YTDLPClient(invocation: fake.client.invocation, downloaderVersion: nil, runtimeVersion: nil)
        // The real stall timeout is 60 s; drive the runner directly with a short one.
        let configuration = ProcessRunner.Configuration(
            executable: client.invocation.ytdlp, arguments: ["download"], environment: client.invocation.environment, stallTimeout: .seconds(1)
        )
        let result = try await ProcessRunner.run(configuration)
        #expect(result.ending == .stalled)
    }

    @Test func missingToolIsToolDamaged() async {
        let invocation = YTDLPInvocation(
            ytdlp: URL(fileURLWithPath: "/nonexistent/yt-dlp_macos"), runtime: URL(fileURLWithPath: "/nonexistent/qjs"),
            cacheFolder: FileManager.default.temporaryDirectory, home: FileManager.default.temporaryDirectory,
            temporaryFolder: FileManager.default.temporaryDirectory
        )
        let client = YTDLPClient(invocation: invocation, downloaderVersion: nil, runtimeVersion: nil)
        do {
            _ = try await client.fetchInfo(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", playlist: false)
            Issue.record("expected a failure")
        } catch {
            #expect(error.kind == .toolDamaged)
        }
    }

    @Test func nonUTF8AndGarbageStdoutIsAnError() async throws {
        let fake = try FakeYTDLP(scenario: "garbage")
        defer { fake.remove() }
        await #expect(throws: DownloadError.self) {
            _ = try await fake.client.fetchInfo(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", playlist: false)
        }
    }

    @Test func sanitizedArgumentsHideLocalPaths() {
        let sanitized = YTDLPInvocation.sanitized(["--cache-dir", "/Users/me/Library/Caches/yt", "--js-runtimes", "quickjs:/Users/me/Tools/qjs", "-J"])
        #expect(sanitized == ["--cache-dir", "…/yt", "--js-runtimes", "quickjs:…/qjs", "-J"])
    }
}

final class ProgressLog: Sendable {
    private let log = Mutex<[DownloadProgress]>([])
    func add(_ progress: DownloadProgress) { log.withLock { $0.append(progress) } }
    var values: [DownloadProgress] { log.withLock { $0 } }
}

/// A temporary folder with a fake `yt-dlp_macos` and `qjs`.
struct FakeYTDLP {
    let root: URL
    let runtime: URL
    let client: YTDLPClient

    init(scenario: String, stderrSample: String? = nil) throws {
        root = FileManager.default.temporaryDirectory.appending(path: "smp-fake-ytdlp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let ytdlp = root.appending(path: "yt-dlp_macos")
        runtime = root.appending(path: "qjs")
        try Data(Self.script.utf8).write(to: ytdlp)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: runtime)
        for file in [ytdlp, runtime] { chmod(file.path, 0o755) }
        try Data(scenario.utf8).write(to: root.appending(path: "scenario"))
        try FileManager.default.copyItem(
            at: DownloadFixtures.root.appending(path: "info/ytmusic-topic-track.json"), to: root.appending(path: "info.json"))
        if let stderrSample {
            try FileManager.default.copyItem(at: DownloadFixtures.root.appending(path: "stderr/\(stderrSample)"), to: root.appending(path: "stderr.txt"))
        }
        let invocation = YTDLPInvocation(ytdlp: ytdlp, runtime: runtime, cacheFolder: root.appending(path: "cache"), home: root, temporaryFolder: root)
        client = YTDLPClient(invocation: invocation, downloaderVersion: "2026.12.22.232701", runtimeVersion: "0.19.0")
    }

    func recordedArguments() throws -> [String] {
        try String(contentsOf: root.appending(path: "args"), encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).map(String.init).dropLast()
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    /// Behaviour per scenario; records its arguments one per line.
    static let script = #"""
    #!/bin/bash
    DIR="$(cd "$(dirname "$0")" && pwd)"
    : > "$DIR/args"; for a in "$@"; do printf '%s\n' "$a" >> "$DIR/args"; done
    out=""; prev=""
    for a in "$@"; do [ "$prev" = "-o" ] && out="$a"; prev="$a"; done
    case "$(cat "$DIR/scenario")" in
      info) cat "$DIR/info.json" ;;
      download)
        echo "[info] raBobo3GZYA: Downloading 1 format(s): 140"
        for n in 1024 2048 4096; do echo "[smp] $n 4096 NA 1000.0 1"; done
        file="${out//%(id)s/raBobo3GZYA}"; file="${file//%(ext)s/m4a}"
        printf 'AUDIO' > "$file" ;;
      fail) cat "$DIR/stderr.txt" >&2; exit 1 ;;
      hang) sleep 300 & echo $! > "$DIR/pids"; echo $$ >> "$DIR/pids"; echo "[smp] 1 100 NA NA NA"; wait ;;
      stall) echo "[smp] 1 100 NA NA NA"; sleep 300 ;;
      garbage) printf '\377\376{not json' ;;
      selfkill) kill -9 $$ ;;
    esac
    """#
}
