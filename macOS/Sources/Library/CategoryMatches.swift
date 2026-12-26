import Foundation

/// How many of the sounds that a search finds are in each category.
struct CategoryMatches: Equatable, Sendable {
    var counts: [Int64: Int] = [:]
    var uncategorized = 0

    /// Those with sounds found, counted. `selected` stays, even without any.
    func narrow(_ categories: [SoundCategory], keeping selected: Int64?) -> [SoundCategory] {
        categories.compactMap { category in
            let count = counts[category.id] ?? 0
            guard count > 0 || category.id == selected else { return nil }
            var category = category
            category.fileCount = count
            return category
        }
    }
}
