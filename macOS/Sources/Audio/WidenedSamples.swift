/// The samples of a channel of `WaveformDetail` at a `StereoWidth`.
struct WidenedSamples {
    let own: [Float]
    /// The other channel, nil when nothing of it is added.
    let other: [Float]?
    let levels: (own: Float, other: Float)

    subscript(index: Int) -> Float {
        guard let other else { return own[index] }
        return own[index] * levels.own + other[index] * levels.other
    }
}
