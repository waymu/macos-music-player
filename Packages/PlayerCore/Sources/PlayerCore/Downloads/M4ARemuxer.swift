@preconcurrency import AVFoundation
import DownloadCore
import Foundation

/// Rewrites YouTube's fragmented (DASH) AAC download as a standard, non-fragmented `.m4a` without re-encoding, so
/// ``TagWriter`` can edit it like any other file: `AVAssetExportSession` passthrough. (A reader/writer fallback was
/// dropped: the export handled every real download, and a sample pump adds a hang risk for no gain.)
public enum M4ARemuxer {
    /// Allowed difference between the file's duration and the duration YouTube reported (which is rounded): 2 s or 2 %.
    public static func durationTolerance(for expected: TimeInterval) -> TimeInterval {
        max(2, expected * 0.02)
    }

    /// Remuxes `source` to `destination` (which must not exist).
    public static func remux(_ source: URL, to destination: URL) async throws(DownloadError) {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw DownloadError(.processingFailed, details: .init(note: "No passthrough export session for this file"))
        }
        session.shouldOptimizeForNetworkUse = true
        do {
            try await session.export(to: destination, as: .m4a)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            let nsError = error as NSError
            let diskFull = (nsError.domain == AVFoundationErrorDomain && nsError.code == AVError.Code.diskFull.rawValue)
                || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOSPC))
            throw DownloadError(diskFull ? .diskFull : .processingFailed, details: .init(note: "Remux failed: \(error)"))
        }
    }

    /// Checks the remuxed file is playable audio whose duration matches `expected` (see ``durationTolerance(for:)``).
    /// Returns the duration.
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
            if let expected, expected > 0, abs(seconds - expected) > durationTolerance(for: expected) {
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
}
