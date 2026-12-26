/// The portions that a track plays ("REGION"), as the audio thread reads them. It never changes; whoever hands its `reader` over keeps it alive, like the sounds.
final class SamplerPortionData: @unchecked Sendable {
    /// Only plain values and a pointer. By itself, there is none.
    struct Reader {
        fileprivate(set) var count = 0
        /// Another one for each list.
        fileprivate(set) var id = 0
        fileprivate var ranges: UnsafePointer<Range<Int>>?

        subscript(index: Int) -> Range<Int> { ranges.map { $0[index] } ?? 0..<0 }
    }

    let portions: Portions
    let reader: Reader
    private let ranges: UnsafeMutableBufferPointer<Range<Int>>

    /// `id`: never 0, nor that of another list of the same track.
    init(_ portions: Portions, id: Int) {
        self.portions = portions
        let kept = portions.ranges.prefix(SamplerPortionDraw.most)
        ranges = .allocate(capacity: kept.count)
        _ = ranges.initialize(from: kept)
        reader = Reader(count: kept.count, id: id, ranges: UnsafePointer(ranges.baseAddress))
    }

    // Plain values.
    deinit { ranges.deallocate() }
}
