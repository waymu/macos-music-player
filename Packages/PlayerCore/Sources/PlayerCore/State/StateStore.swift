import Foundation

/// Keeps ``SavedState`` in one small JSON file (Application Support/<bundle id>/State-2.1.json, next to the untouched v1
/// library). Changes are written atomically, a second after the last one; ``flush()`` writes at once (quit).
///
/// 2.1 has a file of its own: until it exists, 2.0's State.json is read (and carried over, §6) but never written, so
/// going back to 2.0 finds its state as it left it.
///
/// A file that can't be read is set aside under its name with "-unreadable" (State-2.1-unreadable.json), so its loops
/// aren't overwritten, and the app starts fresh. 2.0's files, State.json and its own State-unreadable.json, are never
/// touched.
@MainActor
public final class StateStore {
    /// Writes come at most once a second (§8).
    public static let saveDelay: Duration = .seconds(1)

    public private(set) var state: SavedState
    /// The saved file couldn't be read: it was set aside and the app started fresh (the app says so once).
    public private(set) var recoveredFromDamage = false
    /// `nil`: kept in memory only (tests, throwaway runs).
    private let fileURL: URL?
    private var saveTask: Task<Void, Never>?
    /// Paths of saved loops by file name, for finding loops after a folder moved (built on first use).
    private var pathsByFileName: [String: [Track.ID]]?

    public init(fileURL: URL?, earlierFileURL: URL? = nil) {
        self.fileURL = fileURL
        var read = Self.read(fileURL)
        if read.state == nil, !read.wasDamaged, let earlierFileURL, let data = try? Data(contentsOf: earlierFileURL) {
            read.state = try? JSONDecoder().decode(SavedState.self, from: data)
            if read.state != nil { Log.app.notice("State: carried over from 2.0 (its file is left as it was)") }
        }
        state = read.state ?? SavedState()
        recoveredFromDamage = read.wasDamaged
        Log.app.notice("State: \(self.state.loops.count) files with loops\(fileURL == nil ? " (in memory)" : "", privacy: .public)")
    }

    /// Application Support/<bundle id>/State-2.1.json (inside the sandbox container); `State.json` is 2.0's.
    public static func defaultFileURL(named name: String = "State-2.1.json") throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appending(path: Bundle.main.bundleIdentifier ?? "SimpleMusicPlayer", directoryHint: .isDirectory)
            .appending(path: name)
    }

    /// Changes the state and schedules a save.
    public func update(_ change: (inout SavedState) -> Void) {
        var copy = state
        change(&copy)
        guard copy != state else { return }
        if copy.loops.count != state.loops.count { pathsByFileName = nil }
        state = copy
        scheduleSave()
    }

    /// Writes pending changes now.
    public func flush() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        write()
    }

    // MARK: Loops

    /// A file's loops: saved under its path, or else under the same file name and size at a path that's gone (the
    /// folder was moved or renamed), in which case they move to the new path.
    public func loops(for track: Track) -> TrackLoops? {
        if let saved = state.loops[track.id] { return saved.loops }
        if pathsByFileName == nil {
            pathsByFileName = Dictionary(grouping: state.loops.keys) { state.loops[$0]?.fileName ?? "" }
        }
        guard let candidates = pathsByFileName?[track.fileName] else { return nil }
        let size = track.size ?? FileStamp(contentsOf: track.url)?.size
        guard let old = candidates.first(where: { state.loops[$0]?.size == size && !FileManager.default.fileExists(atPath: $0) }),
              let saved = state.loops[old]
        else { return nil }
        Log.app.notice("Loops of \(track.fileName, privacy: .public) found under its old folder; moved to the new one")
        update {
            $0.loops[old] = nil
            $0.loops[track.id] = saved
        }
        pathsByFileName = nil
        return saved.loops
    }

    /// Saves a file's loops; `nil` (or no loops and the switch off) forgets them.
    public func setLoops(_ loops: TrackLoops?, for track: Track) {
        update { state in
            guard let loops, !loops.sections.isEmpty || loops.isEnabled else {
                state.loops[track.id] = nil
                return
            }
            let size = track.size ?? state.loops[track.id]?.size ?? FileStamp(contentsOf: track.url)?.size
            state.loops[track.id] = SavedLoops(fileName: track.fileName, size: size, loops: loops)
        }
    }

    // MARK: Reading and writing

    private func scheduleSave() {
        guard fileURL != nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.saveDelay) } catch { return }
            self?.saveTask = nil
            self?.write()
        }
    }

    private func write() {
        guard let fileURL else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(state)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            Log.app.debug("State saved (\(data.count) bytes)")
        } catch {
            Log.app.error("Couldn't save the state: \(error, privacy: .public)")
        }
    }

    private static func read(_ fileURL: URL?) -> (state: SavedState?, wasDamaged: Bool) {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return (nil, false) }
        do {
            return (try JSONDecoder().decode(SavedState.self, from: data), false)
        } catch {
            let aside = fileURL.deletingLastPathComponent().appending(path: fileURL.deletingPathExtension().lastPathComponent + "-unreadable.json")
            Log.app.error("Couldn't read the saved state, starting fresh (kept as \(aside.lastPathComponent, privacy: .public)): \(error, privacy: .public)")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            return (nil, true)
        }
    }
}
