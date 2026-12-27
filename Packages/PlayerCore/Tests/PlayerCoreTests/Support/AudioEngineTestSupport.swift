import AVFoundation
import Testing
@testable import PlayerCore

/// Records ``AudioOutputDelegate`` events.
@MainActor
final class AudioOutputDelegateSpy: AudioOutputDelegate {
    private(set) var finishes: [Bool] = []
    private(set) var failures: [any Error] = []
    private(set) var deviceChanges = 0

    func audioOutputDidFinishItem(startedNext: Bool) { finishes.append(startedNext) }
    func audioOutputDidFail(_ error: any Error) { failures.append(error) }
    func audioOutputDeviceDidChange() { deviceChanges += 1 }

    /// Times the output reported its loops done, and each next region it went on to.
    private(set) var loopFinishes = 0
    private(set) var startedLoops: [Int] = []
    func audioOutputDidFinishLoops() { loopFinishes += 1 }
    func audioOutputDidStartLoop(at index: Int) { startedLoops.append(index) }
}

/// Audio captured from an offline render.
struct RenderedAudio {
    /// Samples per channel.
    var channels: [[Float]]

    func rms(channel: Int, in range: Range<Int>? = nil) -> Float {
        let samples = channels[channel][range ?? channels[channel].indices]
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }
}

extension AudioEngine {
    /// Renders up to `seconds` of audio offline, faster than real time but deterministically:
    /// small chunks, and after each one the completion callbacks for what was rendered are awaited
    /// (they arrive asynchronously, like in real time). Stops early when the engine pauses itself.
    /// The engine must be created with `init(offlineFormat:)`.
    @discardableResult
    func render(seconds: Double) async throws -> RenderedAudio {
        let engine = graph.engine
        let format = engine.manualRenderingFormat
        let chunk: AVAudioFrameCount = 1_024
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw RenderError.allocation }
        var channels = [[Float]](repeating: [], count: Int(format.channelCount))
        var remaining = AVAudioFrameCount(seconds * format.sampleRate)
        /// Audio rendered while a completion was overdue. Some completions only arrive after further
        /// rendering (as in real time); one still missing after a second of audio is lost.
        var overdueFrames: AVAudioFrameCount = 0
        while remaining > 0, isPlaying {
            let frames = min(remaining, chunk)
            let status = try engine.renderOffline(frames, to: buffer)
            guard status == .success, let data = buffer.floatChannelData else { throw RenderError.status(status) }
            for channel in channels.indices {
                channels[channel] += UnsafeBufferPointer(start: data[channel], count: Int(buffer.frameLength))
            }
            remaining -= frames
            await Task.yield() // don't starve other main-actor work (e.g. real-time tests running in parallel)
            if await waitUntil(timeout: .milliseconds(300), { !hasOverdueCompletions }) {
                overdueFrames = 0
            } else {
                overdueFrames += frames
                guard overdueFrames < AVAudioFrameCount(format.sampleRate) else { throw RenderError.missingCompletion }
            }
        }
        return RenderedAudio(channels: channels)
    }

    /// Renders `seconds` without letting the completion callbacks reach the main actor, as when it's busy for a moment
    /// while the render thread goes on.
    func renderWithoutCompletions(seconds: Double) throws {
        let engine = graph.engine
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 1_024) else { throw RenderError.allocation }
        var remaining = AVAudioFrameCount(seconds * engine.manualRenderingFormat.sampleRate)
        while remaining > 0 {
            let frames = min(remaining, 1_024)
            let status = try engine.renderOffline(frames, to: buffer)
            guard status == .success else { throw RenderError.status(status) }
            remaining -= frames
        }
    }

    enum RenderError: Error {
        case allocation
        case status(AVAudioEngineManualRenderingStatus)
        case missingCompletion
    }
}

enum TestAudio {
    /// An offline engine rendering stereo at `sampleRate`, with a delegate spy attached.
    @MainActor
    static func makeEngine(sampleRate: Double = 44_100) throws -> (AudioEngine, AudioOutputDelegateSpy) {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let engine = try AudioEngine(offlineFormat: format)
        let spy = AudioOutputDelegateSpy()
        engine.delegate = spy
        return (engine, spy)
    }

    /// Writes a 440 Hz sine tone (`amplitude` per channel) as a CAF file.
    /// `phaseOffset` (frames) lets consecutive files form one continuous wave.
    static func writeTone(
        to url: URL, sampleRate: Double = 44_100, channels: UInt32 = 2, seconds: Double,
        amplitude: Float = 0.5, phaseOffset: Int = 0
    ) throws -> URL {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels))
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try #require(buffer.floatChannelData)
        let step = 2 * Float.pi * 440 / Float(sampleRate)
        for channel in 0..<Int(channels) {
            for frame in 0..<Int(frames) {
                data[channel][frame] = amplitude * sin(Float(phaseOffset + frame) * step)
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        return url
    }

    /// Writes a stereo ramp whose sample value encodes the frame index (``rampValue(_:frames:)``), so
    /// rendered audio can be traced back to exact source frames.
    static func writeRamp(to url: URL, sampleRate: Double = 44_100, seconds: Double) throws -> URL {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try #require(buffer.floatChannelData)
        for channel in 0..<2 {
            for frame in 0..<Int(frames) { data[channel][frame] = rampValue(frame, frames: Int(frames)) }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        return url
    }

    static func rampValue(_ frame: Int, frames: Int) -> Float {
        0.05 + 0.9 * Float(frame) / Float(frames)
    }

    /// Real-time tests play through the default output device, so they only run where there is one, and never in
    /// CI (`SMP_CI=1`): hosted runners have no audio hardware. The offline-rendering engine tests always run.
    static var realTimeTestsEnabled: Bool {
        !TestEnvironment.isCI && hasOutputDevice // CI first, so CI never touches the device
    }

    static var hasOutputDevice: Bool {
        let engine = AVAudioEngine()
        let format = withExtendedLifetime(engine) { engine.outputNode.outputFormat(forBus: 0) }
        return format.channelCount > 0 && format.sampleRate > 0
    }
}

/// Polls `condition` on the main actor until it holds or `timeout` passes.
@MainActor
func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return true
}

/// Lets already-enqueued main-actor work (e.g. completion hops) run.
@MainActor
func settle() async {
    try? await Task.sleep(for: .milliseconds(50))
}

extension AudioEngine {
    /// Loops with one region (most engine tests): its plays and pauses, then the rest of the item.
    func setLoopRegion(_ region: LoopRegion?) {
        setLoops(region.map { LoopSequence(regions: [$0], index: 0) })
    }
}
