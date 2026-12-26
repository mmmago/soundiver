import Foundation

/// The manufacturers and libraries unticked in the "…" of the panel's "Libraries": left out of its list, their sounds still in the file
/// list. A hidden manufacturer hides its libraries. Saved in `UserDefaults` ("hiddenLibraries").
struct HiddenLibraries: Equatable, Sendable {
    private(set) var filters: Set<LibraryFilter> = []

    var isEmpty: Bool { filters.isEmpty }

    func hides(_ filter: LibraryFilter) -> Bool {
        filters.contains(filter) || filters.contains(filter.manufacturer)
    }

    mutating func set(_ filter: LibraryFilter, hidden: Bool) {
        if hidden { filters.insert(filter) } else { filters.remove(filter) }
    }

    /// The manufacturers and libraries left once those hidden are taken out. A manufacturer whose libraries are all hidden goes too.
    func shown(_ manufacturers: [LibraryNode]) -> [LibraryNode] {
        guard !isEmpty else { return manufacturers }
        return manufacturers.compactMap { manufacturer in
            guard !hides(manufacturer.filter) else { return nil }
            var kept = manufacturer
            kept.children = manufacturer.children.filter { !hides($0.filter) }
            return !manufacturer.children.isEmpty && kept.children.isEmpty ? nil : kept
        }
    }

    // MARK: Saved

    private static let key = "hiddenLibraries"

    /// Each one as "database/path".
    static func load(from defaults: UserDefaults = .standard) -> HiddenLibraries {
        let saved = defaults.stringArray(forKey: key) ?? []
        return HiddenLibraries(filters: Set(saved.compactMap { line in
            guard let slash = line.firstIndex(of: "/"), let database = Int64(line[..<slash]) else { return nil }
            return LibraryFilter(database: database, path: String(line[line.index(after: slash)...]))
        }))
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(filters.map { "\($0.database)/\($0.path)" }.sorted(), forKey: Self.key)
    }
}
