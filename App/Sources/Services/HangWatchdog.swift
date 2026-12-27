import Foundation
import PlayerCore

/// Diagnostic for soak and performance runs (`-SMPHangWatchdog <milliseconds>`): a background thread pings the
/// main thread every 100 ms and logs each stall longer than the threshold, with its length, as
/// "Main thread hang: <n> ms" (category `ui`). Off unless the launch argument is set.
enum HangWatchdog {
    static func start(thresholdMilliseconds: Int) {
        guard thresholdMilliseconds > 0 else { return }
        let threshold = DispatchTimeInterval.milliseconds(thresholdMilliseconds)
        let thread = Thread {
            while true {
                let sent = ContinuousClock.now
                let answered = DispatchSemaphore(value: 0) // blocking-ok: on its own Thread, never the cooperative pool
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + threshold) == .timedOut {
                    answered.wait() // blocking-ok: on its own Thread, never the cooperative pool
                    let stalled = (ContinuousClock.now - sent) / .milliseconds(1)
                    Log.ui.error("Main thread hang: \(Int(stalled), privacy: .public) ms")
                }
                Thread.sleep(forTimeInterval: 0.1) // blocking-ok: on its own Thread, never the cooperative pool
            }
        }
        thread.name = "HangWatchdog"
        thread.qualityOfService = .userInteractive
        thread.start()
        Log.ui.info("Hang watchdog on: \(thresholdMilliseconds, privacy: .public) ms")
    }
}
