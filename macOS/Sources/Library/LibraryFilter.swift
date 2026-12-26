import Foundation

/// A library chosen in the panel: a folder of a database, a manufacturer's ("Northwind") or one of its libraries ("Northwind/Quiet Forest").
/// The databases are laid out that way: manufacturers first, their libraries under them.
struct LibraryFilter: Hashable, Sendable {
    let database: Int64
    /// Relative to the database's root, without a leading slash.
    let path: String

    /// "All Libraries" in the panel's list, which has to tag it with something.
    static let all = LibraryFilter(database: 0, path: "")

    var name: String { path.split(separator: "/").last.map(String.init) ?? path }

    /// Its manufacturer, itself for one.
    var manufacturer: LibraryFilter {
        LibraryFilter(database: database, path: path.split(separator: "/").first.map(String.init) ?? path)
    }

    /// The library a sound of a database is in: its first two folders, or its first one, nil at the root.
    static func containing(_ file: SoundFile, in database: SoundDatabase) -> LibraryFilter? {
        guard file.databaseID == database.id else { return nil }
        let parent = file.url.deletingLastPathComponent().path(percentEncoded: false)
        let root = database.root.hasSuffix("/") ? database.root : database.root + "/"
        guard parent.hasPrefix(root) else { return nil }
        let folders = parent.dropFirst(root.count).split(separator: "/").prefix(2)
        return folders.isEmpty ? nil : LibraryFilter(database: database.id, path: folders.joined(separator: "/"))
    }

    /// Whether the list can show some of its sounds with that choice of the sidebar.
    func fits(in scope: LibraryScope) -> Bool {
        switch scope {
        case .all, .localCategory(_, nil), .uncategorized(nil): true
        case .database(let id), .localCategory(_, let id?), .uncategorized(let id?): id == database
        case .folder(let id, let folder): id == database && (folder == path || path.hasPrefix(folder + "/") || folder.hasPrefix(path + "/"))
        }
    }

    /// Where the sidebar goes when it doesn't `fit`: its database, the same category in it.
    func place(from scope: LibraryScope) -> LibraryScope {
        switch scope {
        case .localCategory(let category, _): .localCategory(category, database: database)
        case .uncategorized: .uncategorized(database: database)
        default: .database(database)
        }
    }
}
