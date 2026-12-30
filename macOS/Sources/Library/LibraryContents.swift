import Foundation

/// The size of each part of the library, as SQLite counts its pages. All of them make the size of its files on the disk.
struct LibraryContents: Equatable, Sendable {
    private(set) var sizes: [LibraryPart: Int64] = [:]

    var total: Int64 { sizes.values.reduce(0, +) }

    /// Those that have something, in their order.
    var parts: [(part: LibraryPart, size: Int64)] { LibraryPart.allCases.compactMap { part in sizes[part].flatMap { $0 > 0 ? (part, $0) : nil } } }

    /// Goes through the whole file, on a connection of its own: never on the main thread.
    @concurrent static func read(_ library: URL) async throws -> LibraryContents {
        let database = try SQLite(path: library.path(percentEncoded: false))
        // What can be put in the file is, so that its size is that of its pages.
        try database.script("PRAGMA wal_checkpoint(PASSIVE)")
        var contents = LibraryContents()
        for (name, size) in try database.query("SELECT name, SUM(pgsize) FROM dbstat GROUP BY name", [], { ($0.text(0), $0.int(1)) }) {
            contents.sizes[LibraryPart(table: name), default: 0] += size
        }
        let whole = try database.query("SELECT page_count * page_size FROM pragma_page_count, pragma_page_size") { $0.int(0) }[0]
        contents.sizes[.free] = max(0, whole - contents.total)
        contents.sizes[.changes] = LibraryLocation.files(of: library).dropFirst().reduce(0) { $0 + size(of: $1) }
        return contents
    }

    private static func size(of file: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false)))?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
