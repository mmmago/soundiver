import Foundation

/// The balance of a sound that has two channels once converted (stereo, MS decoded, two tracks of a recorder): the side it leans away
/// from is turned down, the other stays at 0 dB, as a stereo track's balance. Like the gain: heard, shown and spotted, never written in
/// the file. Back to the centre with each sound. Set with `PanKnob`, under the gain fader.
struct StereoPan: Equatable, Sendable {
    /// From -1 (only the first channel, the left) to 1 (only the second), 0 in the middle. On steps of 0.01, as shown: "L 30".
    let position: Double

    init(_ position: Double = 0) {
        let rounded = (position.clamped(-1, 1) * 100).rounded() / 100
        // Not -0: it would read as "L 0".
        self.position = rounded == 0 ? 0 : rounded
    }

    var isCentered: Bool { position == 0 }

    /// The level of each side. The far one falls along a quarter of a cosine: -3 dB halfway, silent at the end.
    var levels: [Float] {
        let far = abs(position) >= 1 ? 0 : Float(cos(abs(position) * .pi / 2))
        return position < 0 ? [1, far] : [far, 1]
    }

    /// The level of each of `channels`: only two are balanced, the others are left as they are.
    func levels(channels: Int) -> [Float] {
        channels == 2 && !isCentered ? levels : .init(repeating: 1, count: channels)
    }

    /// `map`, whose outputs are the channels of the sound, with the balance when it has two.
    func applied(to map: ChannelMap) -> ChannelMap {
        guard !isCentered, map.gains.count == 2 else { return map }
        return map.scaled(by: levels)
    }

    /// "C", "L 30", "R 100".
    var text: String {
        isCentered ? "C" : "\(position < 0 ? "L" : "R") \(Int((abs(position) * 100).rounded()))"
    }
}
