import Foundation

/// User equalizer configuration applied by the audio engine.
///
/// Persisted as a whole: enabled flag, band gains and the selected preset (`nil` = custom).
public struct EqualizerSettings: Sendable, Hashable, Codable {
    /// Center frequencies (Hz) of the bands, low → high.
    public static let frequencies: [Float] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    /// Allowed gain range per band, in dB.
    public static let gainRange: ClosedRange<Float> = -15...15
    /// Allowed pre-amplification range, in dB.
    public static let preampRange: ClosedRange<Float> = -15...15

    public var isEnabled: Bool
    /// Gain per band in dB; always `frequencies.count` long.
    public var gains: [Float]
    /// Pre-amplification in dB applied before the bands (negative values prevent clipping).
    public var preamp: Float
    /// ``EqualizerPreset/id`` of the preset the gains came from, or `nil` for custom gains.
    public var presetID: String?

    public init(
        isEnabled: Bool = false,
        gains: [Float] = Array(repeating: 0, count: Self.frequencies.count),
        preamp: Float = 0,
        presetID: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.gains = gains
        self.preamp = preamp
        self.presetID = presetID
    }

    public static let flat = EqualizerSettings(presetID: EqualizerPreset.flat.id)

    /// The selected preset, or `nil` when the gains are custom.
    public var preset: EqualizerPreset? {
        presetID.flatMap(EqualizerPreset.preset(id:))
    }

    /// `true` when no band or preamp changes the signal.
    public var isFlat: Bool {
        preamp == 0 && gains.allSatisfy { $0 == 0 }
    }

    /// Replaces the band gains with `preset`'s and remembers its id.
    public mutating func select(_ preset: EqualizerPreset) {
        gains = preset.gains
        presetID = preset.id
    }

    /// Sets one band's gain (clamped to ``gainRange``) and marks the settings as custom.
    public mutating func setGain(_ gain: Float, forBand band: Int) {
        guard gains.indices.contains(band), !gain.isNaN else { return }
        gains[band] = gain.clamped(to: Self.gainRange)
        presetID = nil
    }

    /// Gain for `band`, clamped to ``gainRange``; 0 for bands missing from malformed data or not finite.
    public func gain(forBand band: Int) -> Float {
        guard gains.indices.contains(band), gains[band].isFinite else { return 0 }
        return gains[band].clamped(to: Self.gainRange)
    }
}

/// A built-in equalizer curve.
///
/// Modeled on the Android (AOSP) defaults, which define 5 bands at 60/230/910/3600/14000 Hz,
/// interpolated on a log-frequency scale onto ``EqualizerSettings/frequencies``.
public struct EqualizerPreset: Sendable, Hashable, Identifiable {
    /// Stable identifier used for persistence.
    public let id: String
    /// Display name (English).
    public let name: String
    /// Gain per band in dB, matching ``EqualizerSettings/frequencies``.
    public let gains: [Float]

    public static let normal = EqualizerPreset(id: "normal", name: "Normal", gains: [3, 3, 1.5, 0, 0, 0, 0, 0, 2, 3])
    public static let classical = EqualizerPreset(id: "classical", name: "Classical", gains: [5, 5, 4, 2.5, 0, -1.5, 1.5, 4, 4, 4])
    public static let dance = EqualizerPreset(id: "dance", name: "Dance", gains: [6, 5.5, 2.5, 0, 1, 2, 3, 4, 2, 1])
    public static let flat = EqualizerPreset(id: "flat", name: "Flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    public static let folk = EqualizerPreset(id: "folk", name: "Folk", gains: [3, 3, 1.5, 0, 0, 0, 1, 2, 0, -1])
    public static let heavyMetal = EqualizerPreset(id: "heavy-metal", name: "Heavy Metal", gains: [4, 4, 2.5, 1.5, 5.5, 8.5, 5.5, 3, 1, 0])
    public static let hipHop = EqualizerPreset(id: "hip-hop", name: "Hip Hop", gains: [5, 5, 4, 3, 1.5, 0, 0.5, 1, 2, 3])
    public static let jazz = EqualizerPreset(id: "jazz", name: "Jazz", gains: [4, 4, 3, 2, -0.5, -1.5, 0.5, 2, 4, 5])
    public static let pop = EqualizerPreset(id: "pop", name: "Pop", gains: [-1, -1, 0.5, 2, 3.5, 4.5, 2.5, 1, -1, -2])
    public static let rock = EqualizerPreset(id: "rock", name: "Rock", gains: [5, 5, 4, 3, 0.5, -0.5, 1.5, 3, 4, 5])

    /// All presets in display order (same order as Android).
    public static let all: [EqualizerPreset] = [normal, classical, dance, flat, folk, heavyMetal, hipHop, jazz, pop, rock]

    /// Looks up a preset by its persisted id.
    public static func preset(id: String) -> EqualizerPreset? {
        all.first { $0.id == id }
    }
}
