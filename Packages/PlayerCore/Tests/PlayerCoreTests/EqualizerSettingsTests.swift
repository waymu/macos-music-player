import Foundation
import Testing
@testable import PlayerCore

@Suite("EqualizerSettings")
struct EqualizerSettingsTests {
    @Test func presetsMatchTheBands() {
        #expect(EqualizerPreset.all.count == 10)
        #expect(Set(EqualizerPreset.all.map(\.id)).count == EqualizerPreset.all.count)
        for preset in EqualizerPreset.all {
            #expect(preset.gains.count == EqualizerSettings.frequencies.count, "\(preset.name)")
            #expect(preset.gains.allSatisfy(EqualizerSettings.gainRange.contains), "\(preset.name)")
        }
        #expect(EqualizerPreset.preset(id: "heavy-metal") == .heavyMetal)
        #expect(EqualizerPreset.preset(id: "nope") == nil)
        #expect(EqualizerPreset.flat.gains.allSatisfy { $0 == 0 })
    }

    @Test func selectingAPresetAndEditingABand() {
        var settings = EqualizerSettings(isEnabled: true)
        settings.select(.rock)
        #expect(settings.gains == EqualizerPreset.rock.gains)
        #expect(settings.preset == .rock)
        settings.setGain(40, forBand: 0)
        #expect(settings.gains[0] == 15)
        #expect(settings.presetID == nil, "custom after editing a band")
        settings.setGain(1, forBand: 99)
        #expect(settings.gains.count == 10)
    }

    @Test func flatnessAndMalformedGains() {
        #expect(EqualizerSettings.flat.isFlat)
        #expect(EqualizerSettings.flat.preset == .flat)
        #expect(!EqualizerSettings(preamp: -3).isFlat)
        let short = EqualizerSettings(gains: [20])
        #expect(short.gain(forBand: 0) == 15)
        #expect(short.gain(forBand: 5) == 0)
    }

    @Test func codableRoundTripAndLegacyData() throws {
        var settings = EqualizerSettings(isEnabled: true, preamp: -2)
        settings.select(.jazz)
        let decoded = try JSONDecoder().decode(EqualizerSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
        let legacy = Data(#"{"isEnabled":true,"gains":[1,2,3,4,5,6,7,8,9,10],"preamp":0}"#.utf8)
        #expect(try JSONDecoder().decode(EqualizerSettings.self, from: legacy).presetID == nil)
    }
}
