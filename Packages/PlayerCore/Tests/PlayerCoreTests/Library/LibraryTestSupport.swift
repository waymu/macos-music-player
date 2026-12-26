import Foundation
@testable import PlayerCore

/// A uniquely named temporary folder, deleted by ``remove()``.
struct TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "PlayerCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    /// Copies a fixture (path relative to ``Fixtures/root``) to `destination` (relative to this folder).
    @discardableResult
    func copyFixture(_ fixture: String, to destination: String) throws -> URL {
        let target = url.appending(path: destination)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Fixtures.url(fixture), to: target)
        return target
    }

    @discardableResult
    func write(_ text: String, to destination: String) throws -> URL {
        let target = url.appending(path: destination)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: target)
        return target
    }
}

extension ScanResult {
    /// Stamps of everything the scan says is now in the library, as the database would return them.
    func knownFiles(merging previous: [String: FileStamp] = [:]) -> [String: FileStamp] {
        var known = previous
        for path in removed + excluded { known[path] = nil }
        for file in added + updated { known[file.url.libraryPath] = file.stamp }
        return known
    }
}

/// The first element of `stream`, or `nil` if it finishes or `timeout` passes first.
func firstElement<Element: Sendable>(
    of stream: AsyncStream<Element>, timeout: Duration = .seconds(10), where matches: @escaping @Sendable (Element) -> Bool = { _ in true }
) async -> Element? {
    await withTaskGroup(of: Element?.self) { group in
        group.addTask {
            for await element in stream where matches(element) { return element }
            return nil
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}
