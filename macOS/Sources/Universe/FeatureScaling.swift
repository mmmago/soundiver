/// Puts every feature on the same scale (z-score, cut at ±4 so that a few odd sounds don't squeeze the others),
/// then gives it its weight (`SoundFeatures.weights`).
struct FeatureScaling: Sendable {
    let mean: [Float]
    let inverseDeviation: [Float]

    init(_ set: FeatureSet) {
        let dimension = SoundFeatures.count
        var mean = [Float](repeating: 0, count: dimension)
        var square = [Float](repeating: 0, count: dimension)
        let count = Float(max(1, set.count))
        set.values.withUnsafeBufferPointer { values in
            for row in 0..<set.count {
                for column in 0..<dimension {
                    let value = values[row * dimension + column]
                    mean[column] += value
                    square[column] += value * value
                }
            }
        }
        for column in 0..<dimension {
            mean[column] /= count
            square[column] = square[column] / count - mean[column] * mean[column]
        }
        self.mean = mean
        inverseDeviation = square.map { $0 > 1e-10 ? 1 / $0.squareRoot() : 0 }
    }

    /// `rows` rows of raw features, scaled and weighted.
    func scaled(_ values: [Float]) -> [Float] {
        let dimension = SoundFeatures.count
        let weights = SoundFeatures.weights
        var result = values
        for index in result.indices {
            let column = index % dimension
            let z = (result[index] - mean[column]) * inverseDeviation[column]
            result[index] = min(max(z, -4), 4) * weights[column]
        }
        return result
    }
}
