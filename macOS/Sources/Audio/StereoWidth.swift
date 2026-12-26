import Foundation

/// How wide a sound that has two channels once converted is: its middle (L + R) / 2 stays as it is, its sides (L − R) / 2 are turned
/// down or up. Like the pan, which comes after it: heard, shown and spotted, never written in the file, and back to 100% with each
/// sound. Set with ⌘ on `PanKnob`.
struct StereoWidth: Equatable, Sendable {
    static let widest = 4.0

    /// The level of the sides: 0 is mono (both channels are the middle), 1 the sound as it is, up to `widest`. On steps of 0.01, then
    /// of 0.05 over 1, where the knob goes three times faster.
    let amount: Double

    init(_ amount: Double = 1) {
        let clamped = amount.clamped(0, Self.widest), steps = clamped > 1 ? 20.0 : 100
        self.amount = (clamped * steps).rounded() / steps
    }

    /// From the knob: -1 is mono, 0 the sound as it is, 1 the widest.
    init(position: Double) {
        self.init(position < 0 ? 1 + position : 1 + position * (Self.widest - 1))
    }

    var position: Double { amount < 1 ? amount - 1 : (amount - 1) / (Self.widest - 1) }

    var isNormal: Bool { amount == 1 }

    /// How much of itself each channel keeps, and how much of the other it gets.
    var levels: (own: Float, other: Float) { (Float((1 + amount) / 2), Float((1 - amount) / 2)) }

    /// From two channels to the same, as wide as this.
    var map: ChannelMap {
        let (own, other) = levels
        return ChannelMap(gains: [[own, other], [other, own]])
    }

    /// `map`, whose outputs are the channels of the sound, then this width when it has two.
    func applied(to map: ChannelMap) -> ChannelMap {
        guard !isNormal, map.gains.count == 2 else { return map }
        return map.followed(by: self.map)
    }

    /// "Mono", "100%", "400%".
    var text: String { amount == 0 ? "Mono" : "\(Int((amount * 100).rounded()))%" }
}
