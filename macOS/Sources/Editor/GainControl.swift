import SwiftUI

/// The gain sent to Pro Tools, upright beside the waveform that it scales.
struct GainControl: View {
    @Bindable var model: AppModel
    /// While the pan knob under the fader is held, the pan or the width it's set to, in place of the gain.
    var knobText: String?

    var body: some View {
        VStack(spacing: 2) {
            Text("Gain").foregroundStyle(.secondary)
            ResettableSlider("Gain", value: $model.settings.gain, in: -24...24, step: 0.5, marks: 5, axis: .vertical, format: text)
                .frame(maxHeight: .infinity)
            // The warning takes the place of the value's spacing: nothing is drawn over it.
            HStack(spacing: 2) {
                if model.clips, knobText == nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .imageScale(.small)
                        .accessibilityLabel("Clips")
                }
                Text(knobText ?? text(model.settings.gain))
                    .monospacedDigit()
            }
            .foregroundStyle(model.clips && knobText == nil ? .red : .primary)
            .fixedSize()
            .help(model.clips ? "Clips: with this gain, the loudest sample goes over full scale." : "")
        }
        .font(.caption)
        .frame(width: 60)
        .help("Gain, sent to Pro Tools. ⌥-click to reset.")
    }

    private func text(_ gain: Double) -> String {
        gain.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(1))) + " dB"
    }
}
