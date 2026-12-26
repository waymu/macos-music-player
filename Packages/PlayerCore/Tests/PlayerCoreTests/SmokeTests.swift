import Testing
@testable import PlayerCore

@Test func equalizerDefaultsAreFlat() {
    #expect(EqualizerSettings.flat.gains.count == EqualizerSettings.frequencies.count)
    #expect(EqualizerSettings.flat.gains.allSatisfy { $0 == 0 })
}
