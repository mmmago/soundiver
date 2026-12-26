import Foundation

/// A setting of a plugin that can be moved from outside.
struct EffectParameter: Identifiable, Equatable, Sendable {
    /// How to move it: only plain values, for the audio thread.
    struct Travel: Equatable, Sendable {
        let id: UInt64
        var low = 0.0, high = 1.0
        /// Evenly in octaves, such as a frequency.
        var isLogarithmic = false

        /// The plugin's own value for a place on its travel, from 0 to 1.
        func value(at position: Double) -> Double { isLogarithmic ? low * pow(high / low, position) : low + position * (high - low) }

        /// Where a value is on it.
        func position(of value: Double) -> Double {
            guard high != low else { return 0 }
            return (isLogarithmic ? log(max(value, low) / low) / log(high / low) : (value - low) / (high - low)).clamped(0, 1)
        }
    }

    let travel: Travel
    let name: String
    var id: UInt64 { travel.id }
}
