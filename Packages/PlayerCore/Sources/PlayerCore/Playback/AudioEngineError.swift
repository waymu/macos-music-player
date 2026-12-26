import AVFoundation

/// Errors thrown by ``AudioEngine``. Messages are suitable for showing in the UI.
public enum AudioEngineError: LocalizedError, Equatable {
    /// The file doesn't exist (moved, deleted or on an unmounted volume).
    case fileNotFound(URL)
    /// The file isn't in an audio format the system can decode.
    case unsupportedFormat(URL)
    /// The file exists but couldn't be read: damaged, empty, or not readable by the app.
    case unreadableFile(URL)
    /// The audio output couldn't be started (e.g. no output device available).
    case outputUnavailable

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let url): String(localized: "“\(url.lastPathComponent)” couldn’t be found.")
        case .unsupportedFormat(let url): String(localized: "“\(url.lastPathComponent)” isn’t in a supported audio format.")
        case .unreadableFile(let url): String(localized: "“\(url.lastPathComponent)” couldn’t be read.")
        case .outputUnavailable: String(localized: "Audio output isn’t available.")
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .fileNotFound: String(localized: "The file may have been moved, renamed or deleted.")
        case .unsupportedFormat: String(localized: "Try converting it to MP3, AAC, ALAC, FLAC or WAV.")
        case .unreadableFile: String(localized: "The file may be damaged, or the app may not have permission to read it.")
        case .outputUnavailable: String(localized: "Check your sound output device in System Settings.")
        }
    }
}

extension AudioEngineError {
    /// Opens `url` for decoding, mapping failures to user-presentable errors.
    static func openFile(_ url: URL) throws(AudioEngineError) -> AVAudioFile {
        var isDirectory: ObjCBool = false
        guard url.isFileURL,
              FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else { throw .fileNotFound(url) }

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            let status = OSStatus(truncatingIfNeeded: (error as NSError).code)
            Log.playback.error("Can't open \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            switch status {
            case kAudioFileUnsupportedFileTypeError, kAudioFileUnsupportedDataFormatError,
                 kAudioConverterErr_FormatNotSupported, kExtAudioFileError_InvalidDataFormat:
                throw .unsupportedFormat(url)
            default:
                throw .unreadableFile(url)
            }
        }
        let format = file.processingFormat
        guard file.length > 0, format.sampleRate > 0, format.channelCount > 0 else {
            Log.playback.error("\(url.lastPathComponent, privacy: .public) has no audio frames")
            throw .unreadableFile(url)
        }
        return file
    }
}
