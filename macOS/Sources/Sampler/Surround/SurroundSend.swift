import Foundation

/// What a channel of a track sends to the LFE, on the audio thread: its level, then a low-pass filter (24 dB per octave, flat up to its frequency), so that only the lows get there.
/// The level comes first: whatever stops, the filter rings until it's quiet, and nothing clicks.
struct SurroundSend {
    /// At the end of the last block. nil when nothing was sent: the next note starts right at its own.
    private(set) var level: Float?
    /// In octaves over 1 Hz. nil before the first one.
    private var pitch: Double?
    private var isRinging = false
    /// Two filters, one after the other.
    private var low = SIMD2<Float>.zero, band = SIMD2<Float>.zero
    private var a1 = SIMD2<Float>.zero, a2 = SIMD2<Float>.zero, a3 = SIMD2<Float>.zero
    private var sampleRate = 0.0

    /// Of both, so that they're flat together.
    private static let damping = SIMD2<Float>(1.847759, 0.765367)
    /// How often the filter is set again while its frequency moves, in frames.
    private static let step = 32
    /// From one end to the other at least, in seconds. The frequency takes longer: what the filter holds back would come out all at once.
    private static let shortest = 0.005, shortestSweep = 0.03
    private static let octaves = log2(SurroundSource.cutoffs.upperBound / SurroundSource.cutoffs.lowerBound)

    /// Adds `count` frames to `output`. `samples` nil: silence. `cutoff` nil: as it was.
    mutating func process(_ samples: UnsafePointer<Float>?, level aim: Float, cutoff: Double?, sampleRate: Double, into output: UnsafeMutablePointer<Float>, _ count: Int) {
        let from = samples == nil ? 0 : level ?? aim, farthest = Float(Double(count) / (Self.shortest * sampleRate))
        let to = samples == nil ? 0 : from + (aim - from).clamped(-farthest, farthest)
        level = samples == nil ? nil : to
        guard isRinging || from != 0 || to != 0 else {
            // Nothing is heard of it: it starts at its own frequency.
            pitch = nil
            return
        }
        let goal = cutoff.map(log2) ?? pitch ?? log2(SurroundSource.firstCutoff), slope = (to - from) / Float(count)
        var gain = from, start = 0
        while start < count {
            let end = min(start + Self.step, count), most = Self.octaves * Double(end - start) / (Self.shortestSweep * sampleRate)
            follow(pitch.map { $0 + (goal - $0).clamped(-most, most) } ?? goal, sampleRate)
            for frame in start..<end {
                gain += slope
                output[frame] += next(samples.map { $0[frame] * gain } ?? 0)
            }
            start = end
        }
        isRinging = max(abs(low.x), abs(low.y), abs(band.x), abs(band.y)) > 0.000_01
        if !isRinging { (low, band) = (.zero, .zero) }
    }

    private mutating func follow(_ new: Double, _ rate: Double) {
        guard new != pitch || rate != sampleRate else { return }
        (pitch, sampleRate) = (new, rate)
        let g = Float(tan(.pi * exp2(new) / rate))
        a1 = 1 / (1 + g * (g + Self.damping))
        a2 = g * a1
        a3 = g * a2
    }

    @inline(__always)
    private mutating func next(_ sample: Float) -> Float {
        var sample = sample
        for filter in 0..<2 {
            let rest = sample - low[filter], middle = a1[filter] * band[filter] + a2[filter] * rest
            sample = low[filter] + a2[filter] * band[filter] + a3[filter] * rest
            band[filter] = 2 * middle - band[filter]
            low[filter] = 2 * sample - low[filter]
        }
        return sample
    }
}
