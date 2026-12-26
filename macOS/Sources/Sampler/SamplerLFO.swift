import Foundation

/// One of the LFOs of a track: a shape that repeats. Each control it's wired to (`SamplerModulation`) goes between the two ends of the range, from 0
/// (its bottom, or its left) to 1, in place of its own setting. It starts with each note.
struct SamplerLFO: Codable, Equatable, Sendable {
    /// The most in a track. It has them all, each with its number, its color and its random values: those that weren't added aren't shown.
    static let count = 8
    /// Those that are always there.
    static let firstCount = 2
    static let rates = 0.01...50.0

    /// Between which places it goes.
    struct Range: Codable, Equatable, Sendable {
        private(set) var low = 0.0
        private(set) var high = 1.0

        init() {}

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            moveHigh(to: try container.decode(Double.self, forKey: .high))
            moveLow(to: try container.decode(Double.self, forKey: .low))
        }

        /// The end that is moved stops at the other.
        mutating func moveLow(to value: Double) { low = value.clamped(0, high) }
        mutating func moveHigh(to value: Double) { high = value.clamped(low, 1) }

        /// Both ends, as far apart as they are.
        mutating func shift(by distance: Double) {
            let width = high - low
            low = (low + distance).clamped(0, 1 - width)
            high = min(1, low + width)
        }

        /// Both ends, each as much its own way: around the middle, as long as neither is at the end of the travel.
        mutating func widen(by distance: Double) {
            let distance = max(distance, -(high - low) / 2)
            (low, high) = (max(0, low - distance), min(1, high + distance))
        }
    }

    private enum CodingKeys: CodingKey { case isAdded, shape, rate, range }

    var isAdded = false
    var shape = SamplerLFOShape.saw
    /// In Hz. nil: one cycle from S to E, at whatever speed the sound is played.
    var rate: Double? = Self.firstRate
    static let firstRate = 1.0
    /// That of all it moves, but for the modulations that were given another one.
    var range = Range()
    var low: Double { range.low }
    var high: Double { range.high }

    static let atFirst = (0..<count).map { index in
        var lfo = SamplerLFO()
        lfo.isAdded = index < firstCount
        return lfo
    }

    /// Once it's added: "Clear" would change nothing.
    var isAsAtFirst: Bool { self == Self.atFirst[0] }

    static func title(_ index: Int) -> String { "LFO\(index + 1)" }

    /// Where a rate is on its knob, from 0 to 1, evenly in octaves.
    static func position(ofRate rate: Double) -> Double { (log(rate / rates.lowerBound) / log(rates.upperBound / rates.lowerBound)).clamped(0, 1) }
    static func rate(atPosition position: Double) -> Double { rates.lowerBound * pow(rates.upperBound / rates.lowerBound, position.clamped(0, 1)) }

    /// The rate that makes one cycle from S to E, at the sound's own pitch.
    static func fittingRate(_ region: SampleRegion, sampleRate: Double) -> Double { sampleRate / Double(max(1, region.length)) }

    static func text(ofRate rate: Double) -> String {
        rate.formatted(.number.precision(.fractionLength(rate < 0.1 ? 3 : rate < 10 ? 2 : 1))) + " Hz"
    }

    /// What the audio thread and the view need to draw it.
    struct Wave: Equatable, Sendable {
        var shape = SamplerLFOShape.saw
        /// 0: one cycle from S to E.
        var rate = 0.0
        var low = 0.0, high = 1.0
        /// What it gives is between the two. Otherwise it goes from 0 to 1, and what it moves has the range (`SamplerModulation.range`).
        var isRanged = false
        var seed = 0

        /// As it's drawn: between the two ends of its range.
        func level(at phase: Double) -> Double { low + (high - low) * shape.level(at: phase, seed: seed) }
        /// What it gives.
        func value(at phase: Double) -> Double { isRanged ? level(at: phase) : shape.level(at: phase, seed: seed) }
        /// Where a value that it gave is drawn.
        func level(of value: Double) -> Double { isRanged ? value : low + (high - low) * value }
    }

    func wave(_ index: Int, ofTrack track: Int) -> Wave { Wave(shape: shape, rate: rate ?? 0, low: low, high: high, seed: track * Self.count + index) }
}

extension SamplerLFO {
    /// No rate is said, not left out: it isn't what an LFO has at first (`SamplerPreset.decode`).
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isAdded, forKey: .isAdded)
        try container.encode(shape, forKey: .shape)
        try container.encode(rate, forKey: .rate)
        try container.encode(range, forKey: .range)
    }
}
