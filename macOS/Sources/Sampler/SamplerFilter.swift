import Foundation

/// A high-pass or low-pass filter of a note (12 dB per octave, flat up to its frequency), on all the channels, whose frequency follows a line.
/// Off, it leaves the sound as it is, sample for sample. The frequency never jumps, whatever the line does.
struct SamplerFilter {
    private struct State: BitwiseCopyable {
        var low = SIMD2<Float>.zero, band = SIMD2<Float>.zero
    }

    private let isLowPass: Bool
    /// The height of its line where it is now. nil: off.
    private var height: Double?
    /// The pairs of channels (`SamplerChannels`) that it hasn't heard yet, a bit for each.
    private var new: UInt8 = 0
    private var states = SamplerFour(repeating: State())
    private var a1: Float = 0, a2: Float = 0, a3: Float = 0

    private static let damping = Float(2).squareRoot()
    /// How far its line's height goes in a step of the note at most: from one end to the other in about 13 ms.
    static let fastest = 0.05

    /// `height`: the line's where the note starts, nil when it has no point.
    init(isLowPass: Bool, height: Double? = nil) {
        self.isLowPass = isLowPass
        self.height = height
        new = height != nil ? .max : 0
    }

    var isOn: Bool { height != nil }

    /// Before each step. nil: the line has no point (any more), the filter goes to where it changes nothing, then it's off.
    mutating func follow(_ target: Double?, sampleRate: Double) {
        guard target != nil || height != nil else { return }
        let rest = isLowPass ? 1.0 : -1.0
        if height == nil {
            height = rest
            new = .max
        }
        let goal = target ?? rest, from = height!
        let next = from + (goal - from).clamped(-Self.fastest, Self.fastest)
        guard target != nil || next != rest else {
            height = nil
            states = .init(repeating: State())
            return
        }
        height = next
        let g = Float(tan(.pi * min(SamplerLine.frequency(ofHeight: next), 0.45 * sampleRate) / sampleRate))
        a1 = 1 / (1 + g * (g + Self.damping))
        a2 = g * a1
        a3 = g * a2
    }

    @inline(__always)
    mutating func process(_ sample: SIMD2<Float>, pair: Int) -> SIMD2<Float> {
        var state = states[pair]
        if new & 1 << UInt8(pair) != 0 {
            // As if the sound had always been at this level: it doesn't start from silence.
            if isLowPass { state.low = sample }
            new &= ~(1 << UInt8(pair))
        }
        let rest = sample - state.low
        let middle = a1 * state.band + a2 * rest
        let bottom = state.low + a2 * state.band + a3 * rest
        states[pair] = State(low: 2 * bottom - state.low, band: 2 * middle - state.band)
        return isLowPass ? bottom : sample - Self.damping * middle - bottom
    }
}
