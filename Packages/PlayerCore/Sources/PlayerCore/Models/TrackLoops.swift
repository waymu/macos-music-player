import Foundation

/// One A-B repeat section of a track.
public struct LoopSection: Identifiable, Hashable, Codable, Sendable {
    public static let minimumLength: TimeInterval = 0.5
    public static let repeatCountRange: ClosedRange<Int> = 1...99
    public static let pauseRange: ClosedRange<TimeInterval> = 0...60

    public var id: UUID
    /// Optional user label; `nil` means unnamed (the UI shows "Loop N").
    public var name: String?
    /// Start ("A") in seconds.
    public var start: TimeInterval
    /// End ("B") in seconds.
    public var end: TimeInterval
    /// Total number of plays; `nil` repeats until the user moves on.
    public var repeatCount: Int?
    /// Silence between repeats, in seconds.
    public var pauseBetweenRepeats: TimeInterval
    /// A turned-off loop keeps its settings but playback skips it (v1.1.1). Saved loops without the field are on.
    public var isEnabled: Bool

    public init(id: UUID = UUID(), name: String? = nil, start: TimeInterval, end: TimeInterval, repeatCount: Int? = 3,
                pauseBetweenRepeats: TimeInterval = 0, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
        self.repeatCount = repeatCount
        self.pauseBetweenRepeats = pauseBetweenRepeats
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, start, end, repeatCount, pauseBetweenRepeats, isEnabled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        start = try container.decode(TimeInterval.self, forKey: .start)
        end = try container.decode(TimeInterval.self, forKey: .end)
        repeatCount = try container.decodeIfPresent(Int.self, forKey: .repeatCount)
        pauseBetweenRepeats = try container.decode(TimeInterval.self, forKey: .pauseBetweenRepeats)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    public var length: TimeInterval { end - start }

    public func contains(_ time: TimeInterval) -> Bool { time >= start && time < end }

    /// A copy with A/B ordered, clamped to `0...duration`, at least ``minimumLength`` long, and with
    /// counts and pauses in range.
    public func normalized(duration: TimeInterval) -> LoopSection {
        var copy = self
        var (a, b) = (min(start, end), max(start, end))
        if duration > 0 {
            a = min(max(0, a), max(0, duration - Self.minimumLength))
            b = min(b, duration)
        } else {
            a = max(0, a)
        }
        if b - a < Self.minimumLength { b = a + Self.minimumLength }
        copy.start = a
        copy.end = b
        copy.repeatCount = repeatCount.map { min(max($0, Self.repeatCountRange.lowerBound), Self.repeatCountRange.upperBound) }
        copy.pauseBetweenRepeats = min(max(pauseBetweenRepeats, Self.pauseRange.lowerBound), Self.pauseRange.upperBound)
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.name = trimmed?.isEmpty == false ? trimmed : nil
        return copy
    }
}

/// The A-B repeat configuration of one track.
///
/// When enabled, only the sections play, in order of start time: each section repeats
/// ``LoopSection/repeatCount`` times with its pause between repeats, followed by
/// ``pauseBetweenSections`` before the next section. After the last section the track is finished.
public struct TrackLoops: Hashable, Codable, Sendable {
    public var isEnabled: Bool
    /// Sections, always kept sorted by start time (then end time).
    public private(set) var sections: [LoopSection]
    /// Silence between one section's last repeat and the next section, in seconds.
    public var pauseBetweenSections: TimeInterval

    public init(isEnabled: Bool = true, sections: [LoopSection] = [], pauseBetweenSections: TimeInterval = 0) {
        self.isEnabled = isEnabled
        self.sections = sections.sorted(by: Self.order)
        self.pauseBetweenSections = pauseBetweenSections
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, sections, pauseBetweenSections
    }

    /// Saved loops as the app wrote them, sorted; a loop that isn't a range (A not before B, or not a number) is left out
    /// rather than trusted, so a damaged saved file can't make an inverted range (a trap) when it's shown or played.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        sections = try container.decode([LoopSection].self, forKey: .sections)
            .filter { $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start }
            .sorted(by: Self.order)
        let pause = try container.decode(TimeInterval.self, forKey: .pauseBetweenSections)
        pauseBetweenSections = pause.isFinite ? pause : 0
    }

    /// `true` when loops are on and at least one loop is on: turning every loop off is the same as turning loops off.
    public var isActive: Bool { isEnabled && sections.contains(where: \.isEnabled) }

    /// What playback uses: only the loops that are on, in the same order (indices are positions in this list).
    public var playback: TrackLoops {
        guard sections.contains(where: { !$0.isEnabled }) else { return self }
        var copy = self
        copy.sections = sections.filter(\.isEnabled)
        return copy
    }

    public func index(of id: LoopSection.ID) -> Int? { sections.firstIndex { $0.id == id } }

    /// Index of the section containing `time` (the latest-starting one when sections overlap).
    public func indexOfSection(containing time: TimeInterval) -> Int? {
        sections.lastIndex { $0.contains(time) }
    }

    /// Index of the first section starting at or after `time`.
    public func indexOfSection(startingAfter time: TimeInterval) -> Int? {
        sections.firstIndex { $0.start >= time }
    }

    /// The section to play from `time`: the one containing it, else the next one, else `nil` (past the last).
    public func indexOfSection(forPlaybackFrom time: TimeInterval) -> Int? {
        indexOfSection(containing: time) ?? indexOfSection(startingAfter: time)
    }

    /// The engine region for the section at `index`, including the pause before the next section (after the last, the
    /// pause before the first again: the loops repeat as a set, §2.1).
    public func region(at index: Int) -> LoopRegion {
        let section = sections[index]
        return LoopRegion(
            start: section.start,
            end: section.end,
            repeatCount: section.repeatCount,
            pauseBetweenRepeats: section.pauseBetweenRepeats,
            pauseAfter: pauseBetweenSections
        )
    }

    /// Adds or replaces a section (matched by id), normalizing it for `duration`.
    ///
    /// When an existing section keeps its start and end (e.g. only renamed), its range is left as is, so a
    /// loop beyond the end of a file that got shorter isn't silently moved.
    public mutating func upsert(_ section: LoopSection, duration: TimeInterval) {
        var normalized = section.normalized(duration: duration)
        if let index = index(of: section.id) {
            let existing = sections[index]
            if existing.start == section.start, existing.end == section.end {
                normalized.start = existing.start
                normalized.end = existing.end
            }
            sections[index] = normalized
        } else {
            sections.append(normalized)
        }
        sections.sort(by: Self.order)
    }

    public mutating func remove(_ id: LoopSection.ID) {
        sections.removeAll { $0.id == id }
    }

    private static func order(_ lhs: LoopSection, _ rhs: LoopSection) -> Bool {
        (lhs.start, lhs.end) < (rhs.start, rhs.end)
    }
}
