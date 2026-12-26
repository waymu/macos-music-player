import AVFoundation

/// Reads tags and audio properties from a local audio file using AVFoundation.
///
/// Supports ID3 (MP3/AIFF/WAV), iTunes MP4 atoms (M4A/M4B/AAC) and Vorbis comments (FLAC/Ogg/Opus).
/// Format-specific keys win over AVFoundation's `commonKey` mapping. Text is trimmed and empty values
/// become `nil`; the title is left `nil` for untagged files (the UI falls back to the file name).
public struct MetadataReader: Sendable {
    public init() {}

    /// Reads the metadata of the audio file at `url`.
    /// - Throws: ``MetadataReaderError`` if the file can't be opened or contains no audio.
    public func read(_ url: URL) async throws -> TrackMetadata {
        let asset = AVURLAsset(url: url)
        let items: [AVMetadataItem]
        let duration: CMTime
        let tracks: [AVAssetTrack]
        do {
            (items, duration, tracks) = try await asset.load(.metadata, .duration, .tracks)
        } catch {
            throw MetadataReaderError.unreadable(url, reason: error.localizedDescription)
        }
        guard let audioTrack = tracks.first(where: { $0.mediaType == .audio }) else {
            throw MetadataReaderError.noAudio(url)
        }
        let tags = await MetadataTags(items: items, includeArtworkData: false)
        var metadata = Self.metadata(from: tags)
        metadata.duration = Self.plausibleDuration(Self.seconds(duration)) ?? Self.plausibleDuration(Self.fallbackDuration(url)) ?? 0
        await Self.applyAudioProperties(of: audioTrack, url: url, to: &metadata)
        return metadata
    }

    /// The embedded artwork (raw JPEG/PNG bytes), preferring the front cover; `nil` if there is none.
    public func artworkData(_ url: URL) async throws -> Data? {
        let asset = AVURLAsset(url: url)
        let items: [AVMetadataItem]
        do {
            items = try await asset.load(.metadata)
        } catch {
            throw MetadataReaderError.unreadable(url, reason: error.localizedDescription)
        }
        return await MetadataTags(items: items, includeArtworkData: true).artworkData
    }

    // MARK: Tags

    static func metadata(from tags: MetadataTags) -> TrackMetadata {
        var metadata = TrackMetadata()
        metadata.title = tags.string(["id3/TIT2", "itsk/%A9nam", "vorb/TITLE"], common: .commonKeyTitle)
        metadata.artist = tags.string(["id3/TPE1", "itsk/%A9ART", "vorb/ARTIST"], common: .commonKeyArtist)
        metadata.album = tags.string(["id3/TALB", "itsk/%A9alb", "vorb/ALBUM"], common: .commonKeyAlbumName)
        metadata.albumArtist = tags.string(["id3/TPE2", "itsk/aART", "vorb/ALBUMARTIST", "vorb/ALBUM ARTIST", "vorb/ALBUM_ARTIST"])
            ?? tags.id3UserText { $0 == "album artist" || $0 == "albumartist" }
        metadata.genres = genres(from: tags)

        let track = numberPair(tags, id3: "id3/TRCK", mp4: "itsk/trkn", vorbis: "vorb/TRACKNUMBER",
                               vorbisTotals: ["vorb/TRACKTOTAL", "vorb/TOTALTRACKS"])
        (metadata.trackNumber, metadata.trackCount) = track
        let disc = numberPair(tags, id3: "id3/TPOS", mp4: "itsk/disk", vorbis: "vorb/DISCNUMBER",
                              vorbisTotals: ["vorb/DISCTOTAL", "vorb/TOTALDISCS"])
        (metadata.discNumber, metadata.discCount) = disc

        metadata.year = TagParsing.year(tags.string(
            ["id3/TDRC", "id3/TYER", "id3/TDRL", "id3/TDOR", "id3/TORY", "itsk/%A9day", "vorb/DATE", "vorb/YEAR"],
            common: .commonKeyCreationDate
        ))
        metadata.comment = comment(from: tags)
        metadata.lyrics = tags.string(["id3/USLT", "itsk/%A9lyr", "vorb/LYRICS", "vorb/UNSYNCEDLYRICS", "vorb/UNSYNCED LYRICS"])
            ?? tags.id3UserText(where: isLyricsDescription)
        metadata.hasArtwork = tags.hasArtwork
        return metadata
    }

    private static func genres(from tags: MetadataTags) -> [String] {
        var genres = TagParsing.genres(tags.strings(["id3/TCON"]), id3: true)
        genres += TagParsing.genres(tags.strings(["itsk/%A9gen", "vorb/GENRE"]))
        if genres.isEmpty {
            // MP4 predefined genre: a 16-bit ID3v1 index + 1.
            genres = tags.entries("itsk/gnre").compactMap { entry in
                (entry.number ?? entry.data.flatMap(TagParsing.bigEndianInteger)).flatMap(TagParsing.mp4PredefinedGenre)
            }
        }
        if genres.isEmpty, let common = tags.string([], common: .commonKeyType) {
            genres = TagParsing.genres([common], id3: true)
        }
        // De-duplicate across sources, keeping the first spelling.
        var seen = Set<String>()
        return genres.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func numberPair(
        _ tags: MetadataTags, id3: String, mp4: String, vorbis: String, vorbisTotals: [String]
    ) -> (Int?, Int?) {
        if let text = tags.string([id3]) { return TagParsing.numberPair(text) }
        if let data = tags.entries(mp4).lazy.compactMap(\.data).first { return TagParsing.numberPair(mp4Data: data) }
        if let text = tags.string([vorbis]) {
            let (number, total) = TagParsing.numberPair(text)
            return (number, total ?? TagParsing.numberPair(tags.string(vorbisTotals)).number)
        }
        return (nil, nil)
    }

    private static func comment(from tags: MetadataTags) -> String? {
        // iTunes stores technical data (iTunNORM, iTunSMPB, …) in COMM frames; skip those.
        let id3Comment = tags.entries("id3/COMM")
            .filter { !($0.info ?? "").hasPrefix("iTun") }
            .compactMap { TagParsing.text($0.string) }
            .first
        return id3Comment
            ?? tags.string(["itsk/%A9cmt", "vorb/COMMENT", "vorb/DESCRIPTION"])
            ?? tags.id3UserText { $0 == "comment" }
            ?? tags.string([], common: .commonKeyDescription)
    }

    private static func isLyricsDescription(_ description: String) -> Bool {
        ["lyrics", "unsyncedlyrics", "unsynced lyrics", "uslt"].contains(description) || description.hasPrefix("lyrics-")
    }

    // MARK: Audio properties

    private static func seconds(_ time: CMTime) -> TimeInterval? {
        guard time.isValid, !time.isIndefinite, time.seconds.isFinite, time.seconds > 0 else { return nil }
        return time.seconds
    }

    /// Durations a corrupt header can claim (NaN, ∞, centuries) are treated as unknown, so they never reach
    /// integer conversions in formatting or sums.
    static func plausibleDuration(_ seconds: TimeInterval?) -> TimeInterval? {
        guard let seconds, seconds.isFinite, seconds > 0, seconds < maximumDuration else { return nil }
        return seconds
    }

    /// 100 days: longer than any real recording.
    static let maximumDuration: TimeInterval = 100 * 24 * 3600

    private static func fallbackDuration(_ url: URL) -> TimeInterval? {
        guard let file = try? AVAudioFile(forReading: url), file.fileFormat.sampleRate > 0, file.length > 0 else { return nil }
        return Double(file.length) / file.fileFormat.sampleRate
    }

    private static func applyAudioProperties(of track: AVAssetTrack, url: URL, to metadata: inout TrackMetadata) async {
        var descriptions: [CMFormatDescription] = []
        var dataRate: Float = 0
        if let loaded = try? await track.load(.formatDescriptions, .estimatedDataRate) {
            (descriptions, dataRate) = loaded
        }
        let format = descriptions.lazy.compactMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }.first
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let properties = audioProperties(format: format, dataRate: dataRate, fileSize: size, duration: metadata.duration)
        metadata.sampleRate = properties.sampleRate
        metadata.channelCount = properties.channelCount
        metadata.bitRate = properties.bitRate
    }

    /// Sample rate, channels and average bit rate from a track's stream description and data rate, falling
    /// back to PCM math or file size ÷ duration (FLAC reports no data rate). Values from damaged files —
    /// NaN, ∞, absurd rates — become `nil` rather than trapping in integer conversions.
    static func audioProperties(
        format: AudioStreamBasicDescription?, dataRate: Float, fileSize: Int?, duration: TimeInterval
    ) -> (sampleRate: Double?, channelCount: Int?, bitRate: Int?) {
        let sampleRate = format.flatMap { $0.mSampleRate.isFinite && $0.mSampleRate > 0 && $0.mSampleRate < 10_000_000 ? $0.mSampleRate : nil }
        let channels = format.flatMap { (1...1_024).contains($0.mChannelsPerFrame) ? Int($0.mChannelsPerFrame) : nil }
        let maximumBitRate = 1e10 // 10 Gbit/s
        var bitRate: Int?
        if dataRate.isFinite, dataRate > 0 {
            bitRate = TagParsing.wholeNumber(Double(dataRate), in: 1...maximumBitRate)
        } else if let format, format.mFormatID == kAudioFormatLinearPCM, let sampleRate, let channels,
                  (1...64).contains(format.mBitsPerChannel) {
            bitRate = TagParsing.wholeNumber(sampleRate * Double(channels) * Double(format.mBitsPerChannel), in: 1...maximumBitRate)
        } else if let fileSize, fileSize > 0, duration.isFinite, duration > 0 {
            bitRate = TagParsing.wholeNumber(Double(fileSize) * 8 / duration, in: 1...maximumBitRate)
        }
        return (sampleRate, channels, bitRate)
    }
}

/// Errors thrown by ``MetadataReader``.
public enum MetadataReaderError: LocalizedError, Sendable, Equatable {
    /// AVFoundation could not open the file (corrupt, unsupported or unreadable).
    case unreadable(URL, reason: String)
    /// The file opened but contains no audio track.
    case noAudio(URL)

    public var errorDescription: String? {
        switch self {
        case let .unreadable(url, reason):
            "“\(url.lastPathComponent)” couldn’t be read. \(reason)"
        case let .noAudio(url):
            "“\(url.lastPathComponent)” doesn’t contain any audio."
        }
    }
}
