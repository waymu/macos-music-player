import Foundation

/// Builds the folder tree: one node per library root and per path segment below it that leads to tracks.
/// A track belongs to the deepest root containing it; tracks outside every root are not in the tree.
struct FolderTreeBuilder {
    let tracks: [Track]
    let roots: [URL]
    let order: TrackOrder

    private struct Node {
        var parent: String?
        var children: [String] = []
        var tracks: [Int] = []
        var count = 0
        var duration: TimeInterval = 0
        var size: Int64 = 0
        var latestDateAdded: Date?
    }

    func build() -> [String: FolderNode] {
        var nodes: [String: Node] = [:]
        for root in roots { nodes[root.libraryPath] = Node(parent: nil) }
        let rootsDeepestFirst = nodes.keys.sorted { $0.count > $1.count }

        for (position, track) in tracks.enumerated() {
            let folder = Self.parent(of: track.url.libraryPath)
            guard rootsDeepestFirst.contains(where: { folder.isWithin(libraryPath: $0) }) else { continue }
            // Create the missing chain up to an existing node (at the latest, the root).
            var missing: [String] = []
            var path = folder
            while nodes[path] == nil {
                missing.append(path)
                path = Self.parent(of: path)
            }
            // Shallowest first, so each new folder's parent exists when it's linked (a track several levels
            // below the deepest existing folder creates the whole chain at once).
            for path in missing.reversed() {
                let parent = Self.parent(of: path)
                nodes[path] = Node(parent: parent)
                nodes[parent]?.children.append(path)
            }
            nodes[folder]?.tracks.append(position)
        }

        // Accumulate totals bottom-up (deepest paths first).
        for path in nodes.keys.sorted(by: { $0.count > $1.count }) {
            guard var node = nodes[path] else { continue }
            for position in node.tracks {
                let track = tracks[position]
                node.count += 1
                node.duration += track.duration
                node.size += track.stamp.size
                node.latestDateAdded = max(node.latestDateAdded ?? track.dateAdded, track.dateAdded)
            }
            nodes[path] = node
            guard let parent = node.parent, var parentNode = nodes[parent] else { continue }
            parentNode.count += node.count
            parentNode.duration += node.duration
            parentNode.size += node.size
            if let latest = node.latestDateAdded {
                parentNode.latestDateAdded = max(parentNode.latestDateAdded ?? latest, latest)
            }
            nodes[parent] = parentNode
        }

        var result: [String: FolderNode] = [:]
        result.reserveCapacity(nodes.count)
        let nameKeys = Dictionary(uniqueKeysWithValues: nodes.keys.map { ($0, SortKey(Self.name(of: $0))) })
        for (path, node) in nodes {
            let name = Self.name(of: path)
            result[path] = FolderNode(
                path: path, url: URL(filePath: path, directoryHint: .isDirectory), name: name, parentPath: node.parent,
                childFolderPaths: node.children.sorted { (nameKeys[$0, default: SortKey(nil)], $0) < (nameKeys[$1, default: SortKey(nil)], $1) },
                trackIDs: node.tracks.sorted { order.fileNameOrder($0, $1) < 0 }.map { tracks[$0].id },
                recursiveTrackCount: node.count, recursiveDuration: node.duration, recursiveSize: node.size,
                latestDateAdded: node.latestDateAdded,
                nameKey: nameKeys[path] ?? SortKey(name), search: SearchKey(name)
            )
        }
        return result
    }

    static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    static func name(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}
