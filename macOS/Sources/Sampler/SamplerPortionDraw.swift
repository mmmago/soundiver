/// Which of its portions a track plays next, on the audio thread: by chance, each of them once before any comes back, and never the same one twice in a row.
struct SamplerPortionDraw {
    /// A bit for each: more than anyone selects by hand.
    static let most = 64

    /// Those of this round that were played.
    private var played: UInt64 = 0
    private var last: Range<Int>?
    /// The list that `played` is about.
    private var id = 0
    private var random: UInt64

    init(seed: UInt64 = 1) { random = seed | 1 }

    private mutating func chance(of count: Int) -> Int {
        random ^= random << 13
        random ^= random >> 7
        random ^= random << 17
        return Int((random >> 11) % UInt64(count))
    }

    /// What of it is between S and E. nil when none is: the track then plays from S to E.
    mutating func next(_ portions: SamplerPortionData.Reader, in region: SampleRegion) -> Range<Int>? {
        if portions.id != id { (id, played) = (portions.id, 0) }
        var there: UInt64 = 0, repeated: UInt64 = 0
        for index in 0..<portions.count {
            guard let range = region.played(portions[index]) else { continue }
            there |= 1 << UInt64(index)
            // The list may have changed since: it's known by its place in the sound.
            if let last, range.overlaps(last) { repeated |= 1 << UInt64(index) }
        }
        guard there != 0 else { return nil }
        if there & ~played == 0 { played = 0 }
        var left = there & ~played
        if left & ~repeated != 0 {
            left &= ~repeated
        } else if there & ~repeated != 0 {
            // The only ones left are where the last one was: another round.
            played = 0
            left = there & ~repeated
        }
        for _ in 0..<chance(of: left.nonzeroBitCount) { left &= left - 1 }
        let index = left.trailingZeroBitCount
        played |= 1 << UInt64(index)
        last = region.played(portions[index])
        return last
    }
}
