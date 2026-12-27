import Darwin
import Foundation
import Synchronization

/// Runs a command-line tool in its own process group and collects its output (brief §5 ProcessRunner).
///
/// - The child gets exactly `environment`, `/dev/null` as stdin and no other inherited descriptors.
/// - stdout and stderr are drained concurrently on dedicated threads, so full pipes can't deadlock; stderr is kept
///   as a bounded tail.
/// - Cancelling the calling task, the timeout or a stall sends SIGTERM to the whole group, then SIGKILL after
///   ``killGrace``. When the main process exits, any stray member of its group is killed too, so nothing is orphaned.
public enum ProcessRunner {
    public static let killGrace: Duration = .seconds(3)

    public struct Configuration: Sendable {
        public var executable: URL
        public var arguments: [String]
        public var environment: [String: String]
        public var currentDirectory: URL?
        /// Ends the run when it takes longer than this in total.
        public var timeout: Duration?
        /// Ends the run when no output line arrives for this long.
        public var stallTimeout: Duration?
        /// Keep stdout (e.g. `-J` JSON) up to this many bytes; `0` = don't keep it.
        public var stdoutLimit: Int
        public var stderrLineLimit: Int

        public init(executable: URL, arguments: [String], environment: [String: String], currentDirectory: URL? = nil,
                    timeout: Duration? = nil, stallTimeout: Duration? = nil, stdoutLimit: Int = 0, stderrLineLimit: Int = 200) {
            self.executable = executable; self.arguments = arguments; self.environment = environment
            self.currentDirectory = currentDirectory; self.timeout = timeout; self.stallTimeout = stallTimeout
            self.stdoutLimit = stdoutLimit; self.stderrLineLimit = stderrLineLimit
        }
    }

    public enum Stream: Sendable { case stdout, stderr }

    public enum Ending: Sendable, Equatable {
        case exited(Int32)
        case signaled(Int32)
        case cancelled
        case timedOut
        case stalled
    }

    public struct Result: Sendable {
        public var ending: Ending
        public var stdout: Data
        /// The last lines of stderr.
        public var stderrTail: [String]
        /// Whether stdout exceeded ``Configuration/stdoutLimit`` (and was truncated).
        public var stdoutTruncated: Bool
        /// From spawn to the end of the run.
        public var duration: Duration

        public var succeeded: Bool { ending == .exited(0) }
        public var exitStatus: Int32? {
            if case let .exited(code) = ending { return code }
            return nil
        }
        public var stderrText: String { stderrTail.joined(separator: "\n") }
    }

    public struct LaunchError: Error, Sendable, Equatable {
        public var code: Int32
        public var message: String
    }

    /// Runs the process to completion. `onLine` is called (on a background thread) for every output line.
    public static func run(
        _ configuration: Configuration, onLine: (@Sendable (Stream, String) -> Void)? = nil
    ) async throws(LaunchError) -> Result {
        let run = try SpawnedProcess(configuration, onLine: onLine)
        let watchdog = Task.detached { await run.watch() }
        let result = await withTaskCancellationHandler {
            await run.result()
        } onCancel: {
            run.terminate(.cancelled)
        }
        watchdog.cancel()
        return result
    }
}

/// One running child; shared between the reader/waiter threads, the watchdog and the caller.
private final class SpawnedProcess: Sendable {
    let pid: pid_t
    private let configuration: ProcessRunner.Configuration
    private let onLine: (@Sendable (ProcessRunner.Stream, String) -> Void)?
    private let state = Mutex(State())
    private let started = ContinuousClock.now

    private struct State {
        var stdout = Data()
        var stdoutTruncated = false
        var stderr: [String] = []
        var lastActivity = ContinuousClock.now
        var forcedEnding: ProcessRunner.Ending?
        var exitStatus: Int32?
        var openStreams = 2
        var waiters: [CheckedContinuation<ProcessRunner.Result, Never>] = []
        var result: ProcessRunner.Result?
        var killScheduled = false
    }

    init(_ configuration: ProcessRunner.Configuration, onLine: (@Sendable (ProcessRunner.Stream, String) -> Void)?) throws(ProcessRunner.LaunchError) {
        self.configuration = configuration
        self.onLine = onLine
        var outPipe: [Int32] = [-1, -1], errPipe: [Int32] = [-1, -1]
        guard pipe(&outPipe) == 0 else { throw ProcessRunner.LaunchError(code: errno, message: String(cString: strerror(errno))) }
        guard pipe(&errPipe) == 0 else {
            let code = errno
            close(outPipe[0])
            close(outPipe[1])
            throw ProcessRunner.LaunchError(code: code, message: String(cString: strerror(code)))
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
        if let directory = configuration.currentDirectory {
            posix_spawn_file_actions_addchdir(&actions, directory.path)
        }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Own process group (so the whole tree can be signalled), only the descriptors above, default signals.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t(), empty = sigset_t()
        sigfillset(&defaults)
        sigemptyset(&empty)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &empty)

        let argv = [configuration.executable.path] + configuration.arguments
        let envp = configuration.environment.map { "\($0.key)=\($0.value)" }
        var childPID: pid_t = 0
        let status = withCStrings(argv) { argvPointers in
            withCStrings(envp) { envPointers in
                posix_spawn(&childPID, configuration.executable.path, &actions, &attributes, argvPointers, envPointers)
            }
        }
        close(outPipe[1])
        close(errPipe[1])
        guard status == 0 else {
            close(outPipe[0])
            close(errPipe[0])
            throw ProcessRunner.LaunchError(code: status, message: String(cString: strerror(status)))
        }
        pid = childPID
        startReader(fd: outPipe[0], stream: .stdout)
        startReader(fd: errPipe[0], stream: .stderr)
        startWaiter()
    }

    func result() async -> ProcessRunner.Result {
        await withCheckedContinuation { continuation in
            let ready: ProcessRunner.Result? = state.withLock { state in
                if let result = state.result { return result }
                state.waiters.append(continuation)
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }

    /// Ends the run: SIGTERM to the group now, SIGKILL after the grace period if it's still running.
    func terminate(_ reason: ProcessRunner.Ending) {
        let shouldSignal = state.withLock { state -> Bool in
            guard state.exitStatus == nil, state.result == nil else { return false }
            if state.forcedEnding == nil { state.forcedEnding = reason }
            if state.killScheduled { return false }
            state.killScheduled = true
            return true
        }
        guard shouldSignal else { return }
        kill(-pid, SIGTERM)
        let pid = self.pid
        DispatchQueue.global().asyncAfter(deadline: .now() + ProcessRunner.killGrace.timeInterval) { [self] in
            let stillRunning = state.withLock { $0.exitStatus == nil }
            if stillRunning { kill(-pid, SIGKILL) }
        }
    }

    /// Enforces the timeout and the stall timeout until the process ends.
    func watch() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1)) // the limits are a minute; a second is fine-grained enough
            let (done, lastActivity) = state.withLock { ($0.exitStatus != nil || $0.forcedEnding != nil, $0.lastActivity) }
            if done { return }
            let now = ContinuousClock.now
            if let timeout = configuration.timeout, now - started >= timeout {
                terminate(.timedOut)
            } else if let stall = configuration.stallTimeout, now - lastActivity >= stall {
                terminate(.stalled)
            }
        }
    }

    // MARK: Threads

    private func startReader(fd: Int32, stream: ProcessRunner.Stream) {
        // stdout is split into lines only for a listener (progress); `-J`'s one big JSON line is just kept.
        let splitsLines = stream == .stderr || onLine != nil
        Thread.detachNewThread { [self] in
            var pending = Data()
            var scanned = 0 // bytes of `pending` already searched for a line end
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                let count = read(fd, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                let chunk = Data(buffer[0..<count])
                if stream == .stdout { keepStdout(chunk) }
                state.withLock { $0.lastActivity = .now }
                guard splitsLines else { continue }
                pending.append(chunk)
                while let newline = pending[pending.index(pending.startIndex, offsetBy: scanned)...].firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                    let line = pending[pending.startIndex..<newline]
                    if !line.isEmpty { deliver(String(decoding: line, as: UTF8.self), stream: stream) }
                    pending.removeSubrange(pending.startIndex...newline)
                    scanned = 0
                }
                scanned = pending.count
            }
            if !pending.isEmpty { deliver(String(decoding: pending, as: UTF8.self), stream: stream) }
            close(fd)
            finish { $0.openStreams -= 1 }
        }
    }

    private func startWaiter() {
        let pid = self.pid
        Thread.detachNewThread { [self] in
            // Wait for the exit without reaping, so the group id can't be reused while stray members are killed.
            var info = siginfo_t()
            while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1, errno == EINTR {}
            kill(-pid, SIGKILL)
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1, errno == EINTR {}
            finish { $0.exitStatus = status }
            // A descendant that escaped the group could keep the pipes open; don't wait forever for EOF.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in finish { $0.openStreams = 0 } }
        }
    }

    private func keepStdout(_ chunk: Data) {
        guard configuration.stdoutLimit > 0 else { return }
        state.withLock { state in
            let room = configuration.stdoutLimit - state.stdout.count
            if chunk.count <= room {
                state.stdout.append(chunk)
            } else {
                state.stdout.append(chunk.prefix(max(0, room)))
                state.stdoutTruncated = true
            }
        }
    }

    private func deliver(_ line: String, stream: ProcessRunner.Stream) {
        let limit = configuration.stderrLineLimit
        state.withLock { state in
            state.lastActivity = .now
            if stream == .stderr {
                state.stderr.append(line.count > 2000 ? String(line.prefix(2000)) + "…" : line)
                if state.stderr.count > limit { state.stderr.removeFirst(state.stderr.count - limit) }
            }
        }
        onLine?(stream, line)
    }

    /// Updates the state and, once the process has exited and both streams are closed, resolves the result.
    private func finish(_ update: (inout State) -> Void) {
        let (waiters, result) = state.withLock { state -> ([CheckedContinuation<ProcessRunner.Result, Never>], ProcessRunner.Result?) in
            update(&state)
            guard state.result == nil, let status = state.exitStatus, state.openStreams <= 0 else { return ([], nil) }
            let natural: ProcessRunner.Ending = (status & 0x7F) == 0 ? .exited((status >> 8) & 0xFF) : .signaled(status & 0x7F)
            let result = ProcessRunner.Result(
                ending: state.forcedEnding ?? natural, stdout: state.stdout, stderrTail: state.stderr,
                stdoutTruncated: state.stdoutTruncated, duration: ContinuousClock.now - started
            )
            state.result = result
            let waiters = state.waiters
            state.waiters = []
            return (waiters, result)
        }
        if let result { waiters.forEach { $0.resume(returning: result) } }
    }
}

private func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> R) -> R {
    let pointers = strings.map { strdup($0) }
    defer { pointers.forEach { free($0) } }
    return (pointers + [nil]).withUnsafeBufferPointer { body($0.baseAddress!) } // swiftlint:disable:this force_unwrapping
}

extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
