import SwiftUI

/// The gain sent to Pro Tools, upright beside the waveform that it scales. With ⌘, the height of the waveform alone (`WaveformZoom`): its title and value take the place of the gain's.
struct GainControl: View {
    @Bindable var model: AppModel
    /// While the pan knob under the fader is held, the pan or the width it's set to, in place of the gain.
    var knobText: String?
    /// `.second` while the zoom is dragged, or ⌘ is held over the fader.
    @State private var shown: ResettableNSSlider.Hand?

    var body: some View {
        let isZoom = shown == .second && knobText == nil
        let warns = model.clips && knobText == nil && !isZoom
        VStack(spacing: 2) {
            Text(isZoom ? "Zoom" : "Gain").foregroundStyle(.secondary)
            GainSlider(gain: $model.settings.gain, zoom: $model.waveformZoom, shown: $shown)
                .frame(maxHeight: .infinity)
            // The warning takes the place of the value's spacing: nothing is drawn over it.
            HStack(spacing: 2) {
                if warns {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .imageScale(.small)
                        .accessibilityLabel("Clips")
                }
                Text(knobText ?? (isZoom ? model.waveformZoom.text : Self.text(model.settings.gain)))
                    .monospacedDigit()
            }
            .foregroundStyle(warns ? .red : .primary)
            .fixedSize()
            .help(warns ? "Clips: with this gain, the loudest sample goes over full scale." : "")
        }
        .font(.caption)
        .frame(width: 60)
        .help("Gain, sent to Pro Tools. ⌥-click to reset. ⌘-drag: zooms the height of the waveform, without changing the sound (⌘⌥-click: back to 100%).")
    }

    static func text(_ gain: Double) -> String {
        gain.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(1))) + " dB"
    }
}
