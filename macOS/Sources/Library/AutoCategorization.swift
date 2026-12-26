/// What "Categorize Automatically" did.
struct AutoCategorization: Equatable, Sendable {
    let categorized: Int
    /// The files whose description, name and folder don't say what they are.
    let left: Int
}
