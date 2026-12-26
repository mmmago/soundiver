import SwiftUI

/// The listening volume, upright between the waveform and the meter. It rests at 0 dB and goes up to +6 dB.
struct VolumeControl: View {
    @Binding var volume: Double

    var body: some View {
        VStack(spacing: 2) {
            Text("Volume").foregroundStyle(.secondary)
            // Six marks: one on each fifth, so 0 dB has its own.
            ResettableSlider("Volume", value: $volume, in: 0...1, step: 0.01, resetsTo: ListeningVolume.unity, neutral: ListeningVolume.unity,
                             marks: 6, axis: .vertical, format: text)
                .frame(maxHeight: .infinity)
            Text(text(volume)).monospacedDigit()
        }
        .font(.caption)
        .frame(width: 58)
        .help("Listening volume, up to +6 dB. It doesn't change what is sent to Pro Tools. ⌥-click to reset to 0 dB.")
    }

    private func text(_ volume: Double) -> String {
        guard volume > 0 else { return "−∞ dB" }
        // + 0 turns -0.0 into 0.0.
        let decibels = (ListeningVolume.decibels(at: volume) * 10).rounded() / 10 + 0
        return decibels.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(1))) + " dB"
    }
}
