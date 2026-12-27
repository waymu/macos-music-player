import Foundation

/// Small player state persisted in `UserDefaults`: active queue, current item, modes, audio settings, resume positions.
@MainActor
public final class PlayerStateStore {
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private enum Key {
        static let activeQueueID = "player.activeQueueID"
        static let currentItemID = "player.currentQueueItemID"
        static let isShuffled = "player.isShuffled"
        static let repeatMode = "player.repeatMode"
        static let rate = "player.rate"
        static let balance = "player.balance"
        static let volume = "player.volume"
        static let equalizer = "player.equalizer"
        static let resumePositions = "player.resumePositions"
        static let loopDefaults = "player.loopDefaults"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The queue being played (docs/design/queues.md); the fields below describe it.
    public var activeQueueID: QueueSummary.ID {
        get { defaults.object(forKey: Key.activeQueueID) as? QueueSummary.ID ?? 1 }
        set { defaults.set(newValue, forKey: Key.activeQueueID) }
    }

    public var currentItemID: QueueItem.ID? {
        get { defaults.object(forKey: Key.currentItemID) as? QueueItem.ID }
        set { defaults.set(newValue, forKey: Key.currentItemID) }
    }

    public var isShuffled: Bool {
        get { defaults.bool(forKey: Key.isShuffled) }
        set { defaults.set(newValue, forKey: Key.isShuffled) }
    }

    public var repeatMode: RepeatMode {
        get { RepeatMode(rawValue: defaults.integer(forKey: Key.repeatMode)) ?? .off }
        set { defaults.set(newValue.rawValue, forKey: Key.repeatMode) }
    }

    public var rate: Float {
        get { defaults.object(forKey: Key.rate) as? Float ?? 1 }
        set { defaults.set(newValue, forKey: Key.rate) }
    }

    public var balance: Float {
        get { defaults.object(forKey: Key.balance) as? Float ?? 0 }
        set { defaults.set(newValue, forKey: Key.balance) }
    }

    public var volume: Float {
        get { defaults.object(forKey: Key.volume) as? Float ?? 1 }
        set { defaults.set(newValue, forKey: Key.volume) }
    }

    public var equalizer: EqualizerSettings {
        get { decode(EqualizerSettings.self, forKey: Key.equalizer) ?? .flat }
        set { encode(newValue, forKey: Key.equalizer) }
    }

    public var resumePositions: ResumePositions {
        get { decode(ResumePositions.self, forKey: Key.resumePositions) ?? ResumePositions() }
        set { encode(newValue, forKey: Key.resumePositions) }
    }

    /// Values for new A-B repeat loops (last ones the user chose).
    public var loopDefaults: LoopDefaults {
        get { decode(LoopDefaults.self, forKey: Key.loopDefaults) ?? LoopDefaults() }
        set { encode(newValue, forKey: Key.loopDefaults) }
    }

    private func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            Log.playback.error("Couldn't read the saved \(key, privacy: .public); using defaults: \(error, privacy: .public)")
            return nil
        }
    }

    private func encode(_ value: some Encodable, forKey key: String) {
        defaults.set(try? encoder.encode(value), forKey: key)
    }
}
