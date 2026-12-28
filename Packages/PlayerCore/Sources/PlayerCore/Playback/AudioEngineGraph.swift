import AVFoundation

/// The AVAudioEngine node graph used by ``AudioEngine``:
///
///     player → [timePitch] → mainMixer (volume) → output
///
/// The time-pitch unit is only connected while the rate isn't 1: even bypassed it buffers ~70 ms,
/// which makes the player run ahead of what's heard and delays every start.
///
/// The player always outputs **stereo at the current item's sample rate**: it upmixes mono files to
/// both channels at unity gain, and the mixers resample to the device rate in one continuous stream,
/// so same-rate items can follow each other gaplessly regardless of their channel count.
@MainActor
final class AudioEngineGraph {
    let engine: AVAudioEngine
    let player: AVAudioPlayerNode
    let timePitch: AVAudioUnitTimePitch

    /// Format of the player's output connection: stereo at the current item's sample rate.
    private(set) var format: AVAudioFormat?
    /// Sample rate of the player's output connection.
    var sampleRate: Double { format?.sampleRate ?? 0 }
    /// One chunk of silence (``silenceChunk``) in ``format``, reused for loop pauses.
    private var chunkOfSilence: AVAudioPCMBuffer?

    /// `true` when rendering offline (tests): no audio device is used. (Kept, not asked of the engine: it may be starting
    /// on another thread.)
    let isOffline: Bool

    /// `.dataPlayedBack` waits for the output's presentation latency. It never fires during
    /// offline manual rendering, where `.dataRendered` is the equivalent.
    var completionCallbackType: AVAudioPlayerNodeCompletionCallbackType {
        isOffline ? .dataRendered : .dataPlayedBack
    }

    /// Frames per audio I/O cycle. The player's play() and stop() wait for an I/O cycle on the calling (main) thread: at
    /// the usual 512 frames up to 11 ms each, so a restart (a loop jump, a seek, the next file) took up to ~30 ms on mbp2;
    /// at 128 frames under 3 ms each (v2 spec §8, no stall over 16 ms). That's 375 I/O cycles a second at 48 kHz, only
    /// while playing.
    nonisolated static let ioBufferFrames: UInt32 = 128

    /// The engine with its nodes attached and the player connected for items at 44.1 kHz (without the time-pitch unit).
    /// Making them takes about 100 ms (mbp2), so ``AudioEngine/prepare()`` does it off the main thread and hands them over
    /// to the main actor whole: never used from two threads at once.
    struct Parts: @unchecked Sendable {
        let engine: AVAudioEngine
        let player: AVAudioPlayerNode
        let timePitch: AVAudioUnitTimePitch
        let format: AVAudioFormat?
    }

    /// Parts that render to the default output device.
    nonisolated static func makeParts() -> Parts {
        let engine = AVAudioEngine()
        setIOBufferFrames(of: engine)
        let parts = wire(engine)
        engine.prepare() // allocates what start() needs, so the first start is quicker
        return parts
    }

    nonisolated private static func wire(_ engine: AVAudioEngine) -> Parts {
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        engine.attach(player)
        engine.attach(timePitch)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)
        if let format { engine.connect(player, to: engine.mainMixerNode, format: format) }
        return Parts(engine: engine, player: player, timePitch: timePitch, format: format)
    }

    init(_ parts: Parts) {
        engine = parts.engine
        player = parts.player
        timePitch = parts.timePitch
        format = parts.format
        isOffline = parts.engine.isInManualRenderingMode
    }

    /// Renders to the default output device (made right here: see ``makeParts()``).
    convenience init() {
        self.init(Self.makeParts())
    }

    /// Renders offline in `offlineFormat`, driven by `engine.renderOffline` (for tests).
    convenience init(offlineFormat: AVAudioFormat) throws {
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: offlineFormat, maximumFrameCount: 4_096)
        self.init(Self.wire(engine))
    }

    nonisolated private static func setIOBufferFrames(of engine: AVAudioEngine) {
        guard let unit = engine.outputNode.audioUnit else { return }
        var frames = ioBufferFrames
        let status = AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0,
                                          &frames, UInt32(MemoryLayout<UInt32>.size))
        if status != noErr { Log.playback.error("Can't set the audio I/O buffer to \(frames) frames: \(status)") }
    }

    /// `true` while the time-pitch unit is part of the chain (rate ≠ 1).
    private(set) var usesTimePitch = false

    /// Connects the chain for items at `sampleRate`. No-op when already connected at that rate.
    /// Stops the engine if it has to reconnect; the caller restarts the engine and the player.
    func connect(sampleRate: Double) {
        _ = connectLeavingTheRewire(sampleRate: sampleRate)?.run(thenStart: false)
    }

    /// Takes `sampleRate` like ``connect(sampleRate:)``, but leaves connecting the chain again (a stop and a reconnect)
    /// to the caller, to run off the main actor.
    /// - Returns: that work, when the rate is a new one.
    func connectLeavingTheRewire(sampleRate: Double) -> Rewire? {
        guard sampleRate != self.sampleRate,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)
        else { return nil }
        chunkOfSilence = nil
        self.format = format
        Log.playback.debug("Audio graph connected at \(sampleRate) Hz")
        return Rewire(engine: engine, player: player, timePitch: timePitch, format: format, usesTimePitch: usesTimePitch)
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
        _ = Rewire(engine: engine, player: player, timePitch: timePitch, format: format, usesTimePitch: usesTimePitch).run(thenStart: false)
    }

    /// The engine stopped, the chain connected again and every node reset (``connectChain()``), on whatever thread runs
    /// it while the main actor leaves the engine alone.
    struct Rewire: @unchecked Sendable {
        let engine: AVAudioEngine
        let player: AVAudioPlayerNode
        let timePitch: AVAudioUnitTimePitch
        let format: AVAudioFormat
        let usesTimePitch: Bool

        /// - Returns: why the engine couldn't start again, if `thenStart`.
        nonisolated func run(thenStart: Bool) -> (any Error)? {
            let volume = engine.mainMixerNode.outputVolume
            engine.stop()
            if usesTimePitch {
                engine.connect(player, to: timePitch, format: format)
                engine.connect(timePitch, to: engine.mainMixerNode, format: format)
            } else {
                engine.connect(player, to: engine.mainMixerNode, format: format)
            }
            engine.reset()
            engine.mainMixerNode.outputVolume = volume
            guard thenStart else { return nil }
            do {
                try engine.start()
                return nil
            } catch {
                return error
            }
        }
    }

    /// Re-establishes the output connection after the device configuration changed.
    /// Stops the engine first: a configuration-change notification can also arrive while it runs
    /// (late, or posted twice), and reconnecting a running engine silences it.
    func reconnectOutput() {
        guard !isOffline else { return }
        engine.stop()
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { return }
        Self.setIOBufferFrames(of: engine) // a new device starts at its own default
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: hardware)
    }

    var isRunning: Bool { engine.isRunning }

    /// Seconds between the player rendering audio and it being heard (0 offline).
    var outputLatency: TimeInterval {
        isOffline ? 0 : max(0, engine.outputNode.presentationLatency)
    }

    /// Loop pauses are scheduled as silence in steps of this many seconds (of player frames) at most.
    static let silenceChunk: TimeInterval = 0.25

    /// A silent buffer of `frameCount` frames in ``format``; full chunks (``silenceChunk``) share one buffer.
    func silence(frameCount: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        let isFullChunk = Double(frameCount) == (sampleRate * Self.silenceChunk).rounded()
        if isFullChunk, let chunkOfSilence { return chunkOfSilence }
        guard let format, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channels = buffer.floatChannelData
        else { return nil }
        buffer.frameLength = frameCount
        for channel in 0..<Int(format.channelCount) {
            channels[channel].update(repeating: 0, count: Int(frameCount))
        }
        if isFullChunk { chunkOfSilence = buffer }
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

    /// Sets the time-stretch rate like ``setRate(_:)``, but leaves splicing the time-pitch unit in or out (a stop, a
    /// reconnect and a start) to the caller, to run off the main actor.
    /// - Returns: that work, when the rate needs it.
    func setRateLeavingTheRewire(_ rate: Float) -> Rewire? {
        timePitch.rate = rate
        guard requiresReconnect(forRate: rate), let format else { return nil }
        usesTimePitch = rate != 1
        return Rewire(engine: engine, player: player, timePitch: timePitch, format: format, usesTimePitch: usesTimePitch)
    }
}
