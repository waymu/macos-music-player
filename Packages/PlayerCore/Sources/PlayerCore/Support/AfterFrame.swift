import CoreFoundation
import Foundation

/// Work for after the main run loop has drawn this pass's update (§8). A one-shot observer runs after Core Animation's
/// commit, just before the run loop sleeps, and hands `work` to the run loop as a block for its next pass, waking it:
/// the work runs once the run loop has slept and woken again. A timer or `main.async` from the action itself can run
/// before that commit, in the same busy period.
public enum AfterFrame {
    @MainActor
    public static func run(_ work: @escaping @MainActor () -> Void) {
        let mainLoop = CFRunLoopGetMain()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            CFRunLoopPerformBlock(mainLoop, CFRunLoopMode.commonModes.rawValue) { MainActor.assumeIsolated(work) }
            CFRunLoopWakeUp(mainLoop)
        }
        CFRunLoopAddObserver(mainLoop, observer, .commonModes)
    }
}
