import Darwin
import Foundation
import Synchronization
import Testing
@testable import DownloadCore
@testable import DownloadService
@testable import DownloadMetadata

@Suite("ProcessRunner")
struct ProcessRunnerTests {
    private func shell(_ script: String, timeout: Duration? = nil, stall: Duration? = nil, stdoutLimit: Int = 1 << 20) -> ProcessRunner.Configuration {
        ProcessRunner.Configuration(
            executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], environment: ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"],
            timeout: timeout, stallTimeout: stall, stdoutLimit: stdoutLimit
        )
    }

    @Test func collectsOutputAndExitStatus() async throws {
        let result = try await ProcessRunner.run(shell("echo out; echo err >&2; exit 3"))
        #expect(result.ending == .exited(3))
        #expect(String(decoding: result.stdout, as: UTF8.self) == "out\n")
        #expect(result.stderrTail == ["err"])
    }

    @Test func passesOnlyTheGivenEnvironment() async throws {
        let result = try await ProcessRunner.run(shell("echo \"$PATH|$HOME|$LANG\""))
        #expect(String(decoding: result.stdout, as: UTF8.self) == "/usr/bin:/bin||en_US.UTF-8\n")
    }

    @Test func launchFailureIsReported() async {
        let configuration = ProcessRunner.Configuration(executable: URL(fileURLWithPath: "/nonexistent/yt-dlp"), arguments: [], environment: [:])
        await #expect(throws: ProcessRunner.LaunchError.self) { try await ProcessRunner.run(configuration) }
    }

    @Test func linesAreDeliveredAsTheyArrive() async throws {
        let lines = LineCollector()
        _ = try await ProcessRunner.run(shell("printf 'a\\nb\\r\\nc'; printf 'x\\n' >&2")) { stream, line in lines.add(stream, line) }
        #expect(lines.stdout == ["a", "b", "c"])
        #expect(lines.stderr == ["x"])
    }

    @Test func hugeStderrIsBoundedAndDoesntDeadlock() async throws {
        // 200k lines on stderr and 5 MB on stdout at the same time: both pipes must be drained concurrently.
        let script = "i=0; head -c 5000000 /dev/zero | tr '\\0' 'a'; while [ $i -lt 200000 ]; do echo \"line $i\"; i=$((i+1)); done >&2; exit 1"
        let result = try await ProcessRunner.run(shell(script, timeout: .seconds(120), stdoutLimit: 1 << 20))
        #expect(result.ending == .exited(1))
        #expect(result.stderrTail.count == 200)
        #expect(result.stderrTail.last == "line 199999")
        #expect(result.stdout.count == 1 << 20 && result.stdoutTruncated)
    }

    @Test func bigStdoutWithoutAListenerIsKeptWhole() async throws {
        // `-J` prints one long JSON line; nobody listens for lines, so it's just collected.
        let result = try await ProcessRunner.run(shell("head -c 3000000 /dev/zero | tr '\\0' 'x'", stdoutLimit: 4 << 20))
        #expect(result.stdout.count == 3_000_000 && !result.stdoutTruncated)
        #expect(result.duration > .zero)
    }

    @Test func nonUTF8OutputIsReplacedNotFatal() async throws {
        let result = try await ProcessRunner.run(shell("printf 'caf\\351 \\377\\376 ok\\n' >&2; exit 1"))
        #expect(result.stderrTail.count == 1)
        #expect(result.stderrTail[0].hasSuffix(" ok"))
        #expect(result.stderrTail[0].contains("\u{FFFD}"))
    }

    @Test func cancellationKillsTheWholeGroupWithoutOrphans() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "smp-pids-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        // A parent that ignores nothing and a child (like yt-dlp's JS runtime) in the same group.
        let task = Task {
            try await ProcessRunner.run(shell("sleep 300 & echo $! > '\(marker.path)'; echo $$ >> '\(marker.path)'; wait"))
        }
        let pids = try await waitForPIDs(marker, count: 2)
        task.cancel()
        let result = try await task.value
        #expect(result.ending == .cancelled)
        for pid in pids { #expect(await processIsGone(pid), "pid \(pid) survived") }
    }

    @Test func termIgnoredMeansKillAfterGrace() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "smp-pids-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        let started = ContinuousClock.now
        let task = Task {
            try await ProcessRunner.run(shell("trap '' TERM; echo $$ > '\(marker.path)'; while true; do sleep 1; done"))
        }
        let pids = try await waitForPIDs(marker, count: 1)
        task.cancel()
        let result = try await task.value
        #expect(result.ending == .cancelled)
        #expect(ContinuousClock.now - started >= .seconds(2.5))
        #expect(await processIsGone(pids[0]))
    }

    @Test func timeout() async throws {
        let result = try await ProcessRunner.run(shell("sleep 30", timeout: .seconds(1)))
        #expect(result.ending == .timedOut)
    }

    @Test func stallTimeoutResetsOnOutput() async throws {
        // Output every 0.3 s for 1.5 s, then silence: stalls after the output stops, not before.
        let started = ContinuousClock.now
        let result = try await ProcessRunner.run(shell("for i in 1 2 3 4 5; do echo $i; sleep 0.3; done; sleep 30", stall: .seconds(1)))
        #expect(result.ending == .stalled)
        #expect(ContinuousClock.now - started >= .seconds(2))
    }

    @Test func strayGroupMembersAreKilledWhenTheMainProcessExits() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "smp-pids-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        // The main process exits immediately, leaving a background child behind (with its output closed).
        let result = try await ProcessRunner.run(shell("sleep 300 > /dev/null 2>&1 & echo $! > '\(marker.path)'; exit 0"))
        #expect(result.ending == .exited(0))
        let pids = try await waitForPIDs(marker, count: 1)
        #expect(await processIsGone(pids[0]))
    }
}

/// Collects output lines from the runner's background threads.
final class LineCollector: Sendable {
    private let lines = Mutex<[(ProcessRunner.Stream, String)]>([])
    func add(_ stream: ProcessRunner.Stream, _ line: String) { lines.withLock { $0.append((stream, line)) } }
    var stdout: [String] { lines.withLock { $0.filter { $0.0 == .stdout }.map(\.1) } }
    var stderr: [String] { lines.withLock { $0.filter { $0.0 == .stderr }.map(\.1) } }
}

func waitForPIDs(_ file: URL, count: Int) async throws -> [pid_t] {
    for _ in 0..<100 {
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            let pids = text.split(whereSeparator: \.isNewline).compactMap { pid_t($0) }
            if pids.count >= count { return pids }
        }
        try await Task.sleep(for: .milliseconds(50))
    }
    throw CocoaError(.fileReadNoSuchFile)
}

/// Whether `pid` is gone (or a zombie about to be reaped by launchd), polling up to 3 s.
func processIsGone(_ pid: pid_t) async -> Bool {
    for _ in 0..<60 {
        if kill(pid, 0) == -1, errno == ESRCH { return true }
        var info = proc_bsdinfo()
        let size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        if size > 0, info.pbi_status == 5 { return true } // SZOMB
        try? await Task.sleep(for: .milliseconds(50))
    }
    return false
}
