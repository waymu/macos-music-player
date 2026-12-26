import Foundation

/// Why ``TagWriter`` couldn't save tag changes. The original file is unchanged in every case.
public enum TagWriterError: LocalizedError, Equatable, Sendable {
    /// The file type can't be edited (WAV, AIFF, CAF, Ogg, Opus, …) or uses an unsupported variant.
    case unsupportedFormat
    /// The file, its folder or its volume isn't writable.
    case permissionDenied
    /// Another app changed the file while the new version was being prepared.
    case fileChanged
    /// Anything else (damaged file, verification failure, disk full, …), with a user-presentable reason.
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "This file format doesn’t support editing tags."
        case .permissionDenied: "You don’t have permission to change this file."
        case .fileChanged: "The file was changed by another app while saving. Try again."
        case let .failed(reason): reason
        }
    }

    /// Maps any error thrown while writing to a ``TagWriterError``.
    init(_ error: any Error) {
        switch error {
        case let error as TagWriterError:
            self = error
        case let TagFormatError.unsupported(detail):
            tagWriterLog.notice("Unsupported tag variant: \(detail, privacy: .public)")
            self = .unsupportedFormat
        case let TagFormatError.corrupt(detail):
            self = .failed("The file appears to be damaged, so its tags weren’t changed. (\(detail))")
        case is CancellationError:
            self = .failed("Saving was cancelled.")
        default:
            self = Self.fromSystemError(error as NSError)
        }
    }

    private static func fromSystemError(_ error: NSError) -> TagWriterError {
        if error.domain == NSCocoaErrorDomain {
            switch CocoaError.Code(rawValue: error.code) {
            case .fileWriteNoPermission, .fileReadNoPermission, .fileWriteVolumeReadOnly:
                return .permissionDenied
            case .fileWriteOutOfSpace:
                return .failed("There isn’t enough free disk space to save the changes.")
            case .fileNoSuchFile, .fileReadNoSuchFile:
                return .failed("The file couldn’t be found.")
            default:
                break
            }
        }
        if error.domain == NSPOSIXErrorDomain {
            switch Int32(error.code) {
            case EACCES, EPERM, EROFS: return .permissionDenied
            case ENOSPC, EDQUOT: return .failed("There isn’t enough free disk space to save the changes.")
            case ENOENT: return .failed("The file couldn’t be found.")
            default: break
            }
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            let mapped = fromSystemError(underlying)
            if case .failed = mapped {} else { return mapped }
        }
        return .failed(error.localizedDescription)
    }
}
