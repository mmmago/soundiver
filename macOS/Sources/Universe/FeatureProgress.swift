/// How many of the universe's sounds have been listened to.
struct FeatureProgress: Equatable, Sendable {
    var done = 0
    var total = 0

    var fraction: Double { total == 0 ? 1 : Double(done) / Double(total) }
    var isComplete: Bool { done >= total }
}
