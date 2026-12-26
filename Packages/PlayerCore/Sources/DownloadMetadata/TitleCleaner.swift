import Foundation

/// Removes video noise from YouTube titles ("(Official Music Video)", "[HD]", "| Official Audio", "M/V") while keeping
/// meaningful parts ("feat.", "Remix", "Live", "Acoustic", "Remastered 2011", "Radio Edit", "Instrumental", …).
public enum TitleCleaner {
    /// Words a noise group may consist of.
    static let noiseWords: Set<String> = [
        "official", "music", "video", "audio", "lyric", "lyrics", "visualizer", "visualiser", "hd", "hq", "4k", "uhd",
        "1080p", "720p", "mv", "m/v", "oficial", "clip", "officiel", "with", "full", "the", "new", "remastered", "remaster",
    ]
    /// At least one of these must be present for a group to be noise (so "(Official)" or "(Full)" alone is kept).
    static let coreNoiseWords: Set<String> = [
        "video", "audio", "lyric", "lyrics", "visualizer", "visualiser", "hd", "hq", "4k", "uhd", "1080p", "720p", "mv", "m/v", "clip",
    ]
    /// Bracket pairs that can enclose a noise group.
    static let brackets: [(Character, Character)] = [("(", ")"), ("[", "]"), ("【", "】"), ("〔", "〕"), ("{", "}")]

    /// The cleaned title; never empty when `title` has non-noise content (falls back to the normalized input).
    public static func clean(_ title: String) -> String {
        let normalized = TextNormalizer.normalize(title) ?? ""
        var result = removeBracketedNoise(normalized)
        result = removeTrailingNoise(result)
        result = TextNormalizer.normalize(result) ?? ""
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: "-–—|:·•,").union(.whitespaces))
        return result.isEmpty ? normalized : result
    }

    /// Whether a phrase (bracket content or trailing segment) is only noise.
    static func isNoise(_ phrase: String) -> Bool {
        let tokens = phrase.lowercased()
            .replacingOccurrences(of: "&", with: " ")
            .split { $0.isWhitespace || $0 == "-" || $0 == "," || $0 == "." || $0 == "!" || $0 == ":" }
            .map(String.init)
        guard !tokens.isEmpty, tokens.allSatisfy(noiseWords.contains), tokens.contains(where: coreNoiseWords.contains) else { return false }
        // "Remastered" describes the audio ("Remastered 2011", kept) unless the group is clearly about the video
        // ("Official Video Remastered", "4K Remaster").
        let videoWords: Set<String> = ["video", "4k", "hd", "uhd", "1080p", "720p"]
        if tokens.contains(where: { $0.hasPrefix("remaster") }), !tokens.contains(where: videoWords.contains) { return false }
        return true
    }

    /// A trailing " - …" segment is only dropped when it's unmistakably noise: one word like "Audio" could be the
    /// title itself ("Sia - Audio").
    static func isTrailingNoise(_ segment: String) -> Bool {
        guard isNoise(segment) else { return false }
        let words = segment.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        return words.count >= 2 || ["mv", "m/v", "hd", "hq", "4k", "lyrics"].contains(words.first ?? "")
    }

    private static func removeBracketedNoise(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if let pair = brackets.first(where: { $0.0 == character }),
               let close = text[text.index(after: index)...].firstIndex(of: pair.1) {
                let inner = String(text[text.index(after: index)..<close])
                if isNoise(inner) {
                    index = text.index(after: close)
                    continue
                }
                result += text[index...close]
                index = text.index(after: close)
                continue
            }
            result.append(character)
            index = text.index(after: index)
        }
        return result
    }

    /// Drops trailing "| …Official…" segments, a trailing " - <noise>" segment and a trailing "MV"/"M/V".
    private static func removeTrailingNoise(_ text: String) -> String {
        var result = text
        while true {
            let before = result
            if let bar = result.range(of: " | ", options: .backwards) ?? result.range(of: "|", options: .backwards) {
                let tail = String(result[bar.upperBound...])
                if tail.range(of: "official", options: .caseInsensitive) != nil || isNoise(tail) {
                    result = String(result[..<bar.lowerBound])
                }
            }
            for separator in [" - ", " – ", " — "] {
                if let range = result.range(of: separator, options: .backwards), isTrailingNoise(String(result[range.upperBound...])) {
                    result = String(result[..<range.lowerBound])
                }
            }
            for suffix in [" M/V", " MV", " Official Video", " Official Music Video", " Official Audio", " Official MV"] {
                if result.count > suffix.count, result.lowercased().hasSuffix(suffix.lowercased()) {
                    result = String(result.dropLast(suffix.count))
                }
            }
            result = result.trimmingCharacters(in: .whitespaces)
            if result == before || result.isEmpty { return result.isEmpty ? before : result }
        }
    }
}

/// Text normalization for tags: NFC, trimmed, runs of whitespace collapsed to one space; empty → `nil`.
public enum TextNormalizer {
    public static func normalize(_ text: String?) -> String? {
        guard let text else { return nil }
        let collapsed = text.precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    /// A comparison key: lower-cased, diacritics removed, letters and digits only.
    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }
}
