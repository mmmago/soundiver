/// The bins of a channel of `WaveformData` at a `StereoWidth`, between those of the two nearest widths that were measured. The highest
/// sample of a bin is a convex function of the width: this is never under it, and at most a few percent over.
struct WidenedBins {
    let lower: [SampleRange]
    let upper: [SampleRange]
    /// From `lower` (0) to `upper` (1).
    let fraction: Float

    var count: Int { lower.count }

    subscript(index: Int) -> SampleRange {
        let low = lower[index]
        if fraction == 0 { return low }
        let high = upper[index]
        return SampleRange(low: low.low + (high.low - low.low) * fraction, high: low.high + (high.high - low.high) * fraction)
    }
}
