import Foundation

public extension Array {
    /// Moves the elements at `source` so they end up before the element originally at `destination`.
    ///
    /// Same semantics as SwiftUI's `move(fromOffsets:toOffset:)` (used by `onMove`), available without SwiftUI.
    /// Out-of-range offsets (e.g. from a view that is momentarily stale) are ignored and the destination
    /// is clamped, so this never traps.
    mutating func moveElements(fromOffsets source: IndexSet, toOffset destination: Int) {
        let source = IndexSet(source.filter { indices.contains($0) })
        let destination = Swift.min(Swift.max(destination, 0), count)
        guard !source.isEmpty else { return }
        let moving = source.map { self[$0] }
        let movedBeforeDestination = source.count(in: 0..<Swift.min(destination, count))
        for index in source.reversed() { remove(at: index) }
        insert(contentsOf: moving, at: Swift.min(destination - movedBeforeDestination, count))
    }
}
