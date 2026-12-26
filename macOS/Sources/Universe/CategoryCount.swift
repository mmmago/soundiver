/// A category in the universe's legend, with its number of sounds on the map. nil: the sounds without a category.
struct CategoryCount: Identifiable, Equatable, Sendable {
    let categoryID: Int64?
    let count: Int

    var id: Int64 { categoryID ?? -1 }
}
