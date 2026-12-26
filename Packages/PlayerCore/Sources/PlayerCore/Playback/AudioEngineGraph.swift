import AVFoundation

/// The AVAudioEngine node graph used by ``AudioEngine``:
///
///     player ─(pan = balance)→ balanceMixer → [timePitch] → equalizer → mainMixer (volume) → output
///
/// The time-pitch unit is only connected while the rate isn't 1: even bypassed it buffers ~70 ms,
/// which makes the player run ahead of what's heard and delays every start.
///
/// The player always outputs **stereo at the current item's sample rate**: it upmixes mono files to
/// both channels at unity gain, and the mixers resample to the device rate in one continuous stream,
/// so same-rate items can follow each other gaplessly regardless of their channel count.
///
/// Balance is the player's `pan` at the balance mixer's input. For a stereo bus `AVAudioMixerNode`
/// applies it as linear per-channel gain (b < 0 scales right by 1 + b, b > 0 scales left by 1 − b).
/// It has to be a dedicated mixer, because `mainMixerNode` ignores input pan.
@MainActor
final class AudioEngineGraph {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let balanceMixer = AVAudioMixerNode()
    let timePitch = AVAudioUnitTimePitch()
    let equalizer = AVAudioUnitEQ(numberOfBands: EqualizerSettings.frequencies.count)

    /// Format of the player's output connection: stereo at the current item's sample rate.
    private(set) var format: AVAudioFormat?
    /// Sample rate of the player's output connection.
    var sampleRate: Double { format?.sampleRate ?? 0 }
    /// One second of silence in ``format``, reused for loop pauses.
    private var secondOfSilence: AVAudioPCMBuffer?

    /// `true` when rendering offline (tests): no audio device is used.
    var isOffline: Bool { engine.isInManualRenderingMode }

    /// `.dataPlayedBack` waits for the output's presentation latency. It never fires during
    /// offline manual rendering, where `.dataRendered` is the equivalent.
    var completionCallbackType: AVAudioPlayerNodeCompletionCallbackType {
        isOffline ? .dataRendered : .dataPlayedBack
    }

    /// Renders to the default output device.
    init() {
        setUp()
    }

    /// Renders offline in `offlineFormat`, driven by `engine.renderOffline` (for tests).
    init(offlineFormat: AVAudioFormat) throws {
        try engine.enableManualRenderingMode(.offline, format: offlineFormat, maximumFrameCount: 4_096)
        setUp()
    }

    private func setUp() {
        for node in [player, balanceMixer, timePitch, equalizer] as [AVAudioNode] {
            engine.attach(node)
        }
        for (band, frequency) in zip(equalizer.bands, EqualizerSettings.frequencies) {
            band.filterType = .parametric
            band.frequency = frequency
            band.bandwidth = 1 // octaves
            band.gain = 0
            band.bypass = false
        }
        equalizer.bypass = true
        connect(sampleRate: 44_100)
    }

    /// `true` while the time-pitch unit is part of the chain (rate ≠ 1).
    private(set) var usesTimePitch = false

    /// Connects the chain for items at `sampleRate`. No-op when already connected at that rate.
    /// Stops the engine if it has to reconnect; the caller restarts the engine and the player.
    func connect(sampleRate: Double) {
        guard sampleRate != self.sampleRate,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)
        else { return }
        secondOfSilence = nil
        self.format = format
        connectChain()
        Log.playback.debug("Audio graph connected at \(sampleRate) Hz")
    }

    /// Whether setting `rate` splices the time-pitch unit in or out (which stops the engine).
    func requiresReconnect(forRate rate: Float) -> Bool {
        (rate != 1) != usesTimePitch
    }

    /// Reconnecting while the engine runs silences the output, so this stops it. Afterwards every
    /// node is reset: after a sample-rate change the mixers otherwise keep a stale timeline, which
    /// offsets `playerTime(forNodeTime:)` (by ~38 ms going 22→44 kHz, ~0.8 s going 44→22 kHz) for
    /// the rest of the engine's life.
    private func connectChain() {
        guard let format else { return }
        let pan = player.pan
        let volume = engine.mainMixerNode.outputVolume
        engine.stop()
        engine.connect(player, to: balanceMixer, format: format)
        if usesTimePitch {
            engine.connect(balanceMixer, to: timePitch, format: format)
            engine.connect(timePitch, to: equalizer, format: format)
        } else {
            engine.connect(balanceMixer, to: equalizer, format: format)
        }
        engine.connect(equalizer, to: engine.mainMixerNode, format: format)
        engine.reset()
        // A new connection resets the mixer bus's pan, but `pan` caches its value and ignores an
        // identical assignment, so set a different value first.
        player.pan = pan == 0 ? 1 : 0
        player.pan = pan
        engine.mainMixerNode.outputVolume = volume
    }

    /// Re-establishes the output connection after the device configuration changed.
    /// Stops the engine first: a configuration-change notification can also arrive while it runs
    /// (late, or posted twice), and reconnecting a running engine silences it.
    func reconnectOutput() {
        guard !isOffline else { return }
        engine.stop()
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { return }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: hardware)
    }

    var isRunning: Bool { engine.isRunning }

    /// Seconds between the player rendering audio and it being heard (0 offline).
    var outputLatency: TimeInterval {
        isOffline ? 0 : max(0, engine.outputNode.presentationLatency)
    }

    /// A silent buffer of `frameCount` frames in ``format``; full seconds share one buffer.
    func silence(frameCount: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        let isFullSecond = Double(frameCount) == sampleRate
        if isFullSecond, let secondOfSilence { return secondOfSilence }
        guard let format, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channels = buffer.floatChannelData
        else { return nil }
        buffer.frameLength = frameCount
        for channel in 0..<Int(format.channelCount) {
            channels[channel].update(repeating: 0, count: Int(frameCount))
        }
        if isFullSecond { secondOfSilence = buffer }
        return buffer
    }

    func start() throws {
        guard !engine.isRunning else { return }
        try engine.start()
    }

    /// Stops audio I/O but keeps render resources, so playback resumes quickly.
    func pause() {
        engine.pause()
    }

    func stop() {
        engine.stop()
    }

    /// Sample time of the player's most recent render cycle.
    var lastRenderSampleTime: AVAudioFramePosition? {
        player.lastRenderTime.flatMap { $0.isSampleTimeValid ? $0.sampleTime : nil }
    }

    /// Current player position in output frames (= item frames), or `nil` when not rendering.
    var playerSampleTime: AVAudioFramePosition? {
        guard let renderTime = player.lastRenderTime, renderTime.isSampleTimeValid,
              let playerTime = player.playerTime(forNodeTime: renderTime)
        else { return nil }
        return playerTime.sampleTime
    }

    /// Drops audio the time-pitch unit still buffers (~70 ms) after the player was stopped, so it
    /// isn't heard before the new position.
    func flushEffects() {
        timePitch.reset()
    }

    // MARK: Parameters

    func setVolume(_ volume: Float) {
        engine.mainMixerNode.outputVolume = volume
    }

    /// Sets the time-stretch rate. When ``requiresReconnect(forRate:)``, the engine is stopped and
    /// the caller must restart it and the player.
    func setRate(_ rate: Float) {
        timePitch.rate = rate
        guard requiresReconnect(forRate: rate) else { return }
        usesTimePitch = rate != 1
        connectChain()
    }

    func setBalance(_ balance: Float) {
        player.pan = balance
    }

    func apply(_ settings: EqualizerSettings) {
        for (index, band) in equalizer.bands.enumerated() {
            band.gain = settings.gain(forBand: index)
        }
        equalizer.globalGain = settings.preamp.isFinite ? settings.preamp.clamped(to: EqualizerSettings.preampRange) : 0
        equalizer.bypass = !settings.isEnabled || settings.isFlat
    }
}
