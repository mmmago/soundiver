import Foundation

/// How a track is played in grains: short pieces of its sound taken around the playhead, each fading in and out, over one another. The keys, the
/// tuning and the PITCH line only change the pitch of the grains: the playhead goes along the sound at its own speed. Also read on the audio thread.
struct SamplerGrain: Codable, Equatable, Sendable {
    var isOn = false
    /// Where the playhead starts, from S (0) to E (1). Moved while a note plays, the playhead goes along.
    var start = 0.0
    /// How many start each second.
    var density = 20.0
    /// Of each one, in seconds.
    var length = 0.1
    /// How much of a grain its fades take, from 0 (nearly none) to 1 (all of it).
    var smooth = 1.0
    /// How far from the pitch of the note each grain may be, either way, in semitones.
    var detune = 0.0
    /// How far from the playhead each grain may start, either way, in seconds. Infinite: anywhere from S to E, wherever they are.
    var spray = 0.04
    /// Of the playhead, 1 being the sound's own speed. 0: it stays where it is.
    var speed = 1.0
    /// How far to the left or the right each grain may be, from 0 to 1.
    var spread = 0.0

    /// As it is set at first for a sound that lasts this long, and what its knobs go back to: a 40th of it for the length and a 10th for the spray, to the
    /// nearest 100 ms, and never less. The length is never over 1 s: longer ones are only by choice.
    static func atFirst(seconds: Double) -> SamplerGrain {
        func share(_ part: Double) -> Double { max(1, (seconds / part * 10).rounded()) / 10 }
        var grain = SamplerGrain()
        grain.length = min(share(40), 1)
        grain.spray = share(10)
        return grain
    }

    static let densities = 1.0...200.0, lengths = 0.005...5.0
    static let widestDetune = 24.0, fastest = 5.0
    /// The shortest fade, in seconds: without any, each grain would click.
    static let shortestFade = 0.001
    /// The most a note plays at once.
    static let most = 64

    // MARK: Places on the knobs, from 0 to 1

    /// Evenly in octaves.
    private static func position(_ value: Double, in range: ClosedRange<Double>) -> Double {
        (log(value / range.lowerBound) / log(range.upperBound / range.lowerBound)).clamped(0, 1)
    }
    private static func value(_ position: Double, in range: ClosedRange<Double>) -> Double {
        range.lowerBound * pow(range.upperBound / range.lowerBound, position.clamped(0, 1))
    }

    static func position(ofDensity density: Double) -> Double { position(density, in: densities) }
    static func density(atPosition position: Double) -> Double { value(position, in: densities) }
    static func position(ofLength length: Double) -> Double { position(length, in: lengths) }
    static func length(atPosition position: Double) -> Double { value(position, in: lengths) }
    /// The small ones have most of the room.
    static func position(ofDetune detune: Double) -> Double { (detune / widestDetune).clamped(0, 1).squareRoot() }
    static func detune(atPosition position: Double) -> Double { widestDetune * pow(position.clamped(0, 1), 2) }
    /// The same, on steps of 1%.
    static func position(ofSpeed speed: Double) -> Double { (speed / fastest).clamped(0, 1).squareRoot() }
    static func speed(atPosition position: Double) -> Double { (fastest * pow(position.clamped(0, 1), 2) * 100).rounded() / 100 }
    /// The same. `longest`: from S to E, in seconds, so that the knob goes all over the sound whatever its length.
    static func position(ofSpray spray: Double, longest: Double) -> Double { cbrt((spray / longest).clamped(0, 1)) }
    static func spray(atPosition position: Double, longest: Double) -> Double { position >= 1 ? .infinity : longest * pow(max(0, position), 3) }

    // MARK: Texts

    @MainActor static func text(ofDensity density: Double) -> String { density.formatted(.number.precision(.fractionLength(density < 10 ? 1 : 0))) + " /s" }
    @MainActor static func text(ofDetune detune: Double) -> String { detune > 0 ? "±" + detune.formatted(.number.precision(.fractionLength(1))) : "0" }
    @MainActor static func text(ofSpray spray: Double) -> String { spray == .infinity ? "All" : spray > 0 ? "±" + SamplerAmpBlock.duration(spray) : "0 ms" }

    // MARK: Level

    /// How often they start, in seconds: less often than asked for when more than `most` would be heard at once.
    func interval(most: Int) -> Double { max(1 / density, length / Double(max(1, most - 2))) }

    /// The level of each, so that many are about as loud as the sound. Those that read the same thing at the same time add up, the others only do as
    /// noise does. `rate` and `speed`: how fast a grain and the playhead go through the sound, 1 being its own speed.
    func level(interval: Double, rate: Double, speed: Double) -> Double {
        let fade = max(smooth, min(1, 2 * Self.shortestFade / length)), overlap = length * (1 - fade / 2) / interval
        guard overlap > 1 else { return 1 }
        // From one grain to the next, in seconds of the sound.
        let apart = abs(speed - rate) * interval + spray + length * (exp2(detune / 12) - 1)
        return pow(overlap, -(0.5 + 0.5 * exp(-apart / 0.004)))
    }
}
