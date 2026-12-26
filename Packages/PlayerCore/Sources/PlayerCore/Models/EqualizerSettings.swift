import Foundation

/// User equalizer configuration applied by the audio engine.
public struct EqualizerSettings: Sendable, Hashable, Codable {
    /// Center frequencies (Hz) of the bands, low → high.
    public static let frequencies: [Float] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    /// Allowed gain range per band, in dB.
    public static let gainRange: ClosedRange<Float> = -12...12

    public var isEnabled: Bool
    /// Gain per band in dB; always `frequencies.count` long.
    public var gains: [Float]
    /// Pre-amplification in dB applied before the bands (negative values prevent clipping).
    public var preamp: Float

    public init(isEnabled: Bool = false, gains: [Float] = Array(repeating: 0, count: Self.frequencies.count), preamp: Float = 0) {
        self.isEnabled = isEnabled
        self.gains = gains
        self.preamp = preamp
    }

    public static let flat = EqualizerSettings()
}
