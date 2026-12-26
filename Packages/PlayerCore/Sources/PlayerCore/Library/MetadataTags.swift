import AVFoundation

/// A loaded, format-agnostic view of an asset's metadata items.
///
/// Items are keyed by a normalized identifier: `"id3/TIT2"`, `"itsk/%A9nam"`, and for Vorbis comments
/// (FLAC/Ogg/Opus) `"vorb/"` + the upper-cased field name, since Vorbis field names are case-insensitive.
struct MetadataTags: Sendable {
    struct Entry: Sendable {
        var key: String
        var commonKey: AVMetadataKey?
        /// ID3 frame description (`TXXX`, `COMM`, `USLT`), from `extraAttributes[.info]`.
        var info: String?
        var string: String?
        var number: Int?
        var data: Data?
        /// ID3 `APIC` picture type, e.g. "Cover (front)".
        var pictureType: String?
    }

    private(set) var entries: [Entry] = []

    /// Loads all items' values. Artwork payloads are only loaded when `includeArtworkData` is set.
    init(items: [AVMetadataItem], includeArtworkData: Bool) async {
        for item in items {
            let key = Self.normalizedKey(item)
            let isArtwork = Self.artworkKeys.contains(key) || item.commonKey == .commonKeyArtwork
            var entry = Entry(key: key, commonKey: item.commonKey)
            if isArtwork {
                let extras = try? await item.load(.extraAttributes)
                entry.pictureType = extras?[Self.pictureTypeAttribute] as? String
                if includeArtworkData { entry.data = try? await item.load(.dataValue) }
            } else {
                let loaded = try? await item.load(.stringValue, .numberValue, .dataValue, .extraAttributes)
                entry.string = loaded?.0
                entry.number = loaded?.1?.intValue
                entry.data = loaded?.2
                entry.info = loaded?.3?[.info] as? String
            }
            entries.append(entry)
        }
    }

    // MARK: Lookup

    /// The first non-empty string for the given keys (in priority order), then for `common`.
    func string(_ keys: [String], common: AVMetadataKey? = nil) -> String? {
        for key in keys {
            if let value = entries.lazy.filter({ $0.key == key }).compactMap({ TagParsing.text($0.string) }).first {
                return value
            }
        }
        guard let common else { return nil }
        return entries.lazy.filter { $0.commonKey == common }.compactMap { TagParsing.text($0.string) }.first
    }

    /// All non-empty strings for the given keys (multi-value fields such as Vorbis `GENRE`).
    func strings(_ keys: [String]) -> [String] {
        entries.filter { keys.contains($0.key) }.compactMap { TagParsing.text($0.string) }
    }

    /// The first non-empty ID3 user text frame (`TXXX`) whose description matches (case-insensitively).
    func id3UserText(where matches: (String) -> Bool) -> String? {
        entries
            .first { $0.key == "id3/TXXX" && TagParsing.text($0.string) != nil && matches(($0.info ?? "").lowercased()) }
            .flatMap { TagParsing.text($0.string) }
    }

    func entries(_ key: String) -> [Entry] {
        entries.filter { $0.key == key }
    }

    var hasArtwork: Bool {
        entries.contains { Self.artworkKeys.contains($0.key) || $0.commonKey == .commonKeyArtwork }
    }

    /// Embedded image bytes, preferring the front cover. Requires `includeArtworkData`.
    var artworkData: Data? {
        let artwork = entries.filter { ($0.data?.isEmpty == false) && (Self.artworkKeys.contains($0.key) || $0.commonKey == .commonKeyArtwork) }
        return (artwork.first { $0.pictureType == "Cover (front)" } ?? artwork.first)?.data
    }

    // MARK: Keys

    static let artworkKeys: Set<String> = ["id3/APIC", "itsk/covr", "vorb/METADATA_BLOCK_PICTURE"]

    private static let pictureTypeAttribute = AVMetadataExtraAttributeKey(rawValue: "pictureType")

    private static func normalizedKey(_ item: AVMetadataItem) -> String {
        if item.keySpace?.rawValue == "vorb", let key = item.key as? String {
            return "vorb/" + key.uppercased()
        }
        return item.identifier?.rawValue ?? ""
    }
}
