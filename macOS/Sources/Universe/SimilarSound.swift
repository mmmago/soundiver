/// A sound that sounds like the one selected, in the universe's side panel.
struct SimilarSound: Identifiable, Equatable, Sendable {
    let id: Int64
    let name: String
    let categoryID: Int64?
    let duration: Double
    /// 0 to 1.
    let closeness: Float
}
