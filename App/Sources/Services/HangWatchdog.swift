import Foundation
import PlayerCore

/// Diagnostic for soak, performance and gate runs (`-SMPHangWatchdog <milliseconds>`, Release builds too): a
/// background thread pings the main thread every 100 ms and logs each stall longer than the threshold, with its
/// length, as "Main thread hang: <n> ms" (category `ui`). Off unless the launch argument is set.
///
/// It counts from the main run loop's first idle after launch: the first layout belongs to the launch budget, the stall
/// budget covers everything after it (playback, loop jumps, file changes, the user's actions; v2 spec §8).
enum HangWatchdog {
    static func start(thresholdMilliseconds: Int) {
        guard thresholdMilliseconds > 0 else { return }
        // Fires once, the first time the main run loop is about to wait for events, after the rest of that pass.
        let firstIdle = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, .max) { _, _ in
            watch(threshold: .milliseconds(thresholdMilliseconds))
            Log.ui.notice("Hang watchdog on: \(thresholdMilliseconds, privacy: .public) ms, from the first idle after launch")
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), firstIdle, .commonModes)
    }

    private static func watch(threshold: DispatchTimeInterval) {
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
    }
}
