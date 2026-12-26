import Foundation

/// A local category stored only in Soundiver's library database: the user's, or one made by "Categorize Automatically".
struct SoundCategory: Identifiable, Hashable, Sendable {
    let id: Int64
    var name: String
    var fileCount: Int
    /// The `BuiltInCategory` it was made from.
    var builtInKey: String?

    var symbolName: String {
        BuiltInCategory.all.first { $0.key == builtInKey }?.symbolName ?? "tag"
    }
}
