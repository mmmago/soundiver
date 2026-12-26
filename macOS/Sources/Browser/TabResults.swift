import Foundation

/// The list of a tab as it was when another one was chosen, shown again at once when it comes back. Only for the same sidebar
/// choice and sort: the library is then searched again quietly, and they're only replaced when they changed.
struct TabResults {
    var ids: [Int64]
    /// The panel's library it was narrowed to.
    var library: LibraryFilter?
    var sort: FileSort
    var sortAscending: Bool
    var categoryMatches: CategoryMatches?
}
