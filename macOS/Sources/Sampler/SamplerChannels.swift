/// The channels of a sound of the sampler as the audio thread needs them: only plain values and pointers. They are read two by two, a left and its right or two that are in the
/// middle, so that a stereo sound costs what it did. Whoever sets it keeps the sound alive.
struct SamplerChannels {
    struct Pair: BitwiseCopyable {
        /// The same twice for one that is alone.
        var left: UnsafePointer<Float>?, right: UnsafePointer<Float>?
        /// The channel of the track that each goes to. -1: none.
        var leftChannel = 0, rightChannel = 1
        /// A pan and the spread of the grains go from one to the other. What is in the middle stays there.
        var isPanned = true
    }

    /// Front, sides, rear, then what is in the middle: enough for 7.1, and for 6.1.
    static let mostPairs = 4

    /// Those of the track: a sound with one channel is on two of them, for its effects.
    private(set) var count = 2
    private(set) var isMono = false
    private(set) var pairCount = 0
    private(set) var pairs = SamplerFour(repeating: Pair())
    /// The source that each is in the room (`SurroundSourceID.Side`). -1: the LFE, which goes straight to its speaker.
    private(set) var sides = SIMD8<Int8>(1, 2, -1, -1, -1, -1, -1, -1)
    /// -1 at the left, 1 at the right, 0 in the middle.
    private var across = SIMD8<Int8>(-1, 1, 0, 0, 0, 0, 0, 0)

    /// Left and right, without any sound.
    init() {}

    init(_ speakers: [Speaker], samples: (Int) -> UnsafePointer<Float>) {
        if speakers.count == 1 {
            isMono = true
            add(Pair(left: samples(0), right: samples(0)))
            return
        }
        count = min(speakers.count, SurroundLayout.mostChannels)
        let found = speakers.prefix(count).map(SurroundSourceID.Side.init)
        for (channel, side) in found.enumerated() {
            sides[channel] = Int8(side?.rawValue ?? -1)
            across[channel] = Int8(side?.home.x ?? 0)
        }
        for (left, right) in [(SurroundSourceID.Side.left, SurroundSourceID.Side.right), (.leftSide, .rightSide), (.leftSurround, .rightSurround)] {
            add(found.firstIndex(of: left), found.firstIndex(of: right), isPanned: true, samples)
        }
        let middle = found.indices.filter { across[$0] == 0 }
        for place in stride(from: 0, to: middle.count, by: 2) { add(middle[place], place + 1 < middle.count ? middle[place + 1] : nil, isPanned: false, samples) }
    }

    private mutating func add(_ left: Int?, _ right: Int?, isPanned: Bool, _ samples: (Int) -> UnsafePointer<Float>) {
        guard let any = left ?? right else { return }
        add(Pair(left: samples(left ?? any), right: samples(right ?? any), leftChannel: left ?? -1, rightChannel: right ?? -1, isPanned: isPanned))
    }

    private mutating func add(_ pair: Pair) {
        guard pairCount < Self.mostPairs else { return }
        pairs[pairCount] = pair
        pairCount += 1
    }

    /// The same channels without the sound.
    var silent: SamplerChannels {
        var silent = self
        silent.pairCount = 0
        silent.pairs = .init(repeating: Pair())
        return silent
    }

    /// Of each channel, with the balance of the pan: what is in the middle isn't panned.
    @inline(__always)
    func levels(_ level: Float, _ balance: (Float, Float)) -> SIMD8<Float> {
        var levels = SIMD8(repeating: level)
        for channel in 0..<count where across[channel] != 0 { levels[channel] = level * (across[channel] < 0 ? balance.0 : balance.1) }
        return levels
    }
}
