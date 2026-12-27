import Accelerate
import AVFoundation

/// A short stretch of a track's mono mix, decoded on demand by ``WaveformAnalyzer/samples(of:in:)``: for snapping
/// to zero crossings, or drawing single samples when zoomed in past the peaks.
///
/// Frames are the playback engine's (both read the file with `AVAudioFile`), so a time snapped here lands on
/// exactly the frame the engine loops at.
public struct WaveformSamples: Equatable, Sendable {
    public let sampleRate: Double
    /// Frame index of the first value in the track.
    public let startFrame: Int
    /// Mono samples (the average of all channels), nominally -1...1.
    public let values: [Float]

    public init(sampleRate: Double, startFrame: Int, values: [Float]) {
        self.sampleRate = sampleRate
        self.startFrame = startFrame
        self.values = values
    }

    public var startTime: TimeInterval { sampleRate > 0 ? Double(startFrame) / sampleRate : 0 }
    public var endTime: TimeInterval { sampleRate > 0 ? Double(startFrame + values.count) / sampleRate : 0 }

    /// The time of the frame at the zero crossing nearest to `time`, at most `window` seconds away, or `nil` if
    /// there's none in these samples.
    ///
    /// A crossing is a sample that is exactly 0, or a sign change between neighbours, of which the one closer
    /// to 0 is taken. The result is a whole frame (`frame / sampleRate`), which the engine plays exactly.
    public func nearestZeroCrossing(to time: TimeInterval, within window: TimeInterval) -> TimeInterval? {
        guard sampleRate > 0, time.isFinite, window.isFinite, window >= 0, !values.isEmpty else { return nil }
        let target = (time * sampleRate).rounded()
        let reach = (window * sampleRate).rounded()
        let lower = max(Double(startFrame), target - reach)
        let upper = min(Double(startFrame + values.count - 1), target + reach)
        guard lower <= upper else { return nil }
        let center = Int(target)
        var best: Int?
        func consider(_ frame: Int) {
            guard Double(frame) >= lower, Double(frame) <= upper else { return }
            if let current = best, abs(current - center) <= abs(frame - center) { return }
            best = frame
        }
        for index in (Int(lower) - startFrame)...(Int(upper) - startFrame) {
            let value = values[index]
            if value == 0 {
                consider(startFrame + index)
            } else if index + 1 < values.count, (value < 0) != (values[index + 1] < 0), values[index + 1] != 0 {
                consider(startFrame + (abs(value) <= abs(values[index + 1]) ? index : index + 1))
            }
        }
        return best.map { Double($0) / sampleRate }
    }
}

extension WaveformAnalyzer {
    /// The longest stretch ``samples(of:in:)`` decodes at once.
    public static let maximumSampleDuration: TimeInterval = 10

    /// Decodes the mono mix of `url` between two times (clamped to the track and to ``maximumSampleDuration``),
    /// on a dispatch queue of its own: it doesn't wait for a running analysis.
    public func samples(of url: URL, in range: ClosedRange<TimeInterval>) async throws(WaveformError) -> WaveformSamples {
        try await sampleQueue.perform { () throws(WaveformError) -> WaveformSamples in
            try Self.readSamples(of: url, from: range.lowerBound, to: range.upperBound)
        }
    }

    /// `time` moved to the nearest zero crossing of the mono mix of `url` within `window` seconds, or unchanged
    /// if there's none (e.g. in a bass-heavy or DC-offset passage). For loop edges: a loop that starts and ends
    /// at zero crossings repeats without clicks.
    public func zeroCrossing(near time: TimeInterval, in url: URL, within window: TimeInterval = 0.01) async throws(WaveformError) -> TimeInterval {
        guard time.isFinite, window.isFinite, window >= 0 else { return time }
        let margin = 2 / 8_000.0 // a frame or two at any sample rate
        let samples = try await samples(of: url, in: (time - window - margin)...(time + window + margin))
        return samples.nearestZeroCrossing(to: time, within: window) ?? time
    }

    /// Blocking: runs on `sampleQueue`.
    private static func readSamples(of url: URL, from start: TimeInterval, to end: TimeInterval) throws(WaveformError) -> WaveformSamples {
        guard FileStamp(contentsOf: url) != nil else { throw .fileNotFound } // blocking-ok: sample queue
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url) // blocking-ok: sample queue
        } catch {
            Log.waveform.error("Can't open \(url.lastPathComponent, privacy: .public) for samples: \(error, privacy: .public)")
            throw WaveformError.from(audioFile: error)
        }
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        guard file.length > 0, sampleRate > 0, format.channelCount > 0 else { throw .unreadableFile }
        guard start.isFinite, end.isFinite, end >= start else { return WaveformSamples(sampleRate: sampleRate, startFrame: 0, values: []) }
        let length = Double(file.length)
        // Frame positions stay below the length: AVAudioFile raises an exception (a crash) for a seek past the end.
        let first = (start * sampleRate).rounded(.down).clamped(to: 0...(length - 1))
        let last = (end * sampleRate).rounded(.up).clamped(to: first...length)
        let count = Int(min(last - first, maximumSampleDuration * sampleRate))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            return WaveformSamples(sampleRate: sampleRate, startFrame: Int(first), values: [])
        }
        do {
            file.framePosition = AVAudioFramePosition(first)
            try file.read(into: buffer, frameCount: AVAudioFrameCount(count)) // blocking-ok: sample queue
        } catch {
            Log.waveform.error("Can't read samples of \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            throw .unreadableFile
        }
        return WaveformSamples(sampleRate: sampleRate, startFrame: Int(first), values: monoMix(of: buffer))
    }

    /// The average of the buffer's (deinterleaved Float32) channels.
    private static func monoMix(of buffer: AVAudioPCMBuffer) -> [Float] {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, let data = buffer.floatChannelData else { return [] }
        var mix = Array(UnsafeBufferPointer(start: data[0], count: frames))
        guard channels > 1 else { return mix }
        mix.withUnsafeMutableBufferPointer { buffer in
            guard let output = buffer.baseAddress else { return }
            let length = vDSP_Length(frames)
            for channel in 1..<channels {
                vDSP_vadd(output, 1, data[channel], 1, output, 1, length)
            }
            var scale = 1 / Float(channels)
            vDSP_vsmul(output, 1, &scale, output, 1, length)
        }
        return mix
    }
}
