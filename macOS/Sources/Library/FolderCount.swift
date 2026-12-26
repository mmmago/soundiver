import Foundation

/// How many of the sounds found are right in a folder of a database.
struct FolderCount: Hashable, Sendable {
    let database: Int64
    /// Relative to the database's root; "" for the root itself.
    let path: String
    let count: Int
}
