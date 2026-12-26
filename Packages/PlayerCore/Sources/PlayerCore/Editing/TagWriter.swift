import Foundation
import os

let tagWriterLog = Logger(subsystem: Log.subsystem, category: "tags")

/// Writes tag changes into audio files (MP3, FLAC, M4A/M4B) safely.
///
/// The original file is never modified in place. A complete new file is built in a temporary folder on the
/// same volume, the verbatim-copied audio is re-hashed, the new file is re-read with ``MetadataReader`` and
/// checked field by field (edited fields equal the request, everything else unchanged, duration within 0.05 s),
/// and only then atomically swapped in with `FileManager.replaceItemAt(_:withItemAt:)`. Its permissions, creation
/// date, extended attributes and Finder tags are kept. If the file changed while the new version was being built,
/// nothing is replaced and ``TagWriterError/fileChanged`` is thrown. On any failure the temporary file is deleted
/// and the original is left untouched.
///
/// See the format writers (`MP3TagWriter`, `FLACTagWriter`, `MP4TagWriter`) for what each format preserves.
public struct TagWriter: Sendable {
    /// Test hooks.
    struct Hooks: Sendable {
        /// Called after the new file was verified, right before the original is checked for changes and replaced.
        var beforeReplace: (@Sendable (_ original: URL, _ temporary: URL) async throws -> Void)?
    }

    /// Lower-cased file extensions ``TagWriter`` can edit.
    public static let editableExtensions: Set<String> = ["mp3", "flac", "m4a", "m4b", "opus", "ogg", "oga"]

    private let hooks: Hooks

    public init() {
        self.init(hooks: Hooks())
    }

    init(hooks: Hooks) {
        self.hooks = hooks
    }

    /// Whether files with this URL's extension can be edited (WAV, AIFF, CAF, Ogg, Opus and raw AAC can't).
    public static func canEdit(_ url: URL) -> Bool {
        TagFileFormat(url) != nil
    }

    /// Applies `edit` to the file at `url`. An empty edit returns without touching the file.
    ///
    /// Runs off the caller's actor. Symbolic links are followed; the link itself is kept.
    /// - Throws: ``TagWriterError``; the original file is unchanged whenever this throws.
    @concurrent
    public func write(_ edit: TagEdit, to url: URL) async throws(TagWriterError) {
        guard let format = TagFileFormat(url) else { throw .unsupportedFormat }
        let normalized = try NormalizedEdit(edit)
        guard !normalized.isEmpty else { return }
        do {
            try await write(normalized, format: format, to: URL(fileURLWithPath: url.realPath ?? url.path))
        } catch {
            let mapped = TagWriterError(error)
            tagWriterLog.error("Couldn’t write tags to \(url.lastPathComponent, privacy: .private): \(String(describing: error), privacy: .public)")
            throw mapped
        }
    }

    private func write(_ edit: NormalizedEdit, format: TagFileFormat, to url: URL) async throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { throw TagWriterError.failed("The file couldn’t be found.") }
        guard fileManager.isWritableFile(atPath: url.path),
              fileManager.isWritableFile(atPath: url.deletingLastPathComponent().path)
        else { throw TagWriterError.permissionDenied }

        let snapshot = try FileSnapshot(url)
        let reader = MetadataReader()
        let original: TrackMetadata
        do {
            original = try await reader.read(url)
        } catch {
            throw TagFormatError.corrupt("It couldn’t be read before editing")
        }

        let temporaryFolder = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fileManager.removeItem(at: temporaryFolder) }
        // Same name and extension: AVFoundation picks its parser by extension when verifying.
        let temporary = temporaryFolder.appending(path: url.lastPathComponent)

        let segments: [FileSegment]
        do {
            let source = try SourceFile(url: url)
            segments = try format.writer.plan(for: edit, source: source)
            let digest = try FileAssembler.write(segments, from: source, to: temporary)
            try FileAssembler.verifyCopies(of: segments, in: temporary, expected: digest)
        }
        try await TagWriteVerifier.verify(temporary, original: original, edit: edit, reader: reader)

        try Task.checkCancellation()
        try await hooks.beforeReplace?(url, temporary)
        guard try FileSnapshot(url).isSameVersion(as: snapshot) else { throw TagWriterError.fileChanged }
        try fileManager.setAttributes([.posixPermissions: Int(snapshot.permissions)], ofItemAtPath: temporary.path)
        let result = try fileManager.replaceItemAt(url, withItemAt: temporary) ?? url
        // `replaceItemAt` keeps the creation date, extended attributes and Finder tags but not the mode bits.
        try? fileManager.setAttributes([.posixPermissions: Int(snapshot.permissions)], ofItemAtPath: result.path)
        tagWriterLog.info("Wrote tags to \(url.lastPathComponent, privacy: .private)")
    }
}

/// The tag container of an editable file, chosen by extension.
enum TagFileFormat: Sendable {
    case mp3, flac, mp4, ogg

    init?(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "mp3": self = .mp3
        case "flac": self = .flac
        case "m4a", "m4b": self = .mp4
        case "opus", "ogg", "oga": self = .ogg
        default: return nil
        }
    }

    var writer: any TagFormatWriter {
        switch self {
        case .mp3: MP3TagWriter()
        case .flac: FLACTagWriter()
        case .mp4: MP4TagWriter()
        case .ogg: OggTagWriter()
        }
    }
}
