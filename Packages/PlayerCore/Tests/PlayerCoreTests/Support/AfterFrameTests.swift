import CoreFoundation
import Foundation
import Testing
@testable import PlayerCore

/// ``AfterFrame``: the work runs after the commit observers of this run-loop pass (Core Animation's has order 2,000,000)
/// and in a later pass, once the run loop has slept: not in the same busy period as the update it follows (§8).
@MainActor
@Suite("After the frame")
struct AfterFrameTests {
    @Test func runsAfterTheCommitInALaterPass() {
        var events: [String] = []
        var pass = 0
        let commit = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_000) { _, _ in
            events.append("commit \(pass)")
        }
        let wake = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, _ in pass += 1 }
        // A timer keeps the run loop's mode alive (a mode with no sources returns at once, without sleeping).
        let tick = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 0.005, 0.005, 0, 0) { _ in }
        let mainLoop = CFRunLoopGetMain()
        CFRunLoopAddObserver(mainLoop, commit, .commonModes)
        CFRunLoopAddObserver(mainLoop, wake, .commonModes)
        CFRunLoopAddTimer(mainLoop, tick, .commonModes)
        defer {
            CFRunLoopRemoveObserver(mainLoop, commit, .commonModes)
            CFRunLoopRemoveObserver(mainLoop, wake, .commonModes)
            CFRunLoopRemoveTimer(mainLoop, tick, .commonModes)
        }
        var workPass: Int?
        AfterFrame.run { workPass = pass }
        for _ in 0..<100 where workPass == nil { _ = CFRunLoopRunInMode(.defaultMode, 0.01, false) }

        let ran = try? #require(workPass)
        let firstCommit = events.first.flatMap { Int($0.split(separator: " ")[1]) }
        #expect(ran != nil, "it ran")
        #expect(firstCommit != nil, "a commit observer fired")
        if let ran, let firstCommit { #expect(ran > firstCommit, "in a later pass than the commit (\(events), work in pass \(ran))") }
    }
}
