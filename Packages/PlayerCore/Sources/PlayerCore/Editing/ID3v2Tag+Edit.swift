import Foundation

extension FieldChange {
    func map<T>(_ transform: (Value) -> T) -> FieldChange<T> {
        switch self {
        case .keep: .keep
        case .remove: .remove
        case let .set(value): .set(transform(value))
        }
    }
}

/// Applies a ``NormalizedEdit`` to an ID3v2 tag.
///
/// For each edited field, every frame our reader maps to that field is replaced by one canonical frame
/// (inserted where the first old one was), so the edited value is what the reader sees afterwards:
/// - title `TIT2`, artist `TPE1`, album `TALB`, album artist `TPE2` (+ `TXXX:ALBUM ARTIST`/`ALBUMARTIST`);
/// - genres `TCON` as one `", "`-joined string (AVFoundation only returns the first NUL-separated value);
/// - track `TRCK` / disc `TPOS`, keeping an existing `/total`;
/// - year: `TDRC` (v2.4) or `TYER` (v2.3) replaces both; removing it also removes the release and original-release
///   dates (`TDRL`, `TDOR`, `TORY`) the reader falls back to;
/// - comment: all user `COMM` frames (+ `TXXX:COMMENT`); iTunes' technical `COMM:iTun…` frames are kept;
/// - lyrics: all `USLT` frames (+ lyrics `TXXX` frames);
/// - artwork: replace drops front-cover `APIC`s and inserts the new one before the remaining pictures;
///   remove drops every `APIC`.
extension ID3v2Tag {
    mutating func apply(_ edit: NormalizedEdit) {
        let version = self.version
        replaceText(edit.title, id: "TIT2")
        replaceText(edit.artist, id: "TPE1")
        replaceText(edit.album, id: "TALB")
        replace(edit.albumArtist, where: { $0.id == "TPE2" || $0.isUserText(Self.albumArtistDescriptions, version: version) }) {
            .text("TPE2", $0, version: version)
        }
        replace(edit.genres.map(Self.genreText), where: { $0.id == "TCON" }) { .text("TCON", $0, version: version) }
        replaceNumber(edit.trackNumber, id: "TRCK")
        replaceNumber(edit.discNumber, id: "TPOS")
        applyYear(edit.year)
        let commentMatches: (ID3v2Frame) -> Bool = {
            ($0.id == "COMM" && !($0.languageAndDescription(version: version)?.description.hasPrefix("iTun") ?? false))
                || $0.isUserText(["comment"], version: version)
        }
        let commentLanguage = language(of: commentMatches)
        replace(edit.comment, where: commentMatches) { .languageText("COMM", language: commentLanguage, $0, version: version) }
        let lyricsMatches: (ID3v2Frame) -> Bool = {
            $0.id == "USLT" || ($0.userTextDescription(version: version).map { Self.isLyricsDescription($0.lowercased()) } ?? false)
        }
        let lyricsLanguage = language(of: lyricsMatches)
        replace(edit.lyrics, where: lyricsMatches) { .languageText("USLT", language: lyricsLanguage, $0, version: version) }
        applyArtwork(edit.artwork)
    }

    static let albumArtistDescriptions: Set<String> = ["album artist", "albumartist"]

    static func isLyricsDescription(_ description: String) -> Bool {
        ["lyrics", "unsyncedlyrics", "unsynced lyrics", "uslt"].contains(description) || description.hasPrefix("lyrics-")
    }

    /// Joins genres with `", "` (the Android app's divider; our reader also splits on it). A leading `(` is
    /// escaped as `((` so it isn't taken for an ID3v1 genre reference. AVFoundation drops a whole `TCON` value
    /// that starts with `(` but isn't a valid reference, so such a value gets a leading space (readers trim it).
    static func genreText(_ genres: [String]) -> String {
        let text = genres.map { $0.hasPrefix("(") ? "(" + $0 : $0 }.joined(separator: ", ")
        return text.hasPrefix("(") ? " " + text : text
    }

    // MARK: Helpers

    private mutating func replaceText(_ change: FieldChange<String>, id: String) {
        let version = self.version
        replace(change, where: { $0.id == id }) { .text(id, $0, version: version) }
    }

    private mutating func replaceNumber(_ change: FieldChange<Int>, id: String) {
        let version = self.version
        let total = frames.first { $0.id == id }.flatMap { TagParsing.numberPair($0.textValue(version: version)).total }
        replace(change.map { number in total.map { "\(number)/\($0)" } ?? "\(number)" }, where: { $0.id == id }) {
            .text(id, $0, version: version)
        }
    }

    private mutating func applyYear(_ change: FieldChange<Int>) {
        let version = self.version
        switch change {
        case .keep: return
        case .remove: replaceFrames(where: { Self.yearFrameIDs.contains($0.id) }, with: [])
        case let .set(year):
            let id = version == 3 ? "TYER" : "TDRC"
            replaceFrames(where: { $0.id == "TDRC" || $0.id == "TYER" }, with: [.text(id, NormalizedEdit.yearText(year), version: version)])
        }
    }

    /// Every frame ``MetadataReader`` takes a year from.
    static let yearFrameIDs: Set<String> = ["TDRC", "TYER", "TDRL", "TDOR", "TORY"]

    private mutating func replace(
        _ change: FieldChange<String>, where matches: (ID3v2Frame) -> Bool, build: (String) -> ID3v2Frame
    ) {
        switch change {
        case .keep: return
        case .remove: replaceFrames(where: matches, with: [])
        case let .set(value): replaceFrames(where: matches, with: [build(value)])
        }
    }

    private mutating func applyArtwork(_ change: ArtworkEdit) {
        let version = self.version
        switch change {
        case .keep:
            return
        case .remove:
            replaceFrames(where: { $0.id == "APIC" }, with: [])
        case let .replace(image):
            replaceFrames(where: { $0.id == "APIC" && $0.pictureType(version: version) == 3 },
                          with: [.frontCover(image)], anchor: { $0.id == "APIC" })
        }
    }

    /// Removes matching frames and inserts `newFrames` where the first matching (or `anchor`) frame was.
    mutating func replaceFrames(
        where matches: (ID3v2Frame) -> Bool, with newFrames: [ID3v2Frame], anchor: (ID3v2Frame) -> Bool = { _ in false }
    ) {
        let insertionIndex = frames.firstIndex { matches($0) || anchor($0) } ?? frames.count
        var result: [ID3v2Frame] = []
        for (index, frame) in frames.enumerated() {
            if index == insertionIndex { result += newFrames }
            if !matches(frame) { result.append(frame) }
        }
        if insertionIndex == frames.count { result += newFrames }
        frames = result
    }

    /// The language of the first matching `COMM`/`USLT` frame, or `eng`.
    private func language(of matches: (ID3v2Frame) -> Bool) -> Data {
        let existing = frames.filter(matches).compactMap { $0.languageAndDescription(version: version)?.language }.first
        if let existing, existing.count == 3, existing.allSatisfy({ (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }) {
            return existing
        }
        return Data("eng".utf8)
    }
}

extension ID3v2Frame {
    /// Whether this is a `TXXX` frame whose lower-cased description is in `descriptions`.
    func isUserText(_ descriptions: Set<String>, version: UInt8) -> Bool {
        userTextDescription(version: version).map { descriptions.contains($0.lowercased()) } ?? false
    }
}
