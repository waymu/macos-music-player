import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import PlayerCore

/// Audio files synthesized for waveform tests (no ffmpeg), written on a dispatch queue: big files take a while,
/// and that work must not hold the one cooperative thread of the strict-pool run.
enum WaveformTestAudio {
    enum Format {
        /// 32-bit float CAF: exact sample values, including beyond ±1.
        case floatCAF
        /// 16-bit WAV.
        case int16WAV
        /// 16-bit big-endian AIFF (also written as AIFC with an `aifc` extension).
        case int16AIFF
        /// AAC in M4A (encoded by AudioToolbox).
        case aac
        /// FLAC (encoded by AudioToolbox).
        case flac

        var fileExtension: String {
            switch self {
            case .floatCAF: "caf"
            case .int16WAV: "wav"
            case .int16AIFF: "aif"
            case .aac: "m4a"
            case .flac: "flac"
            }
        }

        func settings(sampleRate: Double, channels: Int) -> [String: Any] {
            var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
            switch self {
            case .floatCAF:
                settings[AVFormatIDKey] = kAudioFormatLinearPCM
                settings[AVLinearPCMBitDepthKey] = 32
                settings[AVLinearPCMIsFloatKey] = true
                settings[AVLinearPCMIsNonInterleaved] = false
                settings[AVLinearPCMIsBigEndianKey] = false
            case .int16WAV, .int16AIFF:
                settings[AVFormatIDKey] = kAudioFormatLinearPCM
                settings[AVLinearPCMBitDepthKey] = 16
                settings[AVLinearPCMIsFloatKey] = false
                settings[AVLinearPCMIsNonInterleaved] = false
                settings[AVLinearPCMIsBigEndianKey] = self == .int16AIFF
            case .aac:
                settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
                settings[AVEncoderBitRateKey] = 64_000 * channels
            case .flac:
                settings[AVFormatIDKey] = kAudioFormatFLAC
            }
            return settings
        }
    }

    /// Writes `frames` frames; `sample(channel, frame)` gives each value. Written in chunks, so memory stays small.
    static func write(
        to url: URL, format: Format = .floatCAF, sampleRate: Double = 44_100, channels: Int = 1, frames: Int,
        sample: @escaping @Sendable (_ channel: Int, _ frame: Int) -> Float
    ) async throws -> URL {
        try await offPool {
            try writeBlocking(to: url, format: format, sampleRate: sampleRate, channels: channels, frames: frames) { data, start, count in
                for channel in 0..<channels {
                    for index in 0..<count {
                        data[channel][index] = sample(channel, start + index)
                    }
                }
            }
        }
    }

    /// Writes `frames` frames repeating `period` (one array per channel, all the same length): fast for long files.
    static func write(
        to url: URL, format: Format = .floatCAF, sampleRate: Double = 44_100, frames: Int, repeating period: [[Float]]
    ) async throws -> URL {
        try await offPool {
            try writeBlocking(to: url, format: format, sampleRate: sampleRate, channels: period.count, frames: frames) { data, start, count in
                for (channel, values) in period.enumerated() {
                    var written = 0
                    while written < count {
                        let offset = (start + written) % values.count
                        let run = min(values.count - offset, count - written)
                        values.withUnsafeBufferPointer { data[channel].advanced(by: written).update(from: $0.baseAddress! + offset, count: run) }
                        written += run
                    }
                }
            }
        }
    }

    private static func offPool<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    /// `fill(channelData, firstFrame, frameCount)` writes each chunk's samples.
    private static func writeBlocking(
        to url: URL, format: Format, sampleRate: Double, channels: Int, frames: Int,
        fill: (UnsafePointer<UnsafeMutablePointer<Float>>, Int, Int) -> Void
    ) throws -> URL {
        // Plain errors, not #require: this runs on a dispatch queue, outside the test's task.
        let processing: AVAudioFormat
        if channels <= 2 {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels))
            else { throw SynthesisError.format }
            processing = format
        } else {
            let tag = channels == 6 ? kAudioChannelLayoutTag_MPEG_5_1_A : kAudioChannelLayoutTag_DiscreteInOrder | AudioChannelLayoutTag(channels)
            guard let layout = AVAudioChannelLayout(layoutTag: tag) else { throw SynthesisError.format }
            processing = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: layout)
        }
        var settings = format.settings(sampleRate: sampleRate, channels: channels)
        if channels > 2, let layout = processing.channelLayout {
            settings[AVChannelLayoutKey] = Data(bytes: layout.layout, count: MemoryLayout<AudioChannelLayout>.size)
        }
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        // WAV can't go below 8 kHz: AVAudioFile silently writes 8 kHz, which would mislabel every frame.
        guard file.fileFormat.sampleRate == sampleRate else { throw SynthesisError.sampleRate(file.fileFormat.sampleRate) }
        let chunk = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: AVAudioFrameCount(chunk)),
              let data = buffer.floatChannelData
        else { throw SynthesisError.format }
        var written = 0
        while written < frames {
            let count = min(chunk, frames - written)
            fill(data, written, count)
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer) // blocking-ok: test helper on a dispatch queue
            written += count
        }
        return url
    }

    enum SynthesisError: Error {
        case format, sampleRate(Double)
    }

    /// A sine of `frequency` Hz with peak `amplitude`.
    static func sine(frequency: Double, amplitude: Float, sampleRate: Double = 44_100) -> @Sendable (Int, Int) -> Float {
        let step = 2 * Double.pi * frequency / sampleRate
        return { _, frame in amplitude * Float(sin(step * Double(frame))) }
    }
}

extension TemporaryFolder {
    /// A file in this folder.
    func file(_ name: String) -> URL { url.appending(path: name) }

    /// A waveform cache directory in this folder (created on the cache's first write).
    var cacheDirectory: URL { url.appending(path: "Waveforms", directoryHint: .isDirectory) }
}

/// Values handed from a dispatch queue (analyzer hooks) to a test.
final class Recorder<Value: Sendable>: Sendable {
    private let storage = Mutex<[Value]>([])

    func record(_ value: Value) {
        storage.withLock { $0.append(value) }
    }

    var values: [Value] { storage.withLock { $0 } }
}

/// Holds an analyzer's queue inside its after-each-buffer hook until the test opens it, so a test can act at a
/// known point of a decode, however busy the machine is.
final class DecodeGate: Sendable {
    private let semaphore = DispatchSemaphore(value: 0) // blocking-ok: waited on only in the hook, on the analyzer's queue
    private let calls = Atomic<Int>(0)
    private let (started, startedContinuation) = AsyncStream.makeStream(of: Void.self)

    /// Calls after ``open()``.
    let callsAfterOpening = Atomic<Int>(0)
    private let isOpen = Atomic<Bool>(false)

    /// The hook: the first call waits for ``open()``.
    func hook(_: Int) {
        if isOpen.load(ordering: .sequentiallyConsistent) {
            callsAfterOpening.add(1, ordering: .sequentiallyConsistent)
        }
        guard calls.add(1, ordering: .sequentiallyConsistent).newValue == 1 else { return }
        startedContinuation.yield()
        semaphore.wait() // blocking-ok: runs on the analyzer's dispatch queue, never on the cooperative pool
    }

    /// Returns once the decode is held at its first buffer.
    func waitUntilHeld() async {
        for await _ in started { return }
    }

    func open() {
        isOpen.store(true, ordering: .sequentiallyConsistent)
        semaphore.signal()
    }
}

extension WaveformAnalyzer {
    /// An analyzer for tests: partial updates after every buffer unless an interval is given (the first one then
    /// comes after the shorter of 30 ms and the interval, unless `firstPartialDelay` says otherwise).
    static func testing(
        cache: WaveformCache? = nil, bucketSize: Int = WaveformPeaks.defaultBucketSize,
        maximumBucketCount: Int = WaveformPeaks.maximumBucketCount, partialInterval: Duration = .zero,
        firstPartialDelay: Duration? = nil, alwaysUsesAudioFile: Bool = false
    ) -> WaveformAnalyzer {
        var analyzer = WaveformAnalyzer(
            cache: cache, bucketSize: bucketSize, maximumBucketCount: maximumBucketCount, partialInterval: partialInterval,
            firstPartialDelay: firstPartialDelay
        )
        analyzer.alwaysUsesAudioFile = alwaysUsesAudioFile
        return analyzer
    }
}

/// Every update of a stream, in order.
func collect(_ stream: AsyncThrowingStream<WaveformUpdate, any Error>) async throws -> [WaveformUpdate] {
    var updates: [WaveformUpdate] = []
    for try await update in stream {
        updates.append(update)
    }
    return updates
}

extension WaveformUpdate {
    var peaks: WaveformPeaks {
        switch self {
        case .partial(let peaks, _), .complete(let peaks): peaks
        }
    }

    var isComplete: Bool {
        if case .complete = self { return true }
        return false
    }
}

extension WaveformLevel {
    /// Normalized peaks of every bucket.
    var peaks: [WaveformPeak] { (0..<count).map { self[$0] } }
}
