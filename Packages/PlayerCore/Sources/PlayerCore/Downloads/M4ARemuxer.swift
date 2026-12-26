@preconcurrency import AVFoundation
import DownloadCore
import Foundation

/// Rewrites YouTube's fragmented (DASH) AAC download as a standard, non-fragmented `.m4a` without re-encoding, so
/// ``TagWriter`` can edit it like any other file. Uses `AVAssetExportSession` passthrough, falling back to an
/// `AVAssetReader`/`AVAssetWriter` sample copy.
public enum M4ARemuxer {
    /// Allowed difference between the file's duration and the duration YouTube reported.
    public static let durationTolerance: TimeInterval = 1

    /// Remuxes `source` to `destination` (which must not exist).
    public static func remux(_ source: URL, to destination: URL) async throws(DownloadError) {
        let primary: String
        do {
            try await exportPassthrough(source, to: destination)
            return
        } catch {
            primary = String(describing: error)
            try? FileManager.default.removeItem(at: destination)
        }
        do {
            try await copySamples(source, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw DownloadError(.processingFailed, details: DownloadError.Details(note: "Remux failed. Export: \(primary). Copy: \(error)"))
        }
    }

    /// Checks the remuxed file is playable audio whose duration matches `expected` (±1 s). Returns the duration.
    @discardableResult
    public static func validate(_ url: URL, expectedDuration expected: TimeInterval?) async throws(DownloadError) -> TimeInterval {
        let asset = AVURLAsset(url: url)
        do {
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            let seconds = duration.seconds
            guard playable, !tracks.isEmpty, seconds.isFinite, seconds > 0 else {
                throw DownloadError(.processingFailed, details: DownloadError.Details(note: "The converted file has no playable audio."))
            }
            if let expected, expected > 0, abs(seconds - expected) > durationTolerance {
                throw DownloadError(.processingFailed, details: DownloadError.Details(
                    note: "Duration mismatch: the file is \(Int(seconds)) s, YouTube reported \(Int(expected)) s."))
            }
            return seconds
        } catch let error as DownloadError {
            throw error
        } catch {
            throw DownloadError(.processingFailed, details: DownloadError.Details(note: "The converted file couldn’t be read: \(error.localizedDescription)"))
        }
    }

    private static func exportPassthrough(_ source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw DownloadError(.processingFailed, details: .init(note: "No passthrough export session"))
        }
        session.shouldOptimizeForNetworkUse = true
        try await session.export(to: destination, as: .m4a)
    }

    /// Copies the compressed audio samples into a new MP4 container.
    private static func copySamples(_ source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw DownloadError(.processingFailed, details: .init(note: "No audio track"))
        }
        let formats = try await track.load(.formatDescriptions)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: formats.first)
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error ?? DownloadError(.processingFailed)
        }
        writer.startSession(atSourceTime: .zero)
        let pump = SamplePump(reader: reader, output: output, input: input)
        await pump.run()
        if reader.status == .failed { throw reader.error ?? DownloadError(.processingFailed) }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? DownloadError(.processingFailed) }
    }
}

/// Feeds reader samples to the writer input on AVFoundation's callback queue.
private final class SamplePump: @unchecked Sendable {
    // Safe: the reader, output, input and `finished` are only touched on `queue` (requestMediaDataWhenReady's queue)
    // after `run` starts, and the continuation is resumed exactly once there.
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let input: AVAssetWriterInput
    private let queue = DispatchQueue(label: "dev.simplemusicplayer.remux")
    private var finished = false

    init(reader: AVAssetReader, output: AVAssetReaderTrackOutput, input: AVAssetWriterInput) {
        self.reader = reader; self.output = output; self.input = input
    }

    func run() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) { [self] in
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    // nil means the end of the samples, or a reader failure (checked by the caller).
                    guard let buffer = output.copyNextSampleBuffer(), input.append(buffer) else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }
}
