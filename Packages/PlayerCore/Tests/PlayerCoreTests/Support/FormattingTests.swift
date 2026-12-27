import Foundation
import Testing
@testable import PlayerCore

@Suite("Formatting")
struct FormattingTests {
    @Test(arguments: [
        (0.0, "0:00"), (5, "0:05"), (59.9, "0:59"), (65, "1:05"), (600, "10:00"), (3_661, "1:01:01"),
        (360_000, "100:00:00"), (-3, "0:00"), (.infinity, "0:00"), (.nan, "0:00"), (-.infinity, "0:00"),
    ] as [(TimeInterval, String)])
    func durations(seconds: TimeInterval, text: String) {
        #expect(Formatting.duration(seconds) == text)
    }

    @Test func counts() {
        #expect(Formatting.fileCount(1) == "1 file")
        #expect(Formatting.fileCount(8) == "8 files")
        #expect(Formatting.loopCount(1) == "1 loop")
        #expect(Formatting.loopCount(3) == "3 loops")
    }
}
