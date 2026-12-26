import Foundation

/// Random numbers that are the same each time for the same seed (SplitMix64), so that the universe keeps its shape.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Normal distribution, mean 0, deviation 1 (Box–Muller).
    mutating func gaussian() -> Float {
        let u = max(Double.random(in: 0..<1, using: &self), 1e-12)
        let v = Double.random(in: 0..<1, using: &self)
        return Float(sqrt(-2 * log(u)) * cos(2 * .pi * v))
    }
}
