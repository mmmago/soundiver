import Foundation

/// How much faster or slower the sound plays, its pitch left as it is: a time stretch. Set with ⌘ on the pitch slider, shown as a change in
/// percent ("+25%"). Like the pitch slider: heard and spotted, never written in the file. Done by the pitch program when it reads `{speed}`
/// (`PitchProgram.followsSpeed`), or else by Apple's Time Pitch (its rate).
struct SpeedChange: Equatable, Sendable {
    /// From a quarter of the speed to four times, evenly in octaves of speed along the slider.
    static let octaves = 2.0
    static let slowest = pow(2, -octaves)
    static let fastest = pow(2, octaves)

    /// How much faster than normal: 1 is the sound as it is, 2 twice as fast (half as long). On steps of 1%.
    let ratio: Double

    init(_ ratio: Double = 1) {
        self.ratio = (ratio.clamped(Self.slowest, Self.fastest) * 100).rounded() / 100
    }

    /// From the slider: -1 is the slowest, 0 the sound as it is, 1 the fastest.
    init(position: Double) {
        self.init(pow(2, position.clamped(-1, 1) * Self.octaves))
    }

    var position: Double { log2(ratio) / Self.octaves }

    var isNormal: Bool { ratio == 1 }

    /// The change, in percent: -75 to +300.
    var percent: Int { Int(((ratio - 1) * 100).rounded()) }

    /// "+25%", "-50%", "0%".
    var text: String { (percent > 0 ? "+" : "") + "\(percent)%" }
}
