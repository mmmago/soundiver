/// The features of many sounds, one row of `SoundFeatures.count` values per sound.
struct FeatureSet: Sendable {
    private(set) var ids: [Int64] = []
    private(set) var categories: [Int64?] = []
    private(set) var values: [Float] = []

    var count: Int { ids.count }
    var isEmpty: Bool { ids.isEmpty }

    mutating func append(id: Int64, category: Int64?, values row: [Float]) {
        ids.append(id)
        categories.append(category)
        values += row
    }
}
