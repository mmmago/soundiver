import Foundation

/// A row of the panel's "Libraries": a manufacturer, the first folders of a database, with its libraries, the folders under it.
/// Counted with what is under them.
struct LibraryNode: Identifiable, Hashable, Sendable {
    let filter: LibraryFilter
    let count: Int
    /// Its libraries, for a manufacturer. A first folder without any is a library on its own.
    var children: [LibraryNode] = []

    var id: LibraryFilter { filter }
    var name: String { filter.name }

    /// The manufacturers of each database and their libraries, by name, from the sounds counted in each folder.
    /// Sounds at the root of a database aren't in any.
    static func tree(from counts: [FolderCount]) -> [Int64: [LibraryNode]] {
        var manufacturers: [LibraryFilter: Int] = [:]
        var libraries: [LibraryFilter: [LibraryFilter: Int]] = [:]
        for folder in counts where folder.count > 0 {
            let parts = folder.path.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: true)
            guard let first = parts.first else { continue }
            let manufacturer = LibraryFilter(database: folder.database, path: String(first))
            manufacturers[manufacturer, default: 0] += folder.count
            if parts.count >= 2 {
                let library = LibraryFilter(database: folder.database, path: "\(first)/\(parts[1])")
                libraries[manufacturer, default: [:]][library, default: 0] += folder.count
            }
        }
        let byName: (LibraryNode, LibraryNode) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var tree: [Int64: [LibraryNode]] = [:]
        for (manufacturer, count) in manufacturers {
            let children = (libraries[manufacturer] ?? [:]).map { LibraryNode(filter: $0.key, count: $0.value) }.sorted(by: byName)
            tree[manufacturer.database, default: []].append(LibraryNode(filter: manufacturer, count: count, children: children))
        }
        return tree.mapValues { $0.sorted(by: byName) }
    }
}
