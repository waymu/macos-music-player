import AVFoundation

/// Why a waveform couldn't be made. Messages are suitable for showing in the UI (next to a flat placeholder).
///
/// The cases mirror ``AudioEngineError``, so the waveform and playback describe a bad file the same way.
public enum WaveformError: LocalizedError, Equatable, Sendable {
    /// The file doesn't exist (moved, deleted or on an unmounted volume).
    case fileNotFound
    /// The file isn't audio, has no audio track, or uses a format the system can't decode.
    case unsupportedFormat
    /// The file exists but couldn't be decoded: damaged, empty, or not readable by the app.
    case unreadableFile
    /// The work was cancelled before it finished.
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .fileNotFound: String(localized: "The waveform can’t be shown because the file couldn’t be found.")
        case .unsupportedFormat: String(localized: "The waveform can’t be shown for this audio format.")
        case .unreadableFile: String(localized: "The waveform can’t be shown because the file couldn’t be read.")
        case .cancelled: String(localized: "The waveform wasn’t loaded.")
        }
    }

    /// Maps an AVFoundation error: formats it can't open or decode are ``unsupportedFormat``, anything else
    /// (parse or decode failures, truncation) is ``unreadableFile``.
    static func from(avFoundation error: (any Error)?) -> WaveformError {
        guard let error = error as NSError?, error.domain == AVFoundationErrorDomain else { return .unreadableFile }
        switch AVError.Code(rawValue: error.code) {
        case .fileFormatNotRecognized, .decoderNotFound, .operationNotSupportedForAsset, .formatUnsupported,
             .failedToLoadMediaData:
            return .unsupportedFormat
        default:
            return .unreadableFile
        }
    }

    /// Maps an `AVAudioFile(forReading:)` error the way ``AudioEngineError`` does.
    static func from(audioFile error: any Error) -> WaveformError {
        switch OSStatus(truncatingIfNeeded: (error as NSError).code) {
        case kAudioFileUnsupportedFileTypeError, kAudioFileUnsupportedDataFormatError,
             kAudioConverterErr_FormatNotSupported, kExtAudioFileError_InvalidDataFormat:
            .unsupportedFormat
        default:
            .unreadableFile
        }
    }
}
