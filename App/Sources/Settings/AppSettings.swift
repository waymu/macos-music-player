import Foundation
import Observation

/// User preferences shown in the Settings window (docs/research/android-ui.md B12).
@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    // Display
    var showsArtworkInLists: Bool { didSet { defaults.set(showsArtworkInLists, forKey: Key.showsArtwork) } }
    var showsFileNames: Bool { didSet { defaults.set(showsFileNames, forKey: Key.showsFileNames) } }
    // Playback
    var pausesWhenHeadphonesDisconnect: Bool { didSet { defaults.set(pausesWhenHeadphonesDisconnect, forKey: Key.pauseOnDisconnect) } }
    // Playlists
    var addsSongsToPlaylistStart: Bool { didSet { defaults.set(addsSongsToPlaylistStart, forKey: Key.playlistStart) } }
    var warnsAboutDuplicates: Bool { didSet { defaults.set(warnsAboutDuplicates, forKey: Key.duplicates) } }
    // Library
    /// Songs shorter than this many seconds are left out of the library, clamped to ``minimumSongDurationRange``
    /// (the Settings text field accepts any number; 9999 would hide the whole library).
    var minimumSongDuration: Int {
        get { storedMinimumSongDuration }
        set {
            // A computed property over a stored one: no didSet that reassigns (under @Observable that re-enters
            // the setter and recurses).
            storedMinimumSongDuration = Self.clampedMinimumSongDuration(newValue)
            defaults.set(storedMinimumSongDuration, forKey: Key.minimumDuration)
        }
    }
    private var storedMinimumSongDuration: Int
    static let minimumSongDurationRange = 0...120

    private static func clampedMinimumSongDuration(_ seconds: Int) -> Int {
        min(max(seconds, minimumSongDurationRange.lowerBound), minimumSongDurationRange.upperBound)
    }

    private enum Key {
        static let showsArtwork = "settings.showsArtworkInLists"
        static let showsFileNames = "settings.showsFileNames"
        static let pauseOnDisconnect = "settings.pausesWhenHeadphonesDisconnect"
        static let playlistStart = "settings.addsSongsToPlaylistStart"
        static let duplicates = "settings.warnsAboutDuplicates"
        static let minimumDuration = "settings.minimumSongDuration"
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.showsArtwork: true,
            Key.showsFileNames: false,
            Key.pauseOnDisconnect: true,
            Key.playlistStart: false,
            Key.duplicates: true,
            Key.minimumDuration: 10,
        ])
        showsArtworkInLists = defaults.bool(forKey: Key.showsArtwork)
        showsFileNames = defaults.bool(forKey: Key.showsFileNames)
        pausesWhenHeadphonesDisconnect = defaults.bool(forKey: Key.pauseOnDisconnect)
        addsSongsToPlaylistStart = defaults.bool(forKey: Key.playlistStart)
        warnsAboutDuplicates = defaults.bool(forKey: Key.duplicates)
        storedMinimumSongDuration = Self.clampedMinimumSongDuration(defaults.integer(forKey: Key.minimumDuration))
    }
}
