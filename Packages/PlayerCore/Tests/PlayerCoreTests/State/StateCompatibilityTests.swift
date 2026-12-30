import Foundation
import Testing
@testable import PlayerCore

/// A state file that 2.1.1 wrote (the upgrade check's VM, after a 2.1.0 → 2.1.1 upgrade, with a loop) loads the same in
/// this version: an update keeps the sidebar, the selection, the queue, the track and its place, and its loops (§6;
/// docs/v2-tests.md rows 18 and 20). The bookmark's bytes are shortened; nothing else is changed.
@Suite("State compatibility")
struct StateCompatibilityTests {
    private static let written211 = #"""
{"folders": [{"bookmark": "Ym9va21hcms=", "path": "/Users/admin/smp/upgrade/Course"}], "lastFile": "/Users/admin/smp/upgrade/Course/Lesson 1/1 Dialogue.mp3", "lastPosition": 18.066598639455783, "listTop": "/Users/admin/smp/upgrade/Course/1 Greetings.mp3", "loopDefaults": {"pauseBetweenRepeats": 1, "pauseBetweenSections": 2, "repeatCount": 3}, "loops": {"/Users/admin/smp/upgrade/Course/Lesson 1/1 Dialogue.mp3": {"fileName": "1 Dialogue.mp3", "loops": {"isEnabled": false, "pauseBetweenSections": 2, "sections": [{"end": 8.93, "id": "6766DC8B-E3DE-438D-B17F-0701DB8F753A", "isEnabled": true, "pauseBetweenRepeats": 1, "repeatCount": 3, "start": 5.88}]}, "size": 360847}}, "openFolders": ["/Users/admin/smp/upgrade/Course"], "queueFolder": "/Users/admin/smp/upgrade/Course", "rate": 1, "selectedFolder": "/Users/admin/smp/upgrade/Course", "sidebarHidden": false, "sidebarWidth": 220, "volume": 1}
"""#

    @MainActor @Test func aStateFileThat211WroteLoadsTheSame() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let file = folder.url.appending(path: "State-2.1.json")
        try Data(Self.written211.utf8).write(to: file)
        let store = StateStore(fileURL: file)
        #expect(!store.recoveredFromDamage)
        let state = store.state
        #expect(state.folders.map(\.path) == ["/Users/admin/smp/upgrade/Course"])
        #expect(state.selectedFolder == "/Users/admin/smp/upgrade/Course" && state.queueFolder == "/Users/admin/smp/upgrade/Course")
        #expect(state.openFolders == ["/Users/admin/smp/upgrade/Course"])
        #expect(state.lastFile == "/Users/admin/smp/upgrade/Course/Lesson 1/1 Dialogue.mp3")
        #expect(abs(state.lastPosition - 18.0666) < 0.001)
        #expect(state.sidebarWidth == 220 && !state.sidebarHidden && state.rate == 1 && state.volume == 1)
        let saved = try #require(state.loops["/Users/admin/smp/upgrade/Course/Lesson 1/1 Dialogue.mp3"])
        #expect(saved.fileName == "1 Dialogue.mp3" && saved.size == 360_847)
        #expect(!saved.loops.isEnabled && saved.loops.pauseBetweenSections == 2)
        let section = try #require(saved.loops.sections.first)
        #expect(saved.loops.sections.count == 1 && section.start == 5.88 && section.end == 8.93)
        #expect(section.repeatCount == 3 && section.pauseBetweenRepeats == 1 && section.isEnabled)
    }
}
