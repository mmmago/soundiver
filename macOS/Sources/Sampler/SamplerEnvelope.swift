import Foundation

/// The level of a note while its key is held (attack, decay, sustain), then once it's released. Times in seconds.
/// The attack is straight; the decay and the release fall quickly, then slowly.
struct SamplerEnvelope: Codable, Equatable, Sendable {
    var attack = 0.0
    var decay = 0.2
    /// From 0 to 1.
    var sustain = 1.0
    var release = 0.05

    /// The longest of each time.
    static let longest = 10.0

    /// Where a time is on its knob, from 0 to 1: the short ones have most of the room.
    static func position(ofSeconds seconds: Double) -> Double { cbrt((seconds / longest).clamped(0, 1)) }
    static func seconds(atPosition position: Double) -> Double { longest * pow(position.clamped(0, 1), 3) }

    /// From 1 to 0.
    static func fall(_ progress: Double) -> Double {
        let rest = 1 - progress.clamped(0, 1)
        return rest * rest * rest
    }

    /// The level `seconds` after the key went down.
    func level(held seconds: Double) -> Double {
        if seconds < attack { return seconds / attack }
        let progress = decay > 0 ? (seconds - attack) / decay : 1
        return sustain + (1 - sustain) * Self.fall(progress)
    }

    /// What is left of the level it had, `seconds` after the key went up. 0 once it's over.
    func released(_ seconds: Double) -> Double { release > 0 ? Self.fall(seconds / release) : 0 }
}
