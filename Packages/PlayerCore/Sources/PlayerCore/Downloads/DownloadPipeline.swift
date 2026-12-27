import DownloadCore
import DownloadMetadata
import Foundation
/// Runs one ``DownloadRequest`` end to end (brief §5 job pipeline): info → download into a staging folder → remux →
/// validate → tags and artwork on the staged file → copy into the destination under a hidden temporary name →
/// rename. Partial files never appear in a watched folder, nothing is overwritten, and staging is always cleaned up.
public struct DownloadPipeline: Sendable {
    /// Info older than this is fetched again (YouTube's stream links expire after a few hours).
    public static let infoLifetime: TimeInterval = 60 * 60

    public let engine: any DownloadEngine
    /// Parent of the per-job staging folders (in the app's container).
    public let stagingRoot: URL
    /// Downloads artwork bytes (any image format); `nil` on failure.
    public let fetchArtwork: @Sendable (URL) async -> Data?

    public init(engine: any DownloadEngine, stagingRoot: URL, fetchArtwork: @escaping @Sendable (URL) async -> Data?) {
        self.engine = engine
        self.stagingRoot = stagingRoot
        self.fetchArtwork = fetchArtwork
    }

    /// Runs the job, reporting phases. Returns the saved file. Throws ``DownloadError`` (``DownloadError/cancelled`` when
    /// the task is cancelled).
    public func run(_ request: DownloadRequest, phase: @escaping @Sendable (DownloadPhase) -> Void) async throws(DownloadError) -> URL {
        let staging = stagingRoot.appending(path: request.id.uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: staging) }
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            throw DownloadError(.diskFull, details: .init(url: request.url, note: error.localizedDescription))
        }
        // A fresh id per attempt: a cancel that arrives late for one attempt can never hit a retry.
        let jobID = UUID().uuidString

        let started = ContinuousClock.now
        var mark = started
        func lap(_ step: String) {
            let now = ContinuousClock.now
            Log.downloads.notice("Job \(request.id, privacy: .public): \(step, privacy: .public) took \((now - mark).components.seconds, privacy: .public) s")
            mark = now
        }
        Log.downloads.notice("Job \(request.id, privacy: .public) started as service job \(jobID, privacy: .public) (\(request.infoJSON == nil ? "fetching info" : "info from the sheet", privacy: .public))")
        phase(.preparing)
        var infoJSON = request.infoJSON
        if infoJSON == nil || Date.now.timeIntervalSince(request.infoFetchedAt ?? .distantPast) > Self.infoLifetime {
            infoJSON = try await engine.fetchInfo(jobID: jobID, url: request.url, playlist: false)
        }
        guard let infoJSON, let info = try? VideoInfo.decode(infoJSON) else {
            throw DownloadError(.unknown, title: String(localized: "The Video Info Couldn’t Be Read"), details: .init(url: request.url))
        }
        if info.isLiveOrUpcoming { throw DownloadError(.liveOrUpcoming, details: .init(url: request.url)) }
        if info.lacksCompatibleFormat { throw DownloadError(.noCompatibleFormat, details: .init(url: request.url)) }
        try checkCancellation()

        var tags = request.tags
        let inferred = MetadataInference.infer(from: info, music: request.isMusicLink)
        if request.infersItemTags {
            tags.title = tags.title ?? inferred.title
            tags.artist = tags.artist ?? inferred.artist
            tags.album = tags.album ?? inferred.album
            tags.albumArtist = tags.albumArtist ?? inferred.albumArtist
            tags.year = tags.year ?? inferred.year
            tags.trackNumber = tags.trackNumber ?? inferred.trackNumber
            tags.discNumber = tags.discNumber ?? inferred.discNumber
            tags.genres = tags.genres.isEmpty ? inferred.genres : tags.genres
        }
        tags.comment = tags.comment ?? inferred.comment
        var artwork = request.artwork
        if artwork == nil, request.fetchesArtwork {
            artwork = await bestArtwork(inferred.artworkURLs)
        }

        lap("info")
        phase(.downloading(nil))
        let handle = try await engine.download(jobID: jobID, infoJSON: infoJSON) { phase(.downloading($0)) }
        let raw = staging.appending(path: "download.m4a")
        try copy(handle, to: raw, url: request.url)
        try checkCancellation()

        lap("download")
        phase(.processing)
        let remuxed = staging.appending(path: "song.m4a")
        try await M4ARemuxer.remux(raw, to: remuxed)
        try? FileManager.default.removeItem(at: raw)
        try await M4ARemuxer.validate(remuxed, expectedDuration: info.duration)
        var edit = tags.edit
        if let artwork { edit.artwork = .replace(artwork) }
        do {
            try await TagWriter().write(edit, to: remuxed)
        } catch {
            throw DownloadError(.processingFailed, detail: error.localizedDescription, details: .init(url: request.url, note: "Tagging failed: \(error)"))
        }
        try checkCancellation()

        lap("remux and tags")
        phase(.saving)
        let saved = try save(remuxed, tags: tags, to: request.destination, url: request.url)
        Log.downloads.notice("Job \(request.id, privacy: .public) finished in \((ContinuousClock.now - started).components.seconds, privacy: .public) s: saved \(saved.lastPathComponent, privacy: .public)")
        return saved
    }

    // MARK: Steps

    private func checkCancellation() throws(DownloadError) {
        if Task.isCancelled { throw .cancelled }
    }

    /// The first artwork candidate that downloads and decodes, as square JPEG.
    private func bestArtwork(_ candidates: [URL]) async -> Data? {
        for url in candidates.prefix(4) {
            if Task.isCancelled { return nil }
            if let data = await fetchArtwork(url), let square = ArtworkCropper.squareJPEG(from: data) { return square }
        }
        return nil
    }

    private func copy(_ handle: FileHandle, to destination: URL, url: String) throws(DownloadError) {
        do {
            defer { try? handle.close() }
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                try output.write(contentsOf: chunk)
            }
        } catch {
            throw DownloadError(Self.isDiskFull(error) ? .diskFull : .processingFailed, details: .init(url: url, note: "Receiving the file failed: \(error)"))
        }
    }

    private func save(_ file: URL, tags: DownloadTags, to destination: DownloadRequest.Destination, url: String) throws(DownloadError) -> URL {
        let folder: URL
        var stopAccess = false
        switch destination {
        case .url(let url):
            folder = url
        case .bookmark(let bookmark):
            var stale = false
            // Never mount a volume or show UI from here (a pool thread): an unavailable folder is an error to show.
            guard let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutMounting, .withoutUI], bookmarkDataIsStale: &stale) else {
                throw DownloadError(.folderUnavailable, details: .init(url: url, note: "The folder bookmark couldn’t be resolved."))
            }
            folder = resolved
            stopAccess = resolved.startAccessingSecurityScopedResource()
        }
        defer { if stopAccess { folder.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw DownloadError(.folderUnavailable, detail: "(\(folder.lastPathComponent))", details: .init(url: url, note: folder.path))
        }
        let name = FilenameSanitizer.baseName(artist: tags.artist, title: tags.title)
        let temporary = folder.appending(path: ".\(UUID().uuidString).smp-download", directoryHint: .notDirectory)
        do {
            try FileManager.default.copyItem(at: file, to: temporary)
            // Pick the name only now, so a file saved meanwhile is never overwritten (moveItem fails if it exists).
            for _ in 0..<5 {
                let final = FilenameSanitizer.uniqueURL(in: folder, baseName: name)
                do {
                    try FileManager.default.moveItem(at: temporary, to: final)
                    return final
                } catch CocoaError.fileWriteFileExists {
                    continue
                }
            }
            throw CocoaError(.fileWriteFileExists)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            let kind: DownloadError.Kind = Self.isDiskFull(error) ? .diskFull : Self.isPermission(error) ? .folderUnavailable : .processingFailed
            throw DownloadError(kind, details: .init(url: url, note: "Saving failed: \(error)"))
        }
    }

    static func isDiskFull(_ error: any Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileWriteOutOfSpaceError { return true }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(ENOSPC) || nsError.code == Int(EDQUOT) { return true }
        return (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).map(isDiskFull) ?? false
    }

    static func isPermission(_ error: any Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileReadNoPermissionError, NSFileWriteVolumeReadOnlyError].contains(nsError.code) { return true }
        if nsError.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM), Int(EROFS)].contains(nsError.code) { return true }
        return (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).map(isPermission) ?? false
    }

    /// Removes hidden partial saves (`.<UUID>.smp-download`, see ``save``) older than an hour from `folders` (top level).
    public static func sweepPartialSaves(in folders: [URL]) {
        for folder in folders {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: []
            ) else { continue }
            for entry in entries where entry.lastPathComponent.hasPrefix(".") && entry.pathExtension == "smp-download" {
                let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if Date.now.timeIntervalSince(modified) > 3600 { try? FileManager.default.removeItem(at: entry) }
            }
        }
    }

    /// Removes staging folders left by a crash or force quit (called at launch).
    public static func sweepStaging(_ root: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for entry in entries { try? FileManager.default.removeItem(at: entry) }
    }
}
