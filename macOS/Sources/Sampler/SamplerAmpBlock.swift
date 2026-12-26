import SwiftUI

/// AMP: the gain of the track with its level, before the effects and the fader.
struct SamplerAmpBlock: View {
    let sampler: SamplerModel
    let meterStyle: MeterStyle

    var body: some View {
        // The master's peaks are for its own meter.
        let output = sampler.track.isMaster ? nil : sampler.player.renderer.outputs[sampler.selection]
        let channels = sampler.track.channelCount
        SamplerBlock(title: "AMP") {
            HStack(spacing: 4) {
                VStack(spacing: 2) {
                    ResettableSlider("Gain", value: Binding { sampler.track.gain } set: { sampler.track.gain = $0 }, in: -24...24, step: 0.5, marks: 5, axis: .vertical,
                                     format: Self.decibels)
                    Text(Self.decibels(sampler.track.gain))
                        .monospacedDigit()
                        .fixedSize()
                }
                .font(.caption)
                .frame(width: 48)
                .help("Gain, before the fader. ⌥-click to reset.")
                .wireable(.gain, in: sampler)
                SamplerMeter(player: sampler.player, style: meterStyle, channels: channels, order: sampler.track.meterOrder) { output?.takeAmpPeaks(channels: channels) ?? [] }
                    .frame(minWidth: 40, maxWidth: 80)
                    .help("The level after the gain and the envelopes, before the effects and the fader")
            }
        }
    }

    static func decibels(_ gain: Double) -> String {
        gain.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(1))) + " dB"
    }

    static func duration(_ seconds: Double) -> String {
        seconds < 1 ? (seconds * 1000).formatted(.number.precision(.fractionLength(seconds < 0.01 && seconds > 0 ? 1 : 0))) + " ms"
            : seconds.formatted(.number.precision(.fractionLength(2))) + " s"
    }
}
