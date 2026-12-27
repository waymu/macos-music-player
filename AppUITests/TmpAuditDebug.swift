import XCTest

/// Temporary: prints which elements the audit flags (not committed).
final class TmpAuditDebug: PracticeTestCase {
    func testWhichElementsLackADescription() throws {
        play("1 Greetings")
        pause()
        waitForWaveform()
        dragLoop(from: 0.2, to: 0.4)
        waitFor(element("loops.row.0"), "a loop's line")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription]) { issue in
            print("AUDIT-ISSUE \(issue.compactDescription) | \(issue.detailedDescription) | \(issue.element.map { "\($0.elementType.rawValue) id=\($0.identifier) label=\($0.label) frame=\($0.frame)" } ?? "nil")")
            return true
        }
    }
}
