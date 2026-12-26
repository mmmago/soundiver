import Foundation

/// The listening volume fader: its position, from 0 to 1, and the level it gives. 0 dB is at `unity`, +6 dB at the top.
enum ListeningVolume {
    /// Where the fader rests, at 0 dB.
    static let unity = 0.8
    /// The curve that doubles the level at the top: +6 dB.
    private static let exponent = log(2) / log(1 / unity)

    /// 1 is 0 dB.
    static func level(at position: Double) -> Double {
        position <= 0 ? 0 : pow(position / unity, exponent)
    }

    /// -infinity at the bottom.
    static func decibels(at position: Double) -> Double {
        20 * log10(level(at: position))
    }
}
