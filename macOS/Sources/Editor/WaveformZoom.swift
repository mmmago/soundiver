import Foundation

/// How much higher the big waveform is drawn than it is, to see a quiet sound. Only seen: nothing that is heard, measured or spotted changes. Back to 100% with each sound.
/// Set with ⌘ on the gain fader (`GainSlider`).
struct WaveformZoom: Equatable, Sendable {
    static let lowest = 0.25, highest = 32.0

    /// 1 is the waveform as it is. On steps that grow with it: 5% up to 200%, 25% up to 1000%, then 100%.
    let amount: Double

    init(_ amount: Double = 1) {
        let clamped = amount.clamped(Self.lowest, Self.highest), step = clamped <= 2 ? 0.05 : clamped <= 10 ? 0.25 : 1
        self.amount = (clamped / step).rounded() * step
    }

    /// From the fader: -1 is the lowest, 0 the waveform as it is, 1 the highest, evenly in octaves on each side.
    init(position: Double) {
        self.init(position < 0 ? pow(Self.lowest, -position) : pow(Self.highest, position))
    }

    var position: Double { amount < 1 ? -log(amount) / log(Self.lowest) : log(amount) / log(Self.highest) }

    var isNormal: Bool { abs(amount - 1) < 0.001 }

    /// "100%", "3200%".
    var text: String { "\(Int((amount * 100).rounded()))%" }
}
