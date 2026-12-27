import AVFoundation

extension WaveformDecoder {
    /// Frames per `AVAudioFile` read: about 0.7 s at 44.1 kHz, a few milliseconds of decoding, so partial results
    /// and cancellation stay as prompt as with AVAssetReader's buffers.
    static let audioFileChunkFrames: AVAudioFrameCount = 32_768

    /// Decodes `file` (opened for reading, with frames) with AVAudioFile, the way the playback engine reads it:
    /// chunks of deinterleaved Float32 at the file's own rate, mixed down by the accumulator. Same frame limit,
    /// partial results and cancellation checks as the AVAssetReader path.
    func decode(
        _ file: AVAudioFile, name: String, onPartial: ((WaveformPeaks, Double) -> Void)?
    ) throws(WaveformError) -> WaveformPeaks {
        let format = file.processingFormat
        let (length, channels, sampleRate) = (Int(file.length), Int(format.channelCount), format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.audioFileChunkFrames) else {
            throw .unsupportedFormat
        }
        // AVAudioFile reports the end of the data and damage alike (a read that fails without an error), and its
        // length is an estimate for some formats (Ogg Vorbis ends 128 frames short): a read that fails or comes back
        // empty in the last 0.1 s is the end of the track; earlier, the file is damaged.
        let endTolerance = max(1, Int(sampleRate / 10))
        var accumulator = WaveformPeakAccumulator(bucketSize: levelZeroBucketSize(forFrameCount: length), frameLimit: length)
        var partials = WaveformPartialSender(firstDelay: firstPartialDelay, interval: partialInterval, onPartial: onPartial)
        while !cancellation.isCancelled, accumulator.frameCount < length {
            let wanted = AVAudioFrameCount(min(Int(Self.audioFileChunkFrames), length - accumulator.frameCount))
            var failure: (any Error)?
            do {
                try file.read(into: buffer, frameCount: wanted) // blocking-ok: analysis queue; decodes one chunk
            } catch {
                failure = error
            }
            guard failure == nil, buffer.frameLength > 0, let data = buffer.floatChannelData else {
                if accumulator.frameCount > 0, length - accumulator.frameCount <= endTolerance { break }
                Log.waveform.error("""
                    Decoding \(name, privacy: .public) with AVAudioFile failed after \(accumulator.frameCount) of \(length) frames: \
                    \(String(describing: failure), privacy: .public)
                    """)
                throw .unreadableFile
            }
            accumulator.append(deinterleaved: data, frames: Int(buffer.frameLength), channels: channels)
            partials.bufferDecoded(accumulator, sampleRate: sampleRate, expectedFrames: length)
            afterEachBuffer?(accumulator.frameCount)
        }
        guard !cancellation.isCancelled else { throw .cancelled }
        guard accumulator.frameCount > 0 else { throw .unreadableFile }
        accumulator.finish()
        return Self.peaks(of: accumulator, sampleRate: sampleRate, frameCount: accumulator.frameCount)
    }
}
